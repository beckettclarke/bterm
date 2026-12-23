import AppKit

/// A file or folder offered while a path is typed at the prompt.
struct PathEntry: Equatable {
    let name: String
    let isDirectory: Bool
}

/// Works out the path being typed at a shell prompt from the screen alone (no shell
/// integration), and which files and folders could finish it.
enum PathCompletion {
    struct Request: Equatable {
        /// The folder being listed, absolute.
        let directory: String
        /// What's typed of the last path component, as the shell reads it (e.g. "My Fi").
        let partial: String
        /// The same component as it appears on screen, escapes and quotes included (e.g. "My\ Fi").
        let typed: String
        /// The quote the completion is typed inside, if the word is still in one opened before it.
        let quote: Character?
        /// After `cd` and friends only folders are worth offering.
        let foldersOnly: Bool
    }

    private static let folderCommands: Set<String> = ["cd", "pushd", "rmdir"]

    /// The path at the end of `line` (the text left of the cursor, prompt included), if there is one
    /// worth completing: anything with a slash in it, or a bare name after `cd`.
    static func request(for line: String, cwd: String?) -> Request? {
        guard let word = lastWord(of: line) else { return nil }
        var path = word.value
        // `--out=~/Do`, `PATH=/usr/lo`: the path starts after the `=`.
        if let eq = path.firstIndex(of: "="), !path[..<eq].contains("/") {
            path = String(path[path.index(after: eq)...])
        }
        let foldersOnly = word.previous.map { folderCommands.contains($0) } ?? false
        guard !path.contains("://"), !path.hasPrefix("-") else { return nil }
        guard path.contains("/") || (foldersOnly && !path.isEmpty) else { return nil }

        let slash = path.lastIndex(of: "/")
        var dir = slash.map { String(path[...$0]) } ?? ""
        let partial = slash.map { String(path[path.index(after: $0)...]) } ?? path
        // A leading `~` expands unquoted, and after the `=` of an assignment or option.
        if dir.hasPrefix("~/"), word.tildeExpands || path != word.value {
            dir = NSHomeDirectory() + dir.dropFirst()
        } else if !dir.hasPrefix("/") {
            guard let cwd else { return nil }
            dir = (cwd as NSString).appendingPathComponent(dir)
        }
        return Request(directory: (dir as NSString).standardizingPath, partial: partial,
                       typed: word.typedComponent, quote: word.quote, foldersOnly: foldersOnly)
    }

    // MARK: reading the line

    private struct Word {
        var typed = ""
        var value = ""
        /// Screen text and value since the last `/`.
        var typedComponent = ""
        /// Set while the word is inside quotes; `quoteInComponent` when they opened after the last `/`.
        var quote: Character?
        var quoteInComponent = false
        var tildeExpands = false
        var previous: String?
    }

    /// Splits the line like a shell would, keeping the last word.
    private static func lastWord(of line: String) -> Word? {
        var start = line.startIndex
        while true {
            var word = Word()
            var previous: String?
            var escaped = false
            var openQuoteIndex: String.Index?
            var openQuoteAtBoundary = true
            var prevChar: Character?

            func append(_ c: Character, literal: Bool) {
                if word.typed.isEmpty { word.tildeExpands = c == "~" && !literal }
                word.typed.append(c)
                word.typedComponent.append(c)
            }
            func addValue(_ c: Character) {
                word.value.append(c)
                if c == "/" { word.typedComponent = ""; word.quoteInComponent = false }
            }
            func flush() {
                if !word.typed.isEmpty { previous = word.value }
                word = Word()
            }

            let boundaries: Set<Character> = [" ", "\t", ";", "|", "&", "(", ")", "<", ">", "=", "/"]
            var idx = start
            while idx < line.endIndex {
                let c = line[idx]
                defer { prevChar = c; idx = line.index(after: idx) }
                if escaped {
                    append(c, literal: true)
                    addValue(c)
                    escaped = false
                    continue
                }
                if let q = word.quote {
                    append(c, literal: true)
                    if c == q { word.quote = nil; word.quoteInComponent = false; openQuoteIndex = nil }
                    else if c == "\\" && q == "\"" { escaped = true }
                    else { addValue(c) }
                    continue
                }
                switch c {
                case "\\":
                    append(c, literal: true)
                    escaped = true
                case "'", "\"":
                    append(c, literal: true)
                    word.quote = c
                    word.quoteInComponent = true
                    openQuoteIndex = idx
                    openQuoteAtBoundary = prevChar.map { boundaries.contains($0) } ?? true
                case " ", "\t", ";", "|", "&", "(", ")", "<", ">":
                    flush()
                default:
                    append(c, literal: false)
                    addValue(c)
                }
            }
            // An unclosed apostrophe mid-word (e.g. a folder like "Bob's Project" in the prompt)
            // isn't a real shell quote; restart after it so the command that follows parses cleanly.
            if let qIdx = openQuoteIndex, !openQuoteAtBoundary {
                start = line.index(after: qIdx)
                continue
            }
            // A trailing backslash is half an escape; wait for the next key.
            guard !escaped else { return nil }
            word.previous = previous
            // Text replaced by a completion starts after the quote when the quote is part of it.
            if word.quote != nil, word.quoteInComponent { word.quote = nil }
            return word
        }
    }

