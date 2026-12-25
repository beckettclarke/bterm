import AppKit
import SwiftTerm

/// A view that never takes mouse events; used for decorative overlays.
class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
}

/// One shell session: a padded terminal plus focus, bell and drop overlays.
final class PaneView: NSView {
    let term: BTermView
    var onExit: ((PaneView) -> Void)?
    var onFocus: ((PaneView) -> Void)?
    var onChange: ((PaneView) -> Void)?
    var onResize: ((PaneView, Int, Int) -> Void)?
    var onActivity: ((PaneView) -> Void)?
    /// A command ended: its exit code when the shell reported it, how long it ran, and its name.
    var onCommandFinished: ((PaneView, Int32?, TimeInterval, String?) -> Void)?
    var onBell: ((PaneView) -> Void)?
    var onOpenFile: ((TerminalToken.FileLocation) -> Void)?

    /// Names this pane's command history, kept when the pane is restored (see `PaneHistory`).
    let historyID: String

    private(set) var oscTitle = ""
    private(set) var exited = false
    /// Set when the shell ended on its own and the pane was kept (see `processTerminated`).
    private(set) var exitStatus: Int32?
    private let dim = PassthroughView()
    private let ring = PassthroughView()
    private let thumb = PassthroughView()
    private var thumbHide: DispatchWorkItem?
    private var theme = Settings.shared.theme
    private var appliedCursor: CursorShape?
    private let suggestions = SuggestionView()
    private let ghost = GhostTextView()
    private let hoverPreview = HoverPreviewView()
    /// What the visible suggestions complete; nil while they're hidden.
    private var suggesting: SuggestionRequest?
    private var lookup: SuggestionRequest?
    private var ghostLookup: String?
    private var activeHover: TerminalToken.Match?
    private var refreshPending = false

    private var inset: NSEdgeInsets { Settings.shared.padding.inset }
    private var appliedScrollback = Settings.shared.scrollback

