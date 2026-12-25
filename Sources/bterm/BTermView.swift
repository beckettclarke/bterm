import AppKit
import SwiftTerm

/// Bridges `LocalProcess` off its 4 MB main-queue backlog onto a small bounded buffer.
///
/// SwiftTerm's default main-queue path queues up to 4 MB before pausing PTY reads, so a
/// fast producer like `yes` builds a multi-second backlog that keeps scrolling long after
/// Ctrl-C has already killed the process. Delivering through a private serial queue with
/// a tight high-water mark pushes backpressure into the kernel PTY instead, where Ctrl-C
/// flushes pending output immediately.
private final class ProcessBridge: LocalProcessDelegate {
    private static let highWaterBytes = 32 * 1024
    private static let stepBytes = 8 * 1024
    private static let timeBudgetNs: UInt64 = 6_000_000

    weak var owner: BTermView?
    let queue = DispatchQueue(label: "bterm.pty", qos: .userInitiated)

    private let condition = NSCondition()
    private var buffer: [UInt8] = []
    private var readOffset = 0
    private var drainScheduled = false
    private var stopped = false
    private var pendingExit: (exited: Bool, code: Int32?) = (false, nil)

    init(owner: BTermView) {
        self.owner = owner
        buffer.reserveCapacity(Self.highWaterBytes + 4096)
    }

    func stop() {
        condition.lock()
        stopped = true
        buffer.removeAll(keepingCapacity: false)
        readOffset = 0
        pendingExit = (false, nil)
        condition.broadcast()
        condition.unlock()
    }

    func dataReceived(slice: ArraySlice<UInt8>) {
        condition.lock()
        while !stopped && (buffer.count - readOffset) >= Self.highWaterBytes {
            condition.wait()
        }
        guard !stopped else {
            condition.unlock()
            return
        }
        if readOffset > 0 && readOffset == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readOffset = 0
        }
        buffer.append(contentsOf: slice)
        let schedule = !drainScheduled
        if schedule { drainScheduled = true }
        condition.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in self?.drainOnMain() }
        }
    }

    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        condition.lock()
        guard !stopped else {
            condition.unlock()
            return
        }
        pendingExit = (true, exitCode)
        let schedule = !drainScheduled
        if schedule { drainScheduled = true }
        condition.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in self?.drainOnMain() }
        }
    }

    func getWindowSize() -> winsize {
        if Thread.isMainThread { return owner?.getWindowSize() ?? winsize() }
        return DispatchQueue.main.sync { owner?.getWindowSize() ?? winsize() }
    }

    private func drainOnMain() {
        let start = DispatchTime.now().uptimeNanoseconds
        while true {
            var chunk: [UInt8]?
            var exitToDeliver: (Bool, Int32?) = (false, nil)

            condition.lock()
            if stopped {
                drainScheduled = false
                condition.unlock()
                return
            }
            let available = buffer.count - readOffset
            if available > 0 {
                let take = min(available, Self.stepBytes)
                chunk = Array(buffer[readOffset..<(readOffset + take)])
                readOffset += take
                if readOffset == buffer.count {
                    buffer.removeAll(keepingCapacity: true)
                    readOffset = 0
                } else if readOffset >= Self.highWaterBytes {
                    buffer.removeFirst(readOffset)
                    readOffset = 0
                }
                if (buffer.count - readOffset) < Self.highWaterBytes {
                    condition.signal()
                }
            } else {
                drainScheduled = false
                if pendingExit.exited {
                    exitToDeliver = pendingExit
                    pendingExit = (false, nil)
                }
                condition.unlock()
                if exitToDeliver.0 {
                    owner?.handleProcessTerminated(exitCode: exitToDeliver.1)
                }
                return
            }
            condition.unlock()

            if let chunk {
                owner?.handleDataReceived(slice: chunk[...])
            }

            if DispatchTime.now().uptimeNanoseconds - start >= Self.timeBudgetNs {
                DispatchQueue.main.async { [weak self] in self?.drainOnMain() }
                return
            }
        }
    }
}

/// SwiftTerm's AppKit terminal with bterm's motion layer on top:
/// smooth line scrolling, a gliding caret, file drops and activity hooks.
final class BTermView: TerminalView, TerminalViewDelegate {
    private(set) var process: LocalProcess!
    private var bridge: ProcessBridge!