    // MARK: listing

    private static let queue = DispatchQueue(label: "bterm.path-suggestions", qos: .userInitiated)
    /// Recent listings, so each keystroke in the same folder doesn't read it again.
    private static var cache: [String: (at: Date, entries: [PathEntry])] = [:]

    /// Matching entries, read off the main thread; `done` runs on the main thread.
    static func entries(for request: Request, limit: Int = 200, done: @escaping ([PathEntry]) -> Void) {
        queue.async {
            let all = listing(of: request.directory)
            let partial = request.partial
            let showHidden = partial.hasPrefix(".")
            var matches = all.filter { e in
                if request.foldersOnly && !e.isDirectory { return false }
                if !showHidden && e.name.hasPrefix(".") { return false }
                return partial.isEmpty || e.name.range(of: partial, options: [.caseInsensitive, .anchored]) != nil
            }
            // Exact-case matches first, then Finder order.
            matches.sort { a, b in
                let ea = a.name.hasPrefix(partial), eb = b.name.hasPrefix(partial)
                if ea != eb { return ea }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            if matches.count > limit { matches.removeLast(matches.count - limit) }
            DispatchQueue.main.async { done(matches) }
        }
    }

    private static func listing(of dir: String) -> [PathEntry] {
        if let hit = cache[dir], Date().timeIntervalSince(hit.at) < 3 { return hit.entries }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let urls = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true),
                                                includingPropertiesForKeys: keys)) ?? []
        let entries: [PathEntry] = urls.compactMap { url in
            let name = url.lastPathComponent
            // Names a line editor can't take as typed (newlines, control characters).
            guard !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            var isDir = values?.isDirectory ?? false
            if values?.isSymbolicLink == true {
                var target: ObjCBool = false
                isDir = fm.fileExists(atPath: url.path, isDirectory: &target) && target.boolValue
            }
            return PathEntry(name: name, isDirectory: isDir)
        }
        if cache.count > 32 { cache.removeAll() }
        cache[dir] = (Date(), entries)
        return entries
    }

    // MARK: completing

    /// The bytes to send to the shell so the typed component becomes `entry`.
    static func keystrokes(for entry: PathEntry, request: Request) -> String {
        var text = escape(entry.name, quote: request.quote)
        if entry.isDirectory { text += "/" }
        else if request.quote == nil { text += " " }
        if text.hasPrefix(request.typed) { return String(text.dropFirst(request.typed.count)) }
        // A different case or escaping than what's typed: rub it out and type it fresh.
        return String(repeating: "\u{7f}", count: request.typed.count) + text
    }

    private static func escape(_ name: String, quote: Character?) -> String {
        let special: Set<Character>
        switch quote {
        case "'": return name.replacingOccurrences(of: "'", with: "'\\''")
        case "\"": special = ["\"", "\\", "$", "`"]
        default: special = Set(" \t'\"\\$`!&;|()<>*?[]{}#^")
        }
        var out = ""
        for (i, c) in name.enumerated() {
            if special.contains(c) || (quote == nil && i == 0 && (c == "~" || c == "=")) { out.append("\\") }
            out.append(c)
        }
        return out
    }
}

/// The list of suggestions shown under the cursor. Names are drawn in the terminal's font so
/// they line up with what's typed.
final class PathSuggestionView: NSView {
    static let maxRows = 8
    private static let pad: CGFloat = 4
    /// Space left of each name for its icon; the view is offset by this so names sit under the text.
    static let nameInset: CGFloat = 30