    /// `scrollback` is a previous session's output (see `BTermView.savedScrollback`), shown above the new prompt.
    init(cwd: String?, scrollback: String? = nil, command: String? = nil, history: String? = nil) {
        historyID = history ?? UUID().uuidString
        term = BTermView(font: Settings.shared.font)
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(term)
        for v in [dim, ring] {
            v.wantsLayer = true
            v.layer?.opacity = 0
            addSubview(v)
        }
        ring.layer?.borderWidth = 1.5
        thumb.wantsLayer = true
        thumb.layer?.cornerRadius = 2
        thumb.layer?.opacity = 0
        addSubview(thumb)
        suggestions.isHidden = true
        suggestions.onPick = { [weak self] i in self?.acceptSuggestion(i) }
        ghost.isHidden = true
        hoverPreview.isHidden = true
        addSubview(ghost)
        addSubview(suggestions)
        addSubview(hoverPreview)
        PaneView.installKeyMonitor()
        term.onSizeChanged = { [weak self] cols, rows in
            guard let self else { return }
            self.onResize?(self, cols, rows)
        }
        term.onTitleChange = { [weak self] title in
            guard let self else { return }
            self.oscTitle = title
            self.onChange?(self)
        }
        term.onDirectoryChange = { [weak self] _ in
            guard let self else { return }
            self.onChange?(self)
        }
        term.onProcessTerminated = { [weak self] exitCode in
            self?.processTerminated(exitCode: exitCode)
        }
        term.onFocus = { [weak self] _ in self.map { $0.onFocus?($0) } }
        term.onActivity = { [weak self] _ in
            guard let self else { return }
            self.onActivity?(self)
            self.outputArrived()
        }
        term.onBlur = { [weak self] _ in
            self?.hideSuggestions()
            self?.hideGhost()
            self?.hideHoverPreview()
        }
        term.onBell = { [weak self] _ in
            self?.flash()
            self.map { $0.onBell?($0) }
        }
        term.onCommandStarted = { [weak self] in self?.commandStartedAt = Date() }
        term.onCommandFinished = { [weak self] code in self?.commandFinished(code) }
        term.onScroll = { [weak self] term in
            self?.updateThumb()
            self?.hideHoverPreview()
            if term.canScroll && term.scrollPosition < 1 {
                self?.hideSuggestions()
                self?.hideGhost()
            }
        }
        term.onDropHighlight = { [weak self] on in self?.setRing(visible: on, color: self?.theme.accentColor) }
        term.onHoverToken = { [weak self] match, point in self?.updateHover(match, at: point) }
        term.onOpenFile = { [weak self] loc in
            self?.hideHoverPreview()
            self?.onOpenFile?(loc)
        }
        applySettings()
        if let scrollback {
            pendingScrollback = scrollback
            pendingCwd = cwd
            pendingCommand = command
            launch = (cwd, command)
            // Once the program has the screen, the live command line takes over from the saved one.
            term.onEnterAlternateScreen = { [weak self] in self?.pendingCommand = nil }
        } else {
            start(cwd: cwd, command: command)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: restored output

    /// A previous session's output and the shell that goes under it wait for the pane's real size:
    /// a terminal never re-wraps what it has drawn, so feeding at the default width would break
    /// long lines at the wrong column once the window takes its saved frame.
    private var pendingScrollback: String?
    private var pendingCwd: String?
    /// The command a restored full-screen program should be restarted with, kept until the program
    /// has actually come up (see `savedCommand`).
    private var pendingCommand: String?
    private var launch: (cwd: String?, command: String?)?
    private var flushScheduled = false

    private func scheduleFlush() {
        guard pendingScrollback != nil, window != nil, !flushScheduled else { return }
        flushScheduled = true
        // One turn later: the window's frame is applied after the controller is built, and the
        // layout pass that follows is what gives the terminal its final column count.
        DispatchQueue.main.async { [weak self] in self?.flushPending() }
    }

    private func flushPending() {
        guard let scrollback = pendingScrollback else { return }
        pendingScrollback = nil
        pendingCwd = nil
        term.feed(text: scrollback)
        let l = launch
        launch = nil
        start(cwd: l?.cwd, command: l?.command)
    }

    /// The scrollback to save: what the terminal holds, or the restored text not yet fed into it.
    func savedScrollback() -> String? { pendingScrollback ?? term.savedScrollback() }

    /// Keeps a restored command in the saved session until the program it starts has taken over
    /// the screen, so a crash in between doesn't lose the instruction to rerun it.
    func savedCommand() -> String? { term.savedCommand() ?? pendingCommand }

    /// A restored `command` is handed to the shell at launch rather than typed at its prompt,
    /// so it never lands in the shell's history (and from there in every other tab's up-arrow).
    private func start(cwd: String?, command: String? = nil) {
        let shell = ProcInfo.loginShell
        let name = (shell as NSString).lastPathComponent
        var env = ProcessInfo.processInfo.environment
        let history = PaneHistory.environment(id: historyID, shell: name, base: env)
        env.merge(history) { $1 }
        var args: [String] = []
        var typed: String?
        if let command {
            switch name {
            case "zsh", "bash":
                // Interactive so rc files load and job control gives the command the terminal;
                // afterwards the shell replaces itself with a normal login shell.
                // That shell needs the history variables again, as the first has used them up.
                let vars = history.map { "\($0.key)=\(ProcInfo.shellEscape($0.value)) " }.joined()
                args = ["-i", "-c", "\(command)\n\(vars)exec -a -\(name) \(ProcInfo.shellEscape(shell))"]
            case "fish":
                args = ["-C", command]
            default:
                typed = command
            }
        }
        for k in ["PWD", "OLDPWD", "SHLVL", "TERM_SESSION_ID", "ITERM_SESSION_ID", "__CFBundleIdentifier"] {
            env.removeValue(forKey: k)
        }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "bterm"
        env["TERM_PROGRAM_VERSION"] = AppInfo.version
        if env["LANG"] == nil { env["LANG"] = ProcInfo.defaultLocale }
        let dir = cwd.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? NSHomeDirectory()
        term.startProcess(executable: shell, args: args,
                          environment: env.map { "\($0.key)=\($0.value)" },
                          execName: "-" + name,
                          currentDirectory: dir)
        if let typed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.term.send(txt: typed + "\r")
            }
        }
    }