    var onFocus: ((BTermView) -> Void)?
    var onActivity: ((BTermView) -> Void)?
    var onBell: ((BTermView) -> Void)?
    var onDropHighlight: ((Bool) -> Void)?
    var onScroll: ((BTermView) -> Void)?
    var onBlur: ((BTermView) -> Void)?
    var onSizeChanged: ((Int, Int) -> Void)?
    var onTitleChange: ((String) -> Void)?
    var onDirectoryChange: ((String?) -> Void)?
    var onProcessTerminated: ((Int32?) -> Void)?
    /// A full-screen program took over the screen.
    var onEnterAlternateScreen: (() -> Void)?
    /// The right-click menu; the window controller builds it.
    var onContextMenu: ((BTermView) -> NSMenu?)?
    /// Asked before a multi-line paste goes to a shell that can't take it safely; call back with the answer.
    var onPasteCheck: ((String, @escaping (Bool) -> Void) -> Void)?
    /// Fired when ⌘-hover moves over a token (nil to dismiss preview).
    var onHoverToken: ((TerminalToken.Match?, NSPoint) -> Void)?
    /// Fired when ⌘-click opens a detected file path.
    var onOpenFile: ((TerminalToken.FileLocation) -> Void)?

    /// When a key was last typed into this terminal, to tell typing from output.
    var lastTypedAt: CFTimeInterval = 0
    private var wasAlternate = false
    private var mouseDownPoint: NSPoint?
    private var inFeed = false
    private var didScrollInFeed = false
    private var didLinefeedInFeed = false

    var smoothScroll = true
    var cursorGlide = true

    private var pendingScrollLines = 0
    private var scrollFrames: [CFTimeInterval] = []
    private weak var caret: NSView?
    private var caretOrigin: NSPoint?
    private var caretObserver: NSObjectProtocol?