    var onPick: ((Int) -> Void)?
    private(set) var entries: [PathEntry] = []
    private(set) var selected = 0
    private var top = 0
    private var partialLength = 0
    private var directory = ""
    private var font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private var theme = Settings.shared.theme

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: -6)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var rowHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + 8 }

    func apply(theme: Theme, font: NSFont) {
        self.theme = theme
        self.font = font
        layer?.backgroundColor = theme.panelColor.cgColor
        layer?.borderColor = theme.borderColor.cgColor
        layer?.shadowOpacity = theme.isDark ? 0.45 : 0.16
        needsDisplay = true
    }

    func show(_ entries: [PathEntry], in directory: String, partialLength: Int) {
        let keep = self.entries.indices.contains(selected) && directory == self.directory ? self.entries[selected] : nil
        self.directory = directory
        self.entries = entries
        self.partialLength = partialLength
        top = 0
        select(keep.flatMap { entries.firstIndex(of: $0) } ?? 0)
        needsDisplay = true
    }

    func move(_ d: Int) {
        guard !entries.isEmpty else { return }
        select(selected + d)
    }

    private func select(_ i: Int) {
        selected = max(0, min(i, entries.count - 1))
        let visible = min(entries.count, PathSuggestionView.maxRows)
        if selected < top { top = selected }
        if selected >= top + visible { top = selected - visible + 1 }
        needsDisplay = true
    }

    private var nameAttrs: [NSAttributedString.Key: Any] { [.font: font] }

    var preferredSize: NSSize {
        let widest = entries.prefix(60).map { ($0.name as NSString).size(withAttributes: nameAttrs).width + ($0.isDirectory ? 10 : 0) }.max() ?? 0
        let w = PathSuggestionView.nameInset + ceil(widest) + 44
        let rows = CGFloat(min(entries.count, PathSuggestionView.maxRows))
        return NSSize(width: min(max(w, 180), 460), height: rows * rowHeight + PathSuggestionView.pad * 2)
    }

    private func rowRect(_ i: Int) -> NSRect {
        let p = PathSuggestionView.pad
        return NSRect(x: p, y: p + CGFloat(i - top) * rowHeight, width: bounds.width - p * 2, height: rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let end = min(entries.count, top + PathSuggestionView.maxRows)
        guard top < end else { return }
        for i in top..<end {
            let r = rowRect(i)
            let e = entries[i]
            if i == selected {
                theme.hoverColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            }
            FileIcons.image(for: FileIcons.token(for: e.name, isDirectory: e.isDirectory), theme: theme).draw(in: NSRect(x: r.minX + 5, y: (r.midY - 8).rounded(), width: 16, height: 16),
                              from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

            var right = r.maxX - 6
            if i == selected { right -= drawKbd("⇥", rightEdge: right, theme: theme, in: r) + 8 }

            let name = NSMutableAttributedString(string: e.name, attributes: [
                .font: font, .foregroundColor: theme.fgColor.withAlphaComponent(0.72)])
            let matched = min(partialLength, (e.name as NSString).length)
            if matched > 0 {
                name.addAttribute(.foregroundColor, value: theme.fgColor, range: NSRange(location: 0, length: matched))
            }
            if e.isDirectory {
                name.append(NSAttributedString(string: "/", attributes: [.font: font, .foregroundColor: theme.mutedColor]))
            }
            let x = bounds.minX + PathSuggestionView.nameInset
            let h = name.size().height
            name.draw(with: NSRect(x: x, y: r.midY - h / 2, width: max(0, right - x), height: h),
                      options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func index(at p: NSPoint) -> Int? {
        let i = Int((p.y - PathSuggestionView.pad) / rowHeight) + top
        return entries.indices.contains(i) && p.y >= PathSuggestionView.pad ? i : nil
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onPick?(i) }
    }

    override func scrollWheel(with event: NSEvent) {
        let visible = min(entries.count, PathSuggestionView.maxRows)
        let maxTop = max(0, entries.count - visible)
        let step = event.scrollingDeltaY > 0 ? -1 : (event.scrollingDeltaY < 0 ? 1 : 0)
        let nt = max(0, min(maxTop, top + step))
        guard nt != top else { return }
        top = nt
        selected = max(top, min(selected, top + visible - 1))
        needsDisplay = true
    }
}