    func applySettings() {
        let s = Settings.shared
        theme = s.theme
        layer?.backgroundColor = theme.bgColor.withAlphaComponent(s.glass ? (theme.isDark ? 0.74 : 0.8) : 1).cgColor
        dim.layer?.backgroundColor = (theme.isDark ? NSColor.black : NSColor.white).withAlphaComponent(s.dimLevel.alpha).cgColor
        ring.layer?.borderColor = theme.accentColor.cgColor
        thumb.layer?.backgroundColor = theme.mutedColor.withAlphaComponent(0.55).cgColor
        term.apply(theme: theme, glass: s.glass)
        suggestions.apply(theme: theme, font: s.font)
        ghost.apply(theme: theme, font: s.font)
        hoverPreview.apply(theme: theme)
        if !s.pathSuggestions { hideSuggestions() }
        if !s.historySuggestions { hideGhost() }
        if term.font.fontName != s.font.fontName || term.font.pointSize != s.font.pointSize {
            term.font = s.font
        }
        term.optionAsMetaKey = s.optionAsMeta
        term.smoothScroll = s.smoothScroll
        term.cursorGlide = s.cursorGlide
        if appliedScrollback != s.scrollback {
            appliedScrollback = s.scrollback
            term.changeScrollback(s.scrollback)
        }
        needsLayout = true
        if term.window != nil { try? term.setUseMetal(s.gpu) }
        // Only push the cursor preference when it changes, so app-set shapes (vim modes) survive.
        if appliedCursor != s.cursor {
            appliedCursor = s.cursor
            term.terminal!.setCursorStyle(s.cursor.style)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, Settings.shared.gpu { try? term.setUseMetal(true) }
        scheduleFlush()
    }

    override func layout() {
        super.layout()
        let i = inset
        term.frame = NSRect(x: i.left, y: i.bottom,
                            width: max(0, bounds.width - i.left - i.right),
                            height: max(0, bounds.height - i.top - i.bottom))
        dim.frame = bounds
        ring.frame = bounds
        placeThumb()
        placeSuggestions()
        placeGhost()
        scheduleFlush()
    }

    /// Thin overlay scroll indicator: visible while browsing history, fades out at the bottom.
    private func updateThumb() {
        let inHistory = term.canScroll && term.scrollPosition < 1
        if inHistory || (thumb.layer?.opacity ?? 0) > 0 { placeThumb() }
        thumbHide?.cancel()
        if inHistory {
            if (thumb.layer?.opacity ?? 0) < 1 { fade(thumb.layer, to: 1, duration: 0.15) }
        } else if (thumb.layer?.opacity ?? 0) > 0 {
            let w = DispatchWorkItem { [weak self] in self.map { $0.fade($0.thumb.layer, to: 0, duration: 0.4) } }
            thumbHide = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        }
    }

    private func placeThumb() {
        let track = bounds.insetBy(dx: 0, dy: 6)
        let size = max(track.height * term.scrollThumbsize, 24)
        // Position 1 is the bottom of the buffer; the view's y axis points up.
        let y = track.minY + (track.height - size) * (1 - CGFloat(term.scrollPosition))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        thumb.frame = NSRect(x: bounds.width - 7, y: y, width: 4, height: size)
        CATransaction.commit()
    }

    // MARK: path suggestions

    /// Keys for the suggestion list go to it before the terminal (whose `keyDown` can't be overridden).
    private static var keyMonitor: Any?
    private static var hoverMonitor: Any?

    private static func installKeyMonitor() {
        if hoverMonitor == nil {
            hoverMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .flagsChanged]) { event in
                guard let window = event.window ?? NSApp.keyWindow,
                      let controller = window.windowController as? TerminalWindowController,
                      let pane = controller.focusedPane else { return event }
                let loc = event.type == .mouseMoved ? event.locationInWindow : window.mouseLocationOutsideOfEventStream
                pane.term.updateHoverPreview(windowPoint: loc, commandHeld: event.modifierFlags.contains(.command))
                return event
            }
        }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let term = event.window?.firstResponder as? BTermView,
                  let pane = term.superview as? PaneView else { return event }
            if term.handlesCommandKey(event) {
                term.handleCommandKey(event)
                return nil
            }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            if pane.suggesting != nil, mods.isEmpty {
                switch event.keyCode {
                case 48: pane.acceptSuggestion(nil); return nil        // Tab
                case 125: pane.suggestions.move(1); return nil         // ↓
                case 126:                                              // ↑
                    // From the top row, ↑ goes back to the shell's history.
                    guard pane.suggestions.selected == 0 else { pane.suggestions.move(-1); return nil }
                    pane.hideSuggestions()
                case 53: pane.hideSuggestions(); return nil            // Esc
                case 36, 76: pane.hideSuggestions()                    // Return still runs the line
                default: break
                }
            } else if !pane.ghost.text.isEmpty {
                if event.keyCode == 124 && mods.isEmpty {              // → accepts full ghost suggestion
                    pane.acceptGhost(wordOnly: false)
                    return nil
                } else if event.keyCode == 124 && mods == .option {    // ⌥→ accepts next word
                    pane.acceptGhost(wordOnly: true)
                    return nil
                } else if event.keyCode == 53 && mods.isEmpty {        // Esc dismisses ghost
                    pane.hideGhost()
                    return nil
                } else if [36, 76, 123, 125, 126].contains(event.keyCode) {
                    pane.hideGhost()
                }
            }
            // A non-typing key right after typing (↑ into history) ends the typing too.
            if isEdit(event, mods: mods) { term.lastTypedAt = CACurrentMediaTime() }
            else if !mods.contains(.command) { term.lastTypedAt = 0 }
            return event
        }
    }

    /// Keys that type or delete text. Moving through history (arrows, ⌃P/⌃N) or the line
    /// doesn't count, so recalling an old `cd ~/…` never opens suggestions.
    private static func isEdit(_ event: NSEvent, mods: NSEvent.ModifierFlags) -> Bool {
        guard mods.isDisjoint(with: [.command, .control]) else { return false }
        if event.keyCode == 51 || event.keyCode == 117 { return true }   // Delete, forward delete
        guard let chars = event.characters, !chars.isEmpty else { return false }
        return chars.unicodeScalars.allSatisfy {
            $0.value >= 0x20 && $0.value != 0x7f && !(0xF700...0xF8FF).contains($0.value)
        }
    }

    /// The shell echoed something: look again at what's typed, once the echo settles.
    private func outputArrived() {
        let typing = CACurrentMediaTime() - term.lastTypedAt < 1
        guard typing || suggesting != nil || !ghost.text.isEmpty, !refreshPending else { return }
        refreshPending = true
        // Line editors often redraw the whole line; read it after they finish.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            let stillTyping = CACurrentMediaTime() - self.term.lastTypedAt < 1
            self.refreshSuggestions(typing: stillTyping)
            self.refreshGhost(typing: stillTyping)
        }
    }

    private func refreshSuggestions(typing: Bool) {
        guard Settings.shared.pathSuggestions, term.hasFocus, !exited, !term.isRunningCommand,
              typing || suggesting != nil,
              let line = term.textBeforeCursor(),
              let request = SuggestionEngine.request(for: line, cwd: directory) else { return hideSuggestions() }
        if request == suggesting { return placeSuggestions() }
        // Only typing opens or changes the list; anything else that changed the line closes it.
        guard typing else { return hideSuggestions() }
        lookup = request
        SuggestionEngine.items(for: request) { [weak self] items in
            guard let self, self.lookup == request else { return }
            self.lookup = nil
            guard !items.isEmpty, self.term.hasFocus else { return self.hideSuggestions() }
            self.hideGhost()
            self.showSuggestions(items, for: request)
        }
    }

    private func refreshGhost(typing: Bool) {
        guard Settings.shared.historySuggestions, term.hasFocus, !exited, !term.isRunningCommand,
              suggesting == nil, typing, term.isCursorAtEndOfLine(),
              let line = term.textBeforeCursor(),
              let parsed = PromptLine.parse(line),
              parsed.commandText.count >= 2 else { return hideGhost() }
        let query = parsed.commandText
        if query == ghostLookup { return placeGhost() }
        ghostLookup = query
        HistoryStore.ghostCompletion(for: query, paneHistoryID: historyID) { [weak self] suffix in
            guard let self, self.ghostLookup == query else { return }
            guard let suffix, !suffix.isEmpty, self.suggesting == nil,
                  self.term.hasFocus, self.term.isCursorAtEndOfLine() else { return self.hideGhost() }
            self.ghost.set(suffix)
            self.placeGhost()
        }
    }

    func hideGhost() {
        ghostLookup = nil
        if !ghost.text.isEmpty { ghost.set("") }
    }

    private func placeGhost() {
        guard !ghost.text.isEmpty else { return }
        guard let caret = term.visibleCaretFrame else { return hideGhost() }
        let x = term.frame.minX + caret.minX
        let maxW = max(0, term.frame.maxX - x)
        guard maxW > term.cellWidth else { return hideGhost() }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ghost.frame = NSRect(x: x, y: term.frame.minY + caret.minY, width: maxW, height: caret.height)
        CATransaction.commit()
    }

    private func acceptGhost(wordOnly: Bool) {
        let suffix = ghost.text
        guard !suffix.isEmpty else { return }
        let chunk: String
        if wordOnly {
            // Take leading spaces plus the next non-space token.
            var end = suffix.startIndex
            while end < suffix.endIndex && suffix[end].isWhitespace { end = suffix.index(after: end) }
            while end < suffix.endIndex && !suffix[end].isWhitespace { end = suffix.index(after: end) }
            chunk = String(suffix[..<end])
            term.lastTypedAt = CACurrentMediaTime()
        } else {
            chunk = suffix
            hideGhost()
            term.lastTypedAt = 0
        }
        guard !chunk.isEmpty else { return }
        term.send(txt: chunk)
    }

    // MARK: ⌘-hover previews

    private func updateHover(_ match: TerminalToken.Match?, at termPoint: NSPoint) {
        guard let match else { return hideHoverPreview() }
        if match == activeHover, !hoverPreview.isHidden {
            placeHoverPreview(at: termPoint, size: hoverPreview.frame.size)
            return
        }
        activeHover = match
        TerminalToken.loadPreview(for: match) { [weak self] payload in
            guard let self, self.activeHover == match, let payload else { return }
            let size = self.hoverPreview.show(payload)
            self.placeHoverPreview(at: termPoint, size: size)
            if self.hoverPreview.isHidden {
                self.hoverPreview.isHidden = false
                if Motion.enabled, let l = self.hoverPreview.layer {
                    l.add(Motion.fade(from: 0, to: 1, duration: 0.12), forKey: "fade")
                }
            }
        }
    }

    func hideHoverPreview() {
        activeHover = nil
        if !hoverPreview.isHidden { hoverPreview.isHidden = true }
    }

    private func placeHoverPreview(at termPoint: NSPoint, size: NSSize) {
        // PaneView is non-flipped (y grows up): place card above the hovered point, or below if near top.
        let px = term.frame.minX + termPoint.x
        let py = term.frame.minY + termPoint.y
        let x = min(max(8, px - size.width / 2), bounds.width - size.width - 8)
        let above = py + 18
        let y = (above + size.height <= bounds.height - 8) ? above : max(8, py - size.height - 18)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        hoverPreview.frame = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
        CATransaction.commit()
    }

    private func showSuggestions(_ items: [SuggestionItem], for request: SuggestionRequest) {
        let appearing = suggesting == nil
        suggesting = request
        suggestions.show(items, scopeKey: request.scopeKey)
        placeSuggestions()
        guard appearing else { return }
        suggestions.isHidden = false
        guard Motion.enabled, let l = suggestions.layer else { return }
        l.add(Motion.fade(from: 0, to: 1, duration: 0.12), forKey: "fade")
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = 4
        rise.toValue = 0
        rise.isAdditive = true
        rise.duration = 0.18
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        l.add(rise, forKey: "rise")
    }

    func hideSuggestions() {
        lookup = nil
        guard suggesting != nil else { return }
        suggesting = nil
        suggestions.isHidden = true
    }

    /// Under the cursor, with the names lined up under the text they complete;
    /// above it when there's no room below.
    private func placeSuggestions() {
        guard let request = suggesting else { return }
        guard let caret = term.visibleCaretFrame else { return hideSuggestions() }
        let size = suggestions.preferredSize
        let typedCols = CGFloat(request.typed.count)
        let textX = term.frame.minX + caret.minX - typedCols * term.cellWidth
        let x = min(max(4, textX - SuggestionView.nameInset), bounds.width - size.width - 4)
        let below = term.frame.minY + caret.minY - 4 - size.height
        let y = below >= 4 ? below : term.frame.minY + caret.maxY + 4
        CATransaction.begin(); CATransaction.setDisableActions(true)
        suggestions.frame = NSRect(x: max(4, x), y: y, width: size.width, height: size.height)
        CATransaction.commit()
    }

    /// Types the rest of suggestion `index` (or the selected one) at the prompt.
    private func acceptSuggestion(_ index: Int?) {
        guard let request = suggesting else { return }
        let i = index ?? suggestions.selected
        guard suggestions.items.indices.contains(i) else { return }
        let item = suggestions.items[i]
        let keys = SuggestionEngine.keystrokes(for: item, request: request)
        if item.keepOpenAfterAccept {
            // Counts as typing, so a folder's contents are suggested next.
            term.lastTypedAt = CACurrentMediaTime()
        } else {
            hideSuggestions()
            term.lastTypedAt = 0
        }
        term.send(txt: keys)
        if index != nil { window?.makeFirstResponder(term) }
    }

    // MARK: state overlays

    func setDimmed(_ dimmed: Bool, animated: Bool = true) {
        fade(dim.layer, to: dimmed ? 1 : 0, duration: animated ? 0.22 : 0)
    }

    private func setRing(visible: Bool, color: NSColor?) {
        if let color { ring.layer?.borderColor = color.cgColor }
        fade(ring.layer, to: visible ? 1 : 0, duration: 0.15)
    }

    func flash() {
        if Settings.shared.audibleBell { NSSound.beep() }
        guard let l = ring.layer else { return }
        l.borderColor = theme.accentColor.cgColor
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 0]
        a.keyTimes = [0, 0.15, 1]
        a.duration = 0.6
        l.add(a, forKey: "bell")
    }

    func appear() {
        guard Motion.enabled, let l = layer else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let rise = CABasicAnimation(keyPath: "transform.translation.y")
        rise.fromValue = -8
        rise.toValue = 0
        rise.isAdditive = true
        let g = CAAnimationGroup()
        g.animations = [fade, rise]
        g.duration = 0.32
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
        l.add(g, forKey: "appear")
    }

    private func fade(_ l: CALayer?, to value: Float, duration: CFTimeInterval) {
        guard let l else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = l.presentation()?.opacity ?? l.opacity
        a.toValue = value
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.opacity = value
        if duration > 0 { l.add(a, forKey: "fade") }
    }

    // MARK: command timing

    /// When the running command began: the moment the shell's mark arrived, or else the first
    /// poll that saw a foreground process.
    private var commandStartedAt: Date?
    private var idleTicks = 0
    private var commandName: String?
    private var lastRecordedDir: String?

    /// Once a second from the window: catches a command that ended without the shell saying so,
    /// and learns the name of the program that is running.
    func poll() {
        if let dir = directory, dir != lastRecordedDir {
            lastRecordedDir = dir
            DirectoryFrecency.record(dir)
        }
        if term.isRunningCommand {
            idleTicks = 0
            if commandStartedAt == nil { commandStartedAt = Date() }
            if commandName == nil { commandName = term.foregroundName }
        } else if commandStartedAt != nil {
            // Pipelines and `&&` chains show no foreground process between their steps.
            idleTicks += 1
            if idleTicks >= 2 { commandFinished(nil) }
        }
    }

    private func commandFinished(_ code: Int32?) {
        guard let since = commandStartedAt else { return }
        commandStartedAt = nil
        let name = commandName
        commandName = nil
        onCommandFinished?(self, code, Date().timeIntervalSince(since), name)
    }

    // MARK: labels

    var directory: String? { term.currentDirectory ?? pendingCwd }

    private var lastBusy: (name: String, at: CFTimeInterval)?

    /// Running state with a short grace period, so loops of quick commands
    /// (`for …; do sleep 1; done`) don't flicker between busy and idle.
    var isBusy: Bool { busyName != nil }

    private var busyName: String? {
        let now = CACurrentMediaTime()
        if term.isRunningCommand {
            let n = term.foregroundName ?? "running"
            lastBusy = (n, now)
            return n
        }
        if let b = lastBusy, now - b.at < 1.6 { return b.name }
        lastBusy = nil
        return nil
    }

    /// How long the current foreground command has been running, once it passes a second.
    var runningDuration: TimeInterval? {
        guard term.isRunningCommand, let since = commandStartedAt else { return nil }
        let elapsed = Date().timeIntervalSince(since)
        return elapsed >= 2 ? elapsed : nil
    }

    var processLabel: String {
        if exited { return exitStatus.map { "exited · \($0)" } ?? "exited" }
        return busyName ?? term.foregroundName ?? (ProcInfo.loginShell as NSString).lastPathComponent
    }

    /// Short label for tabs: the running program, the exit status, or the directory name at a prompt.
    var shortTitle: String {
        if exited { return exitStatus.map { "exit \($0)" } ?? "exited" }
        if let n = busyName { return n }
        if let d = directory {
            let a = ProcInfo.abbreviate(d)
            return a == "~" ? "~" : (a as NSString).lastPathComponent
        }
        return oscTitle.isEmpty ? "shell" : oscTitle
    }

    func terminate() {
        exited = true
        pendingScrollback = nil
        launch = nil
        term.terminate()
    }

    private func processTerminated(exitCode: Int32?) {
        guard !exited else { return }
        exited = true
        exitStatus = exitCode
        // A shell that died on its own (a broken rc file calling `exit`, a crash, SIGHUP) leaves
        // its last words on screen with a note, instead of taking the pane with them; typing
        // `exit` (status 0) still closes it.
        guard exitCode == 0 else {
            term.feed(text: "\r\n\u{1b}[90m[Process completed\(exitCode.map { " · exit \($0)" } ?? "")]\u{1b}[0m\r\n")
            onChange?(self)
            return
        }
        onExit?(self)
    }
}

