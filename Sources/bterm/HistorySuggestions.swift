import AppKit

/// Reads per-pane and global shell history files off the main thread, powers inline ghost
/// completions at the prompt, and drives the native fuzzy history picker (⇧⌘R).
struct HistoryEntry: Equatable {
    let command: String
    let date: Date?
    let fromPane: Bool
}

enum HistoryStore {
    private static let queue = DispatchQueue(label: "bterm.history-store", qos: .userInitiated)
    private static var fileCache: [String: (mtime: Date?, entries: [HistoryEntry])] = [:]

    /// Loads deduplicated history entries (newest first), prioritizing the pane's own history.
    static func load(paneHistoryID: String, limit: Int = 2000, done: @escaping ([HistoryEntry]) -> Void) {
        queue.async {
            let paneURL = PaneHistory.fileURL(for: paneHistoryID)
            let paneEntries = readFile(paneURL, fromPane: true)
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            let zshEntries = readFile(home.appendingPathComponent(".zsh_history"), fromPane: false)
            let bashEntries = readFile(home.appendingPathComponent(".bash_history"), fromPane: false)

            // Pane history first (newest to oldest), then global shell history (newest to oldest).
            var seen: Set<String> = []
            var merged: [HistoryEntry] = []
            merged.reserveCapacity(min(limit, paneEntries.count + zshEntries.count + bashEntries.count))

            for list in [paneEntries, zshEntries, bashEntries] {
                for entry in list.reversed() {
                    guard seen.insert(entry.command).inserted else { continue }
                    merged.append(entry)
                    if merged.count >= limit { break }
                }
                if merged.count >= limit { break }
            }
            DispatchQueue.main.async { done(merged) }
        }
    }

    /// Finds the best ghost-text completion suffix for `prefix` (ranking this pane's history first).
    static func ghostCompletion(for prefix: String, paneHistoryID: String, done: @escaping (String?) -> Void) {
        guard prefix.count >= 2 else { return DispatchQueue.main.async { done(nil) } }
        queue.async {
            let paneURL = PaneHistory.fileURL(for: paneHistoryID)
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            let sources = [
                readFile(paneURL, fromPane: true),
                readFile(home.appendingPathComponent(".zsh_history"), fromPane: false),
                readFile(home.appendingPathComponent(".bash_history"), fromPane: false),
            ]
            for list in sources {
                for entry in list.reversed() {
                    if entry.command.count > prefix.count,
                       entry.command.hasPrefix(prefix),
                       !entry.command.contains("\n") {
                        let suffix = String(entry.command.dropFirst(prefix.count))
                        DispatchQueue.main.async { done(suffix) }
                        return
                    }
                }
            }
            DispatchQueue.main.async { done(nil) }
        }
    }

    private static func readFile(_ url: URL, fromPane: Bool) -> [HistoryEntry] {
        let path = url.path
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let hit = fileCache[path], hit.mtime == mtime { return hit.entries }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            fileCache[path] = (mtime, [])
            return []
        }
        // Only decode the tail if a user's history file is huge (> 2 MB).
        let slice = data.count > 2_000_000 ? data.suffix(2_000_000) : data[...]
        let entries = parse(data: slice, fromPane: fromPane)
        if fileCache.count > 32 { fileCache.removeAll() }
        fileCache[path] = (mtime, entries)
        return entries
    }

    /// Parses zsh extended (`: 1700000000:0;cmd`), metafied zsh bytes, and plain bash history lines.
    private static func parse(data: Data.SubSequence, fromPane: Bool) -> [HistoryEntry] {
        // Un-metafy zsh history bytes (0x83 followed by byte ^ 0x20).
        var clean = Data()
        clean.reserveCapacity(data.count)
        var i = data.startIndex
        while i < data.endIndex {
            let b = data[i]
            if b == 0x83 {
                let next = data.index(after: i)
                if next < data.endIndex {
                    clean.append(data[next] ^ 0x20)
                    i = data.index(after: next)
                    continue
                }
            }
            clean.append(b)
            i = data.index(after: i)
        }

        let text = String(decoding: clean, as: UTF8.self)
        var out: [HistoryEntry] = []
        var pendingCommand: String?
        var pendingDate: Date?

        func flushPending() {
            if let cmd = pendingCommand?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty {
                out.append(HistoryEntry(command: cmd, date: pendingDate, fromPane: fromPane))
            }
            pendingCommand = nil
            pendingDate = nil
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if let prev = pendingCommand {
                // Multi-line zsh command continuation (previous line ended with `\`).
                let joined = prev + "\n" + line
                if joined.hasSuffix("\\") {
                    pendingCommand = String(joined.dropLast())
                } else {
                    pendingCommand = joined
                    flushPending()
                }
                continue
            }
            if line.hasPrefix(": "), let semi = line.firstIndex(of: ";") {
                let meta = line[line.index(line.startIndex, offsetBy: 2)..<semi]
                let ts = meta.split(separator: ":").first.flatMap { TimeInterval($0) }
                let date = ts.map { Date(timeIntervalSince1970: $0) }
                let cmd = String(line[line.index(after: semi)...])
                if cmd.hasSuffix("\\") {
                    pendingCommand = String(cmd.dropLast())
                    pendingDate = date
                } else {
                    let trimmed = cmd.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { out.append(HistoryEntry(command: trimmed, date: date, fromPane: fromPane)) }
                }
            } else if !line.hasPrefix("#") {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { out.append(HistoryEntry(command: trimmed, date: nil, fromPane: fromPane)) }
            }
        }
        flushPending()
        return out
    }
}