    init(font: NSFont) {
        var options = TerminalOptions.default
        options.scrollback = Settings.shared.scrollback
        options.cursorStyle = Settings.shared.cursor.style
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500), font: font, options: options)
        terminalDelegate = self
        bridge = ProcessBridge(owner: self)
        process = LocalProcess(delegate: bridge, dispatchQueue: bridge.queue)
        registerForDraggedTypes([.fileURL, .string])
        linkHighlightMode = .hoverWithModifier
        // The pane draws its own minimal scroll indicator; drop the AppKit scroller and its reserved gutter.
        for case let scroller as NSScroller in subviews { scroller.isHidden = true }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        bridge?.stop()
        if let caretObserver { NotificationCenter.default.removeObserver(caretObserver) }
    }

    func startProcess(executable: String = "/bin/bash", args: [String] = [],
                      environment: [String]? = nil, execName: String? = nil,
                      currentDirectory: String? = nil) {
        process.startProcess(executable: executable, args: args, environment: environment,
                             execName: execName, currentDirectory: currentDirectory)
    }

    func terminate() {
        bridge.stop()
        process.terminate()
    }

    func getWindowSize() -> winsize {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let optimal = getOptimalFrameSize()
        return winsize(
            ws_row: UInt16(clamping: terminal.rows),
            ws_col: UInt16(clamping: terminal.cols),
            ws_xpixel: UInt16(clamping: Int(optimal.width * scale)),
            ws_ypixel: UInt16(clamping: Int(optimal.height * scale))
        )
    }

    // MARK: appearance

    func apply(theme: Theme, glass: Bool) {
        nativeForegroundColor = theme.fgColor
        // In glass mode the pane paints the translucent tint; default-background cells stay clear
        // (reverse video is still forced opaque by SwiftTerm, so highlights stay readable).
        nativeBackgroundColor = theme.bgColor.withAlphaComponent(glass ? 0 : 1)
        installColors(theme.terminalColors)
        caretColor = NSColor(hex: theme.cursor)
        caretTextColor = theme.bgColor
        selectedTextBackgroundColor = NSColor(hex: theme.selection)
        selectedTextForegroundColor = theme.fgColor
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    var cellHeight: CGFloat {
        if let h = caret?.frame.height, h > 0 { return h }
        let f = font
        return ceil(CTFontGetAscent(f) + CTFontGetDescent(f) + CTFontGetLeading(f))
    }

    // MARK: process introspection

    var foregroundPid: pid_t {
        guard process.running, process.childfd >= 0 else { return 0 }
        let pg = tcgetpgrp(process.childfd)
        return pg > 0 ? pg : process.shellPid
    }

    var foregroundName: String? { ProcInfo.name(of: foregroundPid) }

    func savedCommand() -> String? {
        guard Settings.shared.rerunCommands, terminal!.isCurrentBufferAlternate, isRunningCommand else { return nil }
        return ProcInfo.commandLine(of: foregroundPid)
    }

    var currentDirectory: String? { ProcInfo.cwd(of: foregroundPid) ?? ProcInfo.cwd(of: process.shellPid) }
    var isRunningCommand: Bool {
        let fg = foregroundPid
        return fg > 0 && fg != process.shellPid
    }

    // MARK: the line being typed

    /// The caret's frame in this view's coordinates, while it's on screen.
    var visibleCaretFrame: NSRect? { caret?.superview === self ? caret?.frame : nil }

    var cellWidth: CGFloat {
        let f = font
        var glyph = CGGlyph(0)
        var ch = UniChar(("M" as Unicode.Scalar).value)
        CTFontGetGlyphsForCharacters(f, &ch, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(f, .horizontal, &glyph, &advance, 1)
        return advance.width
    }

    /// The text on the cursor's line up to the cursor, joined with the rows it wraps from.
    /// Includes the prompt; nil while scrolled back or in a full-screen app.
    func textBeforeCursor() -> String? {
        let t = terminal!
        guard !t.isCurrentBufferAlternate, !canScroll || scrollPosition >= 1 else { return nil }
        // Rows are counted from the top of the scrollback; find the end by halving.
        var lo = t.rows, hi = t.rows * 2
        while t.bufferLine(atRow: hi - 1) != nil { lo = hi; hi *= 2 }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if t.bufferLine(atRow: mid - 1) != nil { lo = mid } else { hi = mid - 1 }
        }
        let cursor = t.getCursorLocation()
        var row = lo - t.rows + cursor.y
        guard let line = t.bufferLine(atRow: row) else { return nil }
        var rows = [(line, cursor.x)]
        var wraps = rows[0].0.isWrapped
        while wraps, rows.count < 16, let prev = t.bufferLine(atRow: row - 1) {
            rows.insert((prev, t.cols), at: 0)
            wraps = prev.isWrapped
            row -= 1
        }
        var out = ""
        for (line, end) in rows {
            var col = 0
            while col < min(end, t.cols) {
                let cell = line[col]
                let ch = t.getCharacter(for: cell)
                out.append(ch == "\0" ? " " : ch)
                col += max(1, Int(cell.width))
            }
        }
        return out
    }

    /// True when there is no visible text after the cursor on the current row (and the next row
    /// isn't a wrapped continuation). Also prevents ghost text from overlapping zsh-autosuggestions.
    func isCursorAtEndOfLine() -> Bool {
        let t = terminal!
        guard !t.isCurrentBufferAlternate, !canScroll || scrollPosition >= 1 else { return false }
        let row = max(0, bufferRowCount - t.rows) + t.getCursorLocation().y
        guard let line = t.bufferLine(atRow: row) else { return false }
        if let next = t.bufferLine(atRow: row + 1), next.isWrapped { return false }
        let cursorX = t.getCursorLocation().x
        for col in cursorX..<t.cols {
            let ch = t.getCharacter(for: line[col])
            if ch != "\0" && ch != " " { return false }
        }
        return true
    }

    /// Reads the text of a single visible buffer row and returns the token at `point` (in view coords).
    func tokenAt(viewPoint point: NSPoint) -> String? {
        let t = terminal!
        guard cellWidth > 0, cellHeight > 0, t.cols > 0 else { return nil }
        let col = min(max(0, Int(point.x / cellWidth)), t.cols - 1)
        let screenRow = Int((bounds.height - point.y) / cellHeight)
        guard screenRow >= 0, screenRow < t.rows else { return nil }
        let row = min(max(0, screenRow + t.buffer.yDisp), max(0, bufferRowCount - 1))
        guard let line = t.bufferLine(atRow: row) else { return nil }
        var chars: [Character] = []
        chars.reserveCapacity(t.cols)
        var c = 0
        while c < t.cols {
            let cell = line[c]
            let ch = t.getCharacter(for: cell)
            chars.append(ch == "\0" ? " " : ch)
            let w = max(1, Int(cell.width))
            if w > 1 { for _ in 1..<w { chars.append(" ") } }
            c += w
        }
        return TerminalToken.token(in: String(chars), at: col)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let upPoint = convert(event.locationInWindow, from: nil)
        let moved = mouseDownPoint.map { hypot($0.x - upPoint.x, $0.y - upPoint.y) } ?? 99
        mouseDownPoint = nil
        if event.modifierFlags.contains(.command), event.clickCount == 1, moved < 4,
           terminal.mouseMode == .off,
           let token = tokenAt(viewPoint: upPoint),
           case .file(let loc) = TerminalToken.detect(token: token, cwd: currentDirectory) {
            onOpenFile?(loc)
            return
        }
        super.mouseUp(with: event)
    }

    func updateHoverPreview(windowPoint: NSPoint, commandHeld: Bool) {
        let point = convert(windowPoint, from: nil)
        guard commandHeld, bounds.contains(point), terminal.mouseMode == .off,
              let token = tokenAt(viewPoint: point),
              let match = TerminalToken.detect(token: token, cwd: currentDirectory) else {
            onHoverToken?(nil, point)
            return
        }
        onHoverToken?(match, point)
    }

    // MARK: smooth scrolling

    override func scrolled(source terminal: Terminal, yDisp: Int) {
        if inFeed {
            didScrollInFeed = true
            if smoothScroll, !isUsingMetalRenderer, !terminal.isCurrentBufferAlternate, pendingScrollLines < 4 {
                let b = terminal.buffer
                if b.scrollTop == 0, b.scrollBottom == terminal.rows - 1, !canScroll || scrollPosition >= 1 {
                    pendingScrollLines += 1
                }
            }
            return
        }
        super.scrolled(source: terminal, yDisp: yDisp)
        guard smoothScroll, !isUsingMetalRenderer, !terminal.isCurrentBufferAlternate else { return }
        let b = terminal.buffer
        // Only full-screen scrolls of the live view; TUIs with scroll regions are left alone.
        guard b.scrollTop == 0, b.scrollBottom == terminal.rows - 1, !canScroll || scrollPosition >= 1 else { return }
        pendingScrollLines += 1
    }

    override func linefeed(source: Terminal) {
        if inFeed {
            didLinefeedInFeed = true
            return
        }
        super.linefeed(source: source)
    }

    // MARK: TerminalViewDelegate

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        guard process.running else { return }
        var size = getWindowSize()
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: process.childfd, windowSize: &size)
        onSizeChanged?(newCols, newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        onTitleChange?(title)
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        onDirectoryChange?(directory)
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        process.send(data: data)
    }

    func scrolled(source: TerminalView, position: Double) {
        onScroll?(self)
    }

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}

    func bell(source: TerminalView) {}

    func clipboardCopy(source: TerminalView, content: Data) {
        if let str = String(bytes: content, encoding: .utf8) {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([str as NSString])
        }
    }

    func clipboardRead(source: TerminalView) -> Data? {
        NSPasteboard.general.string(forType: .string)?.data(using: .utf8)
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        let lines = pendingScrollLines
        pendingScrollLines = 0
        guard lines > 0, let layer, window?.isVisible == true else { return }

        // Flood guard: sustained output (`cat`, builds, `yes`) renders instantly.
        let now = CACurrentMediaTime()
        scrollFrames.append(now)
        scrollFrames.removeAll { now - $0 > 0.45 }
        if scrollFrames.count > 10 { return }

        let offset = CGFloat(min(lines, 3)) * cellHeight
        let slide = CABasicAnimation(keyPath: "transform.translation.y")
        slide.fromValue = -offset
        slide.toValue = 0
        slide.isAdditive = true
        slide.duration = 0.2
        slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        layer.add(slide, forKey: nil)
    }

    // MARK: caret glide

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard caret == nil, String(describing: type(of: subview)) == "CaretView" else { return }
        caret = subview
        caretOrigin = subview.frame.origin
        subview.postsFrameChangedNotifications = true
        caretObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: subview, queue: nil
        ) { [weak self] _ in self?.caretMoved() }
    }

    private func caretMoved() {
        guard let caret else { return }
        let new = caret.frame.origin
        defer { caretOrigin = new }
        guard cursorGlide, let old = caretOrigin, old != new, caret.superview != nil,
              let layer = caret.layer, window?.isVisible == true else { return }
        let dx = old.x - new.x, dy = old.y - new.y
        // A glide across the whole screen reads as lag; keep long jumps short.
        let far = abs(dy) > cellHeight * 4
        let glide = CABasicAnimation(keyPath: "transform.translation")
        glide.fromValue = NSValue(size: NSSize(width: dx, height: dy))
        glide.toValue = NSValue(size: .zero)
        glide.isAdditive = true
        glide.duration = far ? 0.12 : 0.085
        glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(glide, forKey: nil)
    }

    // MARK: shell integration (OSC 133)

    /// Prompt marks a shell sends when it runs bterm's integration snippet: `C` when a command
    /// starts and `D;code` when it ends. SwiftTerm files the marks on the buffer for navigation
    /// but never reports the exit code, so the stream is scanned for it here.
    var onCommandStarted: (() -> Void)?
    var onCommandFinished: ((Int32?) -> Void)?
    /// The last command's exit code when the shell reported it; nil until then.
    private(set) var lastExitCode: Int32?
    private var oscTail: [UInt8] = []
    private static let mark: [UInt8] = [0x1b, 0x5d, 0x31, 0x33, 0x33, 0x3b]   // ESC ] 1 3 3 ;

    private func scanMarks(_ slice: ArraySlice<UInt8>) {
        if oscTail.isEmpty && !slice.contains(0x1b) { return }
        let data = oscTail.isEmpty ? Array(slice) : oscTail + slice
        var i = 0
        while let found = BTermView.find(BTermView.mark, in: data, from: i) {
            let body = found + BTermView.mark.count
            guard let end = data[body...].firstIndex(where: { $0 == 0x07 || $0 == 0x1b }) else {
                // Cut off by the chunk boundary; pick it up with the next one.
                oscTail = Array(data[found...].suffix(64))
                return
            }
            let parts = String(decoding: data[body..<end], as: UTF8.self)
                .split(separator: ";", omittingEmptySubsequences: false)
            switch parts.first {
            case "C":
                lastExitCode = nil
                onCommandStarted?()
            case "D":
                lastExitCode = parts.count > 1 ? Int32(parts[1]) : nil
                onCommandFinished?(lastExitCode)
            default:
                break
            }
            i = data[end] == 0x1b ? min(end + 2, data.endIndex) : end + 1
        }
        let tailStart = max(i, data.count - (BTermView.mark.count - 1))
        if tailStart < data.count, let esc = data[tailStart...].firstIndex(of: 0x1b) {
            oscTail = Array(data[esc...])
        } else {
            oscTail.removeAll(keepingCapacity: true)
        }
    }

    private static func find(_ needle: [UInt8], in data: [UInt8], from: Int) -> Int? {
        let last = data.count - needle.count
        guard max(0, from) <= last else { return nil }
        for i in max(0, from)...last where data[i] == needle[0] {
            if Array(data[i..<(i + needle.count)]) == needle { return i }
        }
        return nil
    }

    /// Lines in the buffer, scrollback included.
    var bufferRowCount: Int {
        let t = terminal!
        var lo = t.rows, hi = t.rows * 2
        while t.bufferLine(atRow: hi - 1) != nil { lo = hi; hi *= 2 }
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if t.bufferLine(atRow: mid - 1) != nil { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Scrolls to the next prompt mark above (or below) the top visible line. Returns false
    /// when the shell sends no marks, or there is none in that direction.
    @discardableResult
    func jumpToPrompt(forward: Bool) -> Bool {
        let t = terminal!
        guard !t.isCurrentBufferAlternate else { return false }
        let top = t.buffer.yDisp
        let bottom = max(0, bufferRowCount - t.rows)
        if forward {
            if top < bottom {
                for row in (top + 1)...bottom where t.semanticRowKind(at: row) == .initial {
                    scrollTo(row: row)
                    return true
                }
            }
            scrollTo(row: bottom)
            return false
        }
        for row in (0..<top).reversed() where t.semanticRowKind(at: row) == .initial {
            scrollTo(row: row)
            return true
        }
        return false
    }

    /// Selects the output of the last command: from the line after its prompt to the next prompt
    /// (or the cursor while it still runs). False when there is nothing to select.
    @discardableResult
    func selectLastCommandOutput() -> Bool {
        let t = terminal!
        guard !t.isCurrentBufferAlternate else { return false }
        let cursor = max(0, bufferRowCount - t.rows) + t.getCursorLocation().y
        guard cursor > 0, let prompt = (0..<cursor).reversed().first(where: { t.semanticRowKind(at: $0) == .initial }) else {
            return false
        }
        var first = prompt + 1
        while first < cursor, t.semanticRowKind(at: first) == .continuation { first += 1 }
        guard first < cursor else { return false }
        let end = (first..<cursor).first { t.semanticRowKind(at: $0) == .initial } ?? cursor
        selection.setSelection(start: Position(col: 0, row: first), end: Position(col: 0, row: end))
        return true
    }

    // MARK: command keys

    /// ⌘⌫ clears the line like Terminal.app and iTerm2, and ⌘↑ ⌘↓ (⌘⇧ for a page), ⌘ Home, ⌘ End,
    /// ⌘ PgUp and ⌘ PgDn scroll the buffer instead of reaching the shell. AppKit turns those into
    /// `moveToBeginningOfDocument:` and friends, which SwiftTerm answers with Home/End keys, and
    /// its key handling isn't open to overrides, so the pane's key monitor asks here first.
    func handlesCommandKey(_ event: NSEvent) -> Bool {
        guard terminal.keyboardEnhancementFlags.isEmpty else { return false }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function, .shift])
        return mods == .command && [51, 126, 125, 115, 119, 116, 121].contains(event.keyCode)
    }

    func handleCommandKey(_ event: NSEvent) {
        let page = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 51: send([0x15])                               // ⌘⌫ → ^U
        case 126: page ? pageUp() : scrollUp(lines: 3)     // ↑
        case 125: page ? pageDown() : scrollDown(lines: 3) // ↓
        case 115: scroll(toPosition: 0)                    // Home
        case 119: scroll(toPosition: 1)                    // End
        case 116: pageUp()
        case 121: pageDown()
        default: break
        }
    }

    // MARK: hooks

    override var hasFocus: Bool {
        didSet { if hasFocus { onFocus?(self) } else { onBlur?(self) } }
    }

    fileprivate func handleDataReceived(slice: ArraySlice<UInt8>) {
        scanMarks(slice)
        inFeed = true
        didScrollInFeed = false
        didLinefeedInFeed = false
        feed(byteArray: slice)
        inFeed = false
        if didLinefeedInFeed {
            super.linefeed(source: terminal)
        }
        if didScrollInFeed {
            super.scrolled(source: terminal, yDisp: terminal.buffer.yDisp)
        }
        Session.outputArrived()
        let alternate = terminal.isCurrentBufferAlternate
        if alternate != wasAlternate {
            wasAlternate = alternate
            if alternate { onEnterAlternateScreen?() }
        }
        onActivity?(self)
    }

    fileprivate func handleProcessTerminated(exitCode: Int32?) {
        onProcessTerminated?(exitCode)
    }

    override func bell(source: Terminal) {
        onBell?(self)
    }

    func clearBuffer() {
        guard !terminal.isCurrentBufferAlternate else { return }
        clearScrollback()
        // At a prompt, ^L clears the screen and redraws the prompt at the top.
        if !isRunningCommand { send([0x0c]) }
    }

    // MARK: menu and paste

    /// The pane's menu, unless a program is reading the mouse itself (vim and friends).
    override func menu(for event: NSEvent) -> NSMenu? {
        guard terminal.mouseMode == .off else { return nil }
        return onContextMenu?(self)
    }

    override func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        sendPaste(text)
    }

    /// Sends text as a paste, wrapped for programs that asked for bracketed paste. A shell without
    /// it would run every line of a multi-line paste, so those are checked first.
    func sendPaste(_ text: String) {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if Settings.shared.warnOnPaste, !terminal.bracketedPasteMode, lines.count > 1 {
            onPasteCheck?(text) { [weak self] ok in if ok { self?.bracketedPaste(text) } }
            return
        }
        bracketedPaste(text)
    }

    private func bracketedPaste(_ text: String) {
        if terminal.bracketedPasteMode { send(EscapeSequences.bracketedPasteStart) }
        send(txt: text)
        if terminal.bracketedPasteMode { send(EscapeSequences.bracketedPasteEnd) }
    }

    /// Copy on select, for people who paste with a middle click.
    override func selectionChanged(source: Terminal) {
        super.selectionChanged(source: source)
        guard Settings.shared.copyOnSelect, let text = getSelection(), !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, Settings.shared.middleClickPaste { paste(event); return }
        super.otherMouseUp(with: event)
    }

    // MARK: drag & drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDropHighlight?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDropHighlight?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDropHighlight?(false)
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            send(txt: urls.map { ProcInfo.shellEscape($0.path) }.joined(separator: " ") + " ")
            return true
        }
        if let s = pb.string(forType: .string) {
            sendPaste(s)
            return true
        }
        return false
    }
}