/// Split container with hairline dividers in the theme's border color.
final class PaneSplitView: NSSplitView {
    var lineColor: NSColor = .separatorColor { didSet { needsDisplay = true } }
    override var dividerThickness: CGFloat { 1 }
    override var dividerColor: NSColor { lineColor }

    /// Divider positions to apply once the split has a size (a restored split).
    var pendingFractions: [CGFloat]? { didSet { needsLayout = true } }

    private var length: CGFloat { isVertical ? bounds.width : bounds.height }

    /// Each pane's share of the space between dividers.
    var fractions: [CGFloat] {
        let space = length - CGFloat(arrangedSubviews.count - 1) * dividerThickness
        guard space > 0 else { return arrangedSubviews.map { _ in 1 / CGFloat(arrangedSubviews.count) } }
        return arrangedSubviews.map { (isVertical ? $0.frame.width : $0.frame.height) / space }
    }

    override func layout() {
        super.layout()
        if let f = pendingFractions, length > 0 {
            pendingFractions = nil
            setFractions(f)
        }
    }

    func equalize() {
        layoutSubtreeIfNeeded()
        setFractions(arrangedSubviews.map { _ in 1 })
    }

    private func setFractions(_ shares: [CGFloat]) {
        let views = arrangedSubviews
        guard views.count > 1, shares.count == views.count else { return }
        let space = length - CGFloat(views.count - 1) * dividerThickness
        let sum = shares.reduce(0, +)
        var pos: CGFloat = 0
        for i in 0..<(views.count - 1) {
            pos += space * shares[i] / sum
            setPosition(pos + dividerThickness * CGFloat(i), ofDividerAt: i)
        }
    }
}