/// Dimmed inline ghost text drawn immediately after the terminal caret.
final class GhostTextView: PassthroughView {
    private(set) var text = ""
    private var font = Settings.shared.font
    private var theme = Settings.shared.theme

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func apply(theme: Theme, font: NSFont) {
        self.theme = theme
        self.font = font
        needsDisplay = true
    }

    func set(_ suffix: String) {
        guard suffix != text else { return }
        text = suffix
        isHidden = suffix.isEmpty
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: theme.mutedColor.withAlphaComponent(0.52),
        ]
        let s = NSAttributedString(string: text, attributes: attrs)
        let h = ceil(font.ascender - font.descender)
        s.draw(with: NSRect(x: 0, y: max(0, (bounds.height - h) / 2), width: bounds.width, height: h),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// Native fuzzy history search overlay (⇧⌘R), styled to match the Command Palette.
final class HistoryPickerView: NSView, NSTextFieldDelegate {
    /// Called with `(command, executeImmediately)`.
    var onPick: ((String, Bool) -> Void)?
    var onClose: (() -> Void)?

    private let backdrop = NSView()
    private let panel = NSView()
    private let searchIcon = NSImageView()
    private let field = NSTextField()
    private let separator = NSView()
    private let list = HistoryList()
    private let footer = HistoryFooter()
    private var allEntries: [HistoryEntry] = []
    private var theme: Theme
    private(set) var closing = false

    static let width: CGFloat = 640

    init(entries: [HistoryEntry], theme: Theme) {
        self.allEntries = entries
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true

        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.45 : 0.14).cgColor
        addSubview(backdrop)

        panel.wantsLayer = true
        if let l = panel.layer {
            l.backgroundColor = theme.panelColor.cgColor
            l.cornerRadius = 12
            l.borderWidth = 1
            l.borderColor = theme.borderColor.cgColor
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = theme.isDark ? 0.5 : 0.16
            l.shadowRadius = 30
            l.shadowOffset = CGSize(width: 0, height: -12)
        }
        addSubview(panel)

        searchIcon.image = NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        searchIcon.contentTintColor = theme.mutedColor
        panel.addSubview(searchIcon)

        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 15)
        field.textColor = theme.fgColor
        field.placeholderAttributedString = NSAttributedString(string: "Search command history…", attributes: [
            .foregroundColor: theme.mutedColor, .font: NSFont.systemFont(ofSize: 15)])
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        panel.addSubview(field)

        separator.wantsLayer = true
        separator.layer?.backgroundColor = theme.borderColor.cgColor
        panel.addSubview(separator)

        list.theme = theme
        list.onPick = { [weak self] i, run in self?.pick(i, run: run) }
        panel.addSubview(list)

        footer.theme = theme
        panel.addSubview(footer)
        filter()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func present(in host: NSView) {
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(field)
        if let editor = field.currentEditor() as? NSTextView {
            editor.insertionPointColor = theme.accentColor
            editor.selectedTextAttributes = [.backgroundColor: NSColor(hex: theme.selection)]
        }
        guard Motion.enabled else { return }
        backdrop.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.2), forKey: nil)
        guard let l = panel.layer else { return }
        let g = CAAnimationGroup()
        g.animations = [Motion.fade(from: 0, to: 1, duration: 0.16),
                        Motion.spring("transform", response: 0.3, damping: 0.85,
                                      from: Motion.scale(0.965, size: panel.bounds.size),
                                      to: CATransform3DIdentity)]
        g.duration = 0.32
        l.add(g, forKey: nil)
    }

    func dismiss() {
        guard !closing else { return }
        closing = true
        onClose?()
        guard Motion.enabled else { removeFromSuperview(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperview() }
        for l in [backdrop.layer, panel.layer] {
            let f = Motion.fade(from: 1, to: 0, duration: 0.14)
            f.fillMode = .forwards
            f.isRemovedOnCompletion = false
            l?.add(f, forKey: nil)
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        let w = min(HistoryPickerView.width, bounds.width - 32)
        let rows = CGFloat(min(max(list.rows.count, 1), HistoryList.maxRows))
        let listH = rows * HistoryList.rowH + 12
        let h = 52 + 1 + listH + 36
        let y = max(16, min(bounds.height * 0.13, bounds.height - h - 16))
        panel.frame = NSRect(x: (bounds.width - w) / 2, y: y, width: w, height: h)
        // panel is not flipped
        searchIcon.frame = NSRect(x: 18, y: h - 52 + 17, width: 18, height: 18)
        field.frame = NSRect(x: 46, y: h - 52 + 15, width: w - 64, height: 22)
        separator.frame = NSRect(x: 0, y: h - 53, width: w, height: 1)
        list.frame = NSRect(x: 0, y: 36, width: w, height: listH)
        footer.frame = NSRect(x: 0, y: 0, width: w, height: 36)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !panel.frame.contains(p) { dismiss() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !closing else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        if (event.keyCode == 36 || event.keyCode == 76) && mods == .command {
            pick(list.selected, run: true)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func filter() {
        let q = field.stringValue
        if q.isEmpty {
            list.rows = allEntries.prefix(200).map { HistoryList.Row(entry: $0, matches: []) }
        } else {
            var scored: [(HistoryEntry, Int, [Int])] = []
            for entry in allEntries {
                if let m = fuzzyMatch(q, entry.command) {
                    let paneBonus = entry.fromPane ? 15 : 0
                    scored.append((entry, m.score + paneBonus, m.indices))
                }
            }
            scored.sort { $0.1 > $1.1 }
            list.rows = scored.prefix(200).map { HistoryList.Row(entry: $0.0, matches: Set($0.2)) }
        }
        list.select(0, animated: false)
        needsLayout = true
    }

    private func pick(_ i: Int, run: Bool) {
        guard list.rows.indices.contains(i) else { return }
        let cmd = list.rows[i].entry.command
        dismiss()
        DispatchQueue.main.async { [weak self] in self?.onPick?(cmd, run) }
    }

    func controlTextDidChange(_ obj: Notification) { filter() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(moveUp(_:)), #selector(insertBacktab(_:)):
            list.move(-1); return true
        case #selector(moveDown(_:)), #selector(insertTab(_:)):
            list.move(1); return true
        case #selector(insertNewline(_:)):
            let run = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            pick(list.selected, run: run); return true
        case #selector(cancelOperation(_:)):
            dismiss(); return true
        default:
            return false
        }
    }
}

private final class HistoryList: NSView {
    struct Row {
        let entry: HistoryEntry
        let matches: Set<Int>
    }

    static let rowH: CGFloat = 34
    static let maxRows = 10

    var theme = Settings.shared.theme { didSet { highlight.backgroundColor = theme.hoverColor.cgColor } }
    var rows: [Row] = [] { didSet { top = 0; canvas.needsDisplay = true } }
    private(set) var selected = 0
    var onPick: ((Int, Bool) -> Void)?
    private var top = 0
    private let highlightView = PassthroughView()
    private var highlight: CALayer { highlightView.layer! }
    private let accentBar = CALayer()
    private let canvas = HistoryCanvas()
    private var tracking: NSTrackingArea?
    private var lastMouse: NSPoint?

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        highlightView.wantsLayer = true
        addSubview(highlightView)
        canvas.list = self
        addSubview(canvas)
        highlight.cornerRadius = 7
        highlight.backgroundColor = theme.hoverColor.cgColor
        highlight.addSublayer(accentBar)
        accentBar.cornerRadius = 1
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func move(_ d: Int) {
        guard !rows.isEmpty else { return }
        select((selected + d + rows.count) % rows.count, animated: true)
    }

    func select(_ i: Int, animated: Bool) {
        guard !rows.isEmpty else { highlight.opacity = 0; return }
        selected = max(0, min(i, rows.count - 1))
        let visible = min(rows.count, HistoryList.maxRows)
        let oldTop = top
        if selected < top { top = selected }
        if selected >= top + visible { top = selected - visible + 1 }
        if top != oldTop { canvas.needsDisplay = true }
        placeHighlight(animated: animated && top == oldTop)
    }

    private func rowRect(_ i: Int) -> NSRect {
        NSRect(x: 8, y: 6 + CGFloat(i - top) * HistoryList.rowH, width: bounds.width - 16, height: HistoryList.rowH)
    }

    private func placeHighlight(animated: Bool) {
        let r = rowRect(selected)
        highlight.opacity = 1
        if animated { animate(0.16) { highlightView.animator().frame = r } } else { highlightView.frame = r }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        accentBar.backgroundColor = theme.accentColor.cgColor
        accentBar.frame = NSRect(x: 0, y: 8, width: 2, height: HistoryList.rowH - 16)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        placeHighlight(animated: false)
    }

    func drawRows() {
        if rows.isEmpty {
            let s = NSAttributedString(string: "No matching commands", attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: theme.mutedColor])
            s.draw(at: NSPoint(x: (bounds.width - s.size().width) / 2, y: 14))
            return
        }
        let mono = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        let monoBold = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .bold)
        let now = Date()
        let end = min(rows.count, top + HistoryList.maxRows)
        for i in top..<end {
            let r = rowRect(i)
            let row = rows[i]
            let display = row.entry.command.replacingOccurrences(of: "\n", with: " ↵ ")

            var right = r.maxX - 10
            var metaParts: [String] = []
            if row.entry.fromPane { metaParts.append("pane") }
            if let d = row.entry.date { metaParts.append(Self.relativeFormatter.localizedString(for: d, relativeTo: now)) }
            if !metaParts.isEmpty {
                let meta = NSAttributedString(string: metaParts.joined(separator: " · "), attributes: [
                    .font: NSFont.systemFont(ofSize: 11), .foregroundColor: theme.mutedColor])
                let ms = meta.size()
                meta.draw(at: NSPoint(x: right - ms.width, y: r.midY - ms.height / 2))
                right -= ceil(ms.width) + 14
            }

            let cmd = NSMutableAttributedString(string: display, attributes: [
                .font: mono, .foregroundColor: theme.fgColor.withAlphaComponent(0.84)])
            let ns = display as NSString
            for idx in row.matches where idx >= 0 && idx < ns.length {
                cmd.addAttributes([.foregroundColor: theme.fgColor, .font: monoBold],
                                  range: NSRange(location: idx, length: 1))
            }
            let h = cmd.size().height
            cmd.draw(with: NSRect(x: r.minX + 14, y: r.midY - h / 2, width: max(0, right - (r.minX + 14)), height: h),
                     options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func index(at p: NSPoint) -> Int? {
        let i = Int((p.y - 6) / HistoryList.rowH) + top
        return rows.indices.contains(i) && p.y >= 6 ? i : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let last = lastMouse, hypot(last.x - p.x, last.y - p.y) < 1 { return }
        lastMouse = p
        if let i = index(at: p), i != selected { select(i, animated: true) }
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) {
            onPick?(i, event.modifierFlags.contains(.command))
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let visible = min(rows.count, HistoryList.maxRows)
        let maxTop = max(0, rows.count - visible)
        let step = event.scrollingDeltaY > 0 ? -1 : (event.scrollingDeltaY < 0 ? 1 : 0)
        let nt = max(0, min(maxTop, top + step))
        guard nt != top else { return }
        top = nt
        selected = max(top, min(selected, top + visible - 1))
        placeHighlight(animated: false)
        canvas.needsDisplay = true
    }
}

private final class HistoryCanvas: NSView {
    weak var list: HistoryList?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { list?.drawRows() }
}

private final class HistoryFooter: NSView {
    var theme = Settings.shared.theme

    override func draw(_ dirtyRect: NSRect) {
        theme.borderColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
        let brand = NSAttributedString(string: "History", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: theme.mutedColor])
        brand.draw(at: NSPoint(x: 18, y: (bounds.height - brand.size().height) / 2))
        var right = bounds.width - 14
        for (k, label) in [("esc", "Close"), ("⌘↩", "Run"), ("↩", "Insert")] {
            let l = NSAttributedString(string: label, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: theme.mutedColor])
            let ls = l.size()
            l.draw(at: NSPoint(x: right - ls.width, y: (bounds.height - ls.height) / 2))
            right -= ls.width + 6
            right -= drawKbd(k, rightEdge: right, theme: theme, in: bounds) + 16
        }
    }
}
