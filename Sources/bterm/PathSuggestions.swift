import AppKit

/// A single item offered in the cursor-anchored suggestion popover while typing at a shell prompt.
struct SuggestionItem: Equatable {
    enum Icon: Equatable {
        case file(name: String, isDirectory: Bool)
        case symbol(String, ansiIndex: Int?)
        case badge(String, ansiIndex: Int)
    }

    let title: String
    let detail: String?
    let insert: String
    let icon: Icon
    /// Character indices in `title` that matched the query (prefix or fuzzy).
    let matchIndices: [Int]
    let appendSlash: Bool
    let appendSpace: Bool
    let escapeForShell: Bool
    /// When true, accepting keeps the typing timer active so the next level suggests immediately.
    let keepOpenAfterAccept: Bool

    init(title: String, detail: String? = nil, insert: String? = nil, icon: Icon,
         matchIndices: [Int] = [], appendSlash: Bool = false, appendSpace: Bool = true,
         escapeForShell: Bool = true, keepOpenAfterAccept: Bool = false) {
        self.title = title
        self.detail = detail
        self.insert = insert ?? title
        self.icon = icon
        self.matchIndices = matchIndices
        self.appendSlash = appendSlash
        self.appendSpace = appendSpace
        self.escapeForShell = escapeForShell
        self.keepOpenAfterAccept = keepOpenAfterAccept
    }
}

/// Parses the visible text left of the cursor into the current shell command and the word being typed.
struct PromptLine: Equatable {
    struct Word: Equatable {
        var typed = ""
        var value = ""
        /// Screen text since the last `/`.
        var typedComponent = ""
        /// Active quote opened before the current path component (nil if unquoted or opened inside it).
        var quote: Character?
        /// Active quote opened anywhere in the word (for non-path completions).
        var wordQuote: Character?
        var tildeExpands = false
    }

    /// Completed words in the current command (after stripping prompt prefixes and chain operators).
    let commandWords: [String]
    /// The word currently under the cursor (empty when `trailingSpace` is true).
    let current: Word
    /// True when the cursor sits immediately after whitespace.
    let trailingSpace: Bool
    /// Raw text after the prompt prefix (if any), for history matching.
    let commandText: String

    /// The primary command name (first word of the current pipeline/segment), e.g. `"git"`.
    var command: String? { commandWords.first }
    /// The word immediately before the current word, e.g. `"checkout"` or `"cd"`.
    var previous: String? { commandWords.last }

    /// Splits `line` like a shell would, keeping the words of the current command segment.
    static func parse(_ line: String) -> PromptLine? {
        var start = line.startIndex
        while true {
            var segmentWords: [String] = []
            var segmentStart = start
            var word = Word()
            var quoteInComponent = false
            var escaped = false
            var openQuoteIndex: String.Index?
            var openQuoteAtBoundary = true
            var prevChar: Character?
            var endedWithSpace = false

            func append(_ c: Character, literal: Bool) {
                if word.typed.isEmpty { word.tildeExpands = c == "~" && !literal }
                word.typed.append(c)
                word.typedComponent.append(c)
            }
            func addValue(_ c: Character) {
                word.value.append(c)
                if c == "/" { word.typedComponent = ""; quoteInComponent = false }
            }
            func flushWord() {
                if !word.typed.isEmpty { segmentWords.append(word.value) }
                word = Word()
                quoteInComponent = false
            }

            let boundaries: Set<Character> = [" ", "\t", ";", "|", "&", "(", ")", "<", ">", "=", "/"]
            var idx = start
            while idx < line.endIndex {
                let c = line[idx]
                let nextIdx = line.index(after: idx)
                defer { prevChar = c; idx = nextIdx }
                if escaped {
                    endedWithSpace = false
                    append(c, literal: true)
                    addValue(c)
                    escaped = false
                    continue
                }
                if let q = word.wordQuote {
                    endedWithSpace = false
                    append(c, literal: true)
                    if c == q {
                        word.wordQuote = nil
                        word.quote = nil
                        quoteInComponent = false
                        openQuoteIndex = nil
                    } else if c == "\\" && q == "\"" {
                        escaped = true
                    } else {
                        addValue(c)
                    }
                    continue
                }
                switch c {
                case "\\":
                    endedWithSpace = false
                    append(c, literal: true)
                    escaped = true
                case "'", "\"":
                    endedWithSpace = false
                    append(c, literal: true)
                    word.wordQuote = c
                    word.quote = c
                    quoteInComponent = true
                    openQuoteIndex = idx
                    openQuoteAtBoundary = prevChar.map { boundaries.contains($0) } ?? true
                case " ", "\t":
                    flushWord()
                    endedWithSpace = true
                case ";", "|", "&", "(", ")", "<", ">":
                    flushWord()
                    segmentWords.removeAll()
                    segmentStart = nextIdx
                    endedWithSpace = true
                default:
                    endedWithSpace = false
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

            // Strip any prompt prefix tokens (e.g. "~/dev on main ❯ ") so `commandWords` starts at the real command.
            let stripped = stripPrompt(from: segmentWords)
            var finalWord = word
            if finalWord.quote != nil, quoteInComponent { finalWord.quote = nil }

            let rawSegment = String(line[segmentStart...])
            let cmdText = stripPromptText(from: rawSegment)
            return PromptLine(commandWords: stripped, current: finalWord,
                              trailingSpace: endedWithSpace && finalWord.typed.isEmpty,
                              commandText: cmdText)
        }
    }

    private static let promptSymbols: Set<String> = ["❯", "➜", "›", "»", "λ", "$", "%", "#", "→", "▶", "▸"]
    private static let promptSuffixes: Set<Character> = ["❯", "➜", "›", "»", "λ", "$", "%", "#"]

    /// Removes prompt tokens up to the last recognizable prompt marker (`❯`, `%`, `$`, `user@host:~$`, etc.).
    private static func stripPrompt(from words: [String]) -> [String] {
        var cut = -1
        for (i, w) in words.enumerated() {
            if promptSymbols.contains(w) {
                cut = i
            } else if w.count > 1, let last = w.last, promptSuffixes.contains(last), !w.hasPrefix("$") {
                cut = i
            }
        }
        return cut >= 0 ? Array(words[(cut + 1)...]) : words
    }

    /// Extracts the typed command string after the last prompt marker + space.
    private static func stripPromptText(from raw: String) -> String {
        // Look for the last prompt marker followed by whitespace.
        var best: String.Index?
        var i = raw.startIndex
        while i < raw.endIndex {
            let c = raw[i]
            let next = raw.index(after: i)
            if promptSuffixes.contains(c), next < raw.endIndex, raw[next] == " " {
                // Skip `$VAR` (where `$` is followed by non-space, already excluded by `raw[next] == " "`).
                // Skip `foo % ` only if `$` isn't preceded by `\` (escaped).
                let escaped = i > raw.startIndex && raw[raw.index(before: i)] == "\\"
                if !escaped {
                    var after = next
                    while after < raw.endIndex && raw[after] == " " { after = raw.index(after: after) }
                    best = after
                }
            }
            i = next
        }
        if let best { return String(raw[best...]) }
        return raw.trimmingCharacters(in: .whitespaces)
    }
}

/// Identifies a pending or active suggestion lookup so stale async results are ignored and
/// selection survives while narrowing within the same scope.
struct SuggestionRequest: Equatable {
    enum Kind: Equatable {
        case path(PathCompletion.Request)
        case gitBranch(repoDir: String, partial: String)
        case gitFiles(repoDir: String, partial: String)
        case task(runner: String, cwd: String, partial: String)
        case sshHost(partial: String)
        case process(byName: Bool, partial: String)
        case envVar(cwd: String?, partial: String)
        case flag(command: String, subcommand: String?, partial: String)
    }

    let kind: Kind
    /// Screen text that accepting a suggestion will replace.
    let typed: String
    /// Active quote enclosing `typed`, if any.
    let quote: Character?
    /// Identifies the conceptual list (e.g. a directory or git repo) so selection stays pinned across keystrokes.
    let scopeKey: String
}

/// Coordinates all inline suggestion providers for a prompt line.
enum SuggestionEngine {
    /// Picks the best suggestion provider for `line` in `cwd`, or nil if nothing should be suggested.
    static func request(for line: String, cwd: String?) -> SuggestionRequest? {
        guard let parsed = PromptLine.parse(line) else { return nil }
        let word = parsed.current

        // 1. Environment variables (`$VAR`, `${VAR`).
        if let req = envRequest(for: parsed, cwd: cwd) { return req }

        // 2. CLI flags (`-` or `--` after a command).
        if let req = flagRequest(for: parsed) { return req }

        // 3. Git branches & dirty files.
        if let req = gitRequest(for: parsed, cwd: cwd) { return req }

        // 4. Project scripts / tasks (`npm run `, `make `, `just `, `cargo `, `swift run `).
        if let req = taskRequest(for: parsed, cwd: cwd) { return req }

        // 5. SSH hosts (`ssh `, `scp `, `rsync `).
        if let req = sshRequest(for: parsed) { return req }

        // 6. Running processes (`kill `, `pkill `).
        if let req = processRequest(for: parsed) { return req }

        // 7. Files & folders (including frecency `cd` jumps).
        if let pathReq = PathCompletion.request(for: parsed, cwd: cwd) {
            return SuggestionRequest(kind: .path(pathReq), typed: pathReq.typed,
                                     quote: pathReq.quote, scopeKey: "path:\(pathReq.directory):\(pathReq.foldersOnly)")
        }
        _ = word
        return nil
    }

    /// Computes matching items off the main thread; `done` always runs on the main thread.
    static func items(for request: SuggestionRequest, done: @escaping ([SuggestionItem]) -> Void) {
        switch request.kind {
        case .path(let req):
            PathCompletion.items(for: req, done: done)
        case .gitBranch, .gitFiles, .task, .sshHost, .process, .envVar, .flag:
            // Providers hooked in dedicated modules; override via static closures below.
            if let handler = extraHandlers[request.kindTag] {
                handler(request, done)
            } else {
                DispatchQueue.main.async { done([]) }
            }
        }
    }

    // Extension points filled in by dedicated provider files (GitSuggestions, TaskSuggestions, etc.).
    typealias RequestBuilder = (PromptLine, String?) -> SuggestionRequest?
    typealias ItemHandler = (SuggestionRequest, @escaping ([SuggestionItem]) -> Void) -> Void

    static var gitBuilder: RequestBuilder?
    static var taskBuilder: RequestBuilder?
    static var sshBuilder: RequestBuilder?
    static var processBuilder: RequestBuilder?
    static var envBuilder: RequestBuilder?
    static var flagBuilder: RequestBuilder?
    static var extraHandlers: [String: ItemHandler] = [:]

    private static func gitRequest(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? { gitBuilder?(parsed, cwd) }
    private static func taskRequest(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? { taskBuilder?(parsed, cwd) }
    private static func sshRequest(for parsed: PromptLine) -> SuggestionRequest? { sshBuilder?(parsed, nil) }
    private static func processRequest(for parsed: PromptLine) -> SuggestionRequest? { processBuilder?(parsed, nil) }
    private static func envRequest(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? { envBuilder?(parsed, cwd) }
    private static func flagRequest(for parsed: PromptLine) -> SuggestionRequest? { flagBuilder?(parsed, nil) }

    /// The bytes to send to the shell so the typed text becomes `item`.
    static func keystrokes(for item: SuggestionItem, request: SuggestionRequest) -> String {
        var text = item.escapeForShell ? PathCompletion.escape(item.insert, quote: request.quote) : item.insert
        if item.appendSlash { text += "/" }
        else if item.appendSpace && request.quote == nil { text += " " }
        if text.hasPrefix(request.typed) { return String(text.dropFirst(request.typed.count)) }
        return String(repeating: "\u{7f}", count: request.typed.count) + text
    }

    /// Prefix + fuzzy match helper shared across all providers.
    /// Returns `(rank, matchIndices)` where higher `rank` sorts earlier, or nil if no match.
    static func match(query: String, candidate: String) -> (rank: Int, indices: [Int])? {
        if query.isEmpty { return (0, []) }
        if candidate.hasPrefix(query) {
            return (100_000 - candidate.count, Array(0..<query.count))
        }
        if candidate.range(of: query, options: [.caseInsensitive, .anchored]) != nil {
            return (50_000 - candidate.count, Array(0..<query.count))
        }
        if let m = fuzzyMatch(query, candidate) {
            return (m.score, m.indices)
        }
        return nil
    }
}

extension SuggestionRequest {
    var kindTag: String {
        switch kind {
        case .path: return "path"
        case .gitBranch: return "gitBranch"
        case .gitFiles: return "gitFiles"
        case .task: return "task"
        case .sshHost: return "sshHost"
        case .process: return "process"
        case .envVar: return "envVar"
        case .flag: return "flag"
        }
    }
}

/// A file or folder offered while a path is typed at the prompt.
struct PathEntry: Equatable {
    let name: String
    let isDirectory: Bool
    let size: Int64?
    let symlinkTarget: String?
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
        /// True when the user typed `cd <bare>` without a slash (eligible for frecency directory jumps).
        let allowFrecency: Bool
    }

    private static let folderCommands: Set<String> = ["cd", "pushd", "rmdir"]
    private static let fileCommands: Set<String> = [
        "cat", "open", "vim", "nvim", "vi", "nano", "code", "cursor", "zed", "subl", "hx", "emacs",
        "rm", "cp", "mv", "less", "more", "head", "tail", "bat", "grep", "rg", "wc", "chmod", "chown",
        "stat", "file", "tar", "unzip", "zip", "gzip", "gunzip", "python", "python3", "node", "bun",
        "deno", "ruby", "swift", "sh", "bash", "zsh", "source", "diff", "jq", "yq", "sqlite3",
        "pbcopy", "qlmanage", "ln", "touch", "du"
    ]

    /// Optional hook filled by `DirectoryFrecency` to merge frequent folders into bare `cd` queries.
    static var frecencyProvider: ((_ partial: String, _ cwd: String, _ existing: Set<String>) -> [SuggestionItem])?

    /// The path at the end of `parsed`, if there is one worth completing: anything with a slash,
    /// `cd` (including right after a space), or a bare filename after a common file command.
    static func request(for parsed: PromptLine, cwd: String?) -> Request? {
        let word = parsed.current
        var path = word.value
        // `--out=~/Do`, `PATH=/usr/lo`: the path starts after the `=`.
        if let eq = path.firstIndex(of: "="), !path[..<eq].contains("/") {
            path = String(path[path.index(after: eq)...])
        }
        let prev = parsed.previous
        let cmd = parsed.command
        let foldersOnly = prev.map { folderCommands.contains($0) } ?? false
        let isFileCmd = (prev.map { fileCommands.contains($0) } ?? false)
            || (cmd.map { fileCommands.contains($0) } ?? false)
        guard !path.contains("://"), !path.hasPrefix("-") else { return nil }

        let hasSlash = path.contains("/")
        let triggerFolder = foldersOnly && (!path.isEmpty || parsed.trailingSpace)
        let triggerFile = isFileCmd && !path.isEmpty
        guard hasSlash || triggerFolder || triggerFile else { return nil }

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
        let allowFrecency = foldersOnly && !hasSlash && !partial.isEmpty && word.quote == nil
        return Request(directory: (dir as NSString).standardizingPath, partial: partial,
                       typed: word.typedComponent, quote: word.quote,
                       foldersOnly: foldersOnly, allowFrecency: allowFrecency)
    }

    // MARK: listing

    private static let queue = DispatchQueue(label: "bterm.path-suggestions", qos: .userInitiated)
    /// Recent listings, so each keystroke in the same folder doesn't read it again.
    private static var cache: [String: (at: Date, entries: [PathEntry])] = [:]

    /// Matching items, read off the main thread; `done` runs on the main thread.
    static func items(for request: Request, limit: Int = 120, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let all = listing(of: request.directory)
            let partial = request.partial
            let showHidden = partial.hasPrefix(".")

            var scored: [(entry: PathEntry, rank: Int, indices: [Int])] = []
            for e in all {
                if request.foldersOnly && !e.isDirectory { continue }
                if !showHidden && e.name.hasPrefix(".") { continue }
                guard let m = SuggestionEngine.match(query: partial, candidate: e.name) else { continue }
                scored.append((e, m.rank, m.indices))
            }
            scored.sort { a, b in
                if a.rank != b.rank { return a.rank > b.rank }
                return a.entry.name.localizedStandardCompare(b.entry.name) == .orderedAscending
            }
            if scored.count > limit { scored.removeLast(scored.count - limit) }

            var items = scored.map { row -> SuggestionItem in
                let e = row.entry
                let detail: String?
                if let target = e.symlinkTarget {
                    detail = "→ \(ProcInfo.abbreviate(target))"
                } else if !e.isDirectory, let bytes = e.size {
                    detail = formatSize(bytes)
                } else {
                    detail = nil
                }
                return SuggestionItem(
                    title: e.name,
                    detail: detail,
                    insert: e.name,
                    icon: .file(name: e.name, isDirectory: e.isDirectory),
                    matchIndices: row.indices,
                    appendSlash: e.isDirectory,
                    appendSpace: !e.isDirectory,
                    escapeForShell: true,
                    keepOpenAfterAccept: e.isDirectory
                )
            }

            if request.allowFrecency, let provider = frecencyProvider {
                let existing = Set(items.map { (request.directory as NSString).appendingPathComponent($0.title) })
                items.append(contentsOf: provider(partial, request.directory, existing))
            }

            // Nothing to add once the only match is a non-directory already typed in full.
            if items.count == 1, !items[0].appendSlash, items[0].title == partial {
                items = []
            }
            DispatchQueue.main.async { done(items) }
        }
    }

    private static func formatSize(_ bytes: Int64) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kb = Double(bytes) / 1024
        if kb < 1024 { return kb < 10 ? String(format: "%.1f KB", kb) : "\(Int(kb.rounded())) KB" }
        let mb = kb / 1024
        if mb < 1024 { return mb < 10 ? String(format: "%.1f MB", mb) : "\(Int(mb.rounded())) MB" }
        return String(format: "%.1f GB", mb / 1024)
    }

    private static func listing(of dir: String) -> [PathEntry] {
        if let hit = cache[dir], Date().timeIntervalSince(hit.at) < 3 { return hit.entries }
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: dir, isDirectory: true),
                                                includingPropertiesForKeys: keys)) ?? []
        let entries: [PathEntry] = urls.compactMap { url in
            let name = url.lastPathComponent
            // Names a line editor can't take as typed (newlines, control characters).
            guard !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return nil }
            let values = try? url.resourceValues(forKeys: Set(keys))
            var isDir = values?.isDirectory ?? false
            var linkTarget: String?
            if values?.isSymbolicLink == true {
                var target: ObjCBool = false
                isDir = fm.fileExists(atPath: url.path, isDirectory: &target) && target.boolValue
                linkTarget = try? fm.destinationOfSymbolicLink(atPath: url.path)
            }
            let size = isDir ? nil : values?.fileSize.map(Int64.init)
            return PathEntry(name: name, isDirectory: isDir, size: size, symlinkTarget: linkTarget)
        }
        if cache.count > 32 { cache.removeAll() }
        cache[dir] = (Date(), entries)
        return entries
    }

    static func escape(_ name: String, quote: Character?) -> String {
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

/// The cursor-anchored suggestion popover. Titles are drawn in the terminal's font so
/// they line up with what's typed; optional details sit right-aligned and dimmed.
final class SuggestionView: NSView {
    static let maxRows = 8
    private static let pad: CGFloat = 4
    /// Space left of each title for its icon; the view is offset by this so titles sit under the text.
    static let nameInset: CGFloat = 30

    var onPick: ((Int) -> Void)?
    private(set) var items: [SuggestionItem] = []
    private(set) var selected = 0
    private var top = 0
    private var scopeKey = ""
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

    func show(_ items: [SuggestionItem], scopeKey: String) {
        let keep = self.items.indices.contains(selected) && scopeKey == self.scopeKey ? self.items[selected].title : nil
        self.scopeKey = scopeKey
        self.items = items
        top = 0
        select(keep.flatMap { title in items.firstIndex { $0.title == title } } ?? 0)
        needsDisplay = true
    }

    func move(_ d: Int) {
        guard !items.isEmpty else { return }
        select(selected + d)
    }

    private func select(_ i: Int) {
        selected = max(0, min(i, items.count - 1))
        let visible = min(items.count, SuggestionView.maxRows)
        if selected < top { top = selected }
        if selected >= top + visible { top = selected - visible + 1 }
        needsDisplay = true
    }

    private var nameAttrs: [NSAttributedString.Key: Any] { [.font: font] }
    private var detailFont: NSFont { NSFont.systemFont(ofSize: max(10.5, font.pointSize - 1.5)) }

    var preferredSize: NSSize {
        var widest: CGFloat = 0
        for item in items.prefix(60) {
            let tw = (item.title as NSString).size(withAttributes: nameAttrs).width + (item.appendSlash ? 10 : 0)
            let dw = item.detail.map { min(200, ($0 as NSString).size(withAttributes: [.font: detailFont]).width + 18) } ?? 0
            widest = max(widest, tw + dw)
        }
        let w = SuggestionView.nameInset + ceil(widest) + 46
        let rows = CGFloat(min(items.count, SuggestionView.maxRows))
        return NSSize(width: min(max(w, 200), 520), height: rows * rowHeight + SuggestionView.pad * 2)
    }

    private func rowRect(_ i: Int) -> NSRect {
        let p = SuggestionView.pad
        return NSRect(x: p, y: p + CGFloat(i - top) * rowHeight, width: bounds.width - p * 2, height: rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let end = min(items.count, top + SuggestionView.maxRows)
        guard top < end else { return }
        let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        for i in top..<end {
            let r = rowRect(i)
            let item = items[i]
            if i == selected {
                theme.hoverColor.setFill()
                NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
            }
            drawIcon(item.icon, in: r)

            var right = r.maxX - 6
            if i == selected { right -= drawKbd("⇥", rightEdge: right, theme: theme, in: r) + 8 }

            // Measure title first so detail only claims leftover space cleanly.
            let title = NSMutableAttributedString(string: item.title, attributes: [
                .font: font, .foregroundColor: theme.fgColor.withAlphaComponent(0.72)])
            let ns = item.title as NSString
            for idx in item.matchIndices where idx >= 0 && idx < ns.length {
                title.addAttributes([.foregroundColor: theme.fgColor, .font: boldFont],
                                    range: NSRange(location: idx, length: 1))
            }
            if item.appendSlash {
                title.append(NSAttributedString(string: "/", attributes: [.font: font, .foregroundColor: theme.mutedColor]))
            }
            let x = bounds.minX + SuggestionView.nameInset
            let titleW = ceil(title.size().width)

            if let detailStr = item.detail, !detailStr.isEmpty {
                let maxDetailW = min(210, max(0, right - x - min(titleW, 180) - 14))
                if maxDetailW > 36 {
                    let detail = NSAttributedString(string: detailStr, attributes: [
                        .font: detailFont, .foregroundColor: theme.mutedColor.withAlphaComponent(0.85)])
                    let ds = detail.size()
                    let dw = min(ceil(ds.width), maxDetailW)
                    detail.draw(with: NSRect(x: right - dw, y: r.midY - ds.height / 2, width: dw, height: ds.height),
                                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                    right -= dw + 12
                }
            }

            let h = title.size().height
            title.draw(with: NSRect(x: x, y: r.midY - h / 2, width: max(0, right - x), height: h),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawIcon(_ icon: SuggestionItem.Icon, in row: NSRect) {
        let iconRect = NSRect(x: row.minX + 5, y: (row.midY - 8).rounded(), width: 16, height: 16)
        switch icon {
        case .file(let name, let isDir):
            FileIcons.image(for: FileIcons.token(for: name, isDirectory: isDir), theme: theme)
                .draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        case .symbol(let sym, let ansiIndex):
            let color = ansiIndex.flatMap { theme.ansi.indices.contains($0) ? NSColor(hex: theme.ansi[$0]) : nil } ?? theme.mutedColor
            let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
                .applying(.init(paletteColors: [color]))
            if let img = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                let s = img.size
                img.draw(in: NSRect(x: iconRect.midX - s.width / 2, y: iconRect.midY - s.height / 2,
                                    width: s.width, height: s.height),
                         from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        case .badge(let text, let ansiIndex):
            let color = theme.ansi.indices.contains(ansiIndex) ? NSColor(hex: theme.ansi[ansiIndex]) : theme.accentColor
            let pill = NSRect(x: row.minX + 4, y: (row.midY - 7).rounded(), width: 18, height: 14)
            color.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 3.5, yRadius: 3.5).fill()
            let s = NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
                .foregroundColor: color])
            let sz = s.size()
            s.draw(at: NSPoint(x: pill.midX - sz.width / 2, y: pill.midY - sz.height / 2))
        }
    }

    private func index(at p: NSPoint) -> Int? {
        let i = Int((p.y - SuggestionView.pad) / rowHeight) + top
        return items.indices.contains(i) && p.y >= SuggestionView.pad ? i : nil
    }

    override func mouseDown(with event: NSEvent) {
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onPick?(i) }
    }

    override func scrollWheel(with event: NSEvent) {
        let visible = min(items.count, SuggestionView.maxRows)
        let maxTop = max(0, items.count - visible)
        let step = event.scrollingDeltaY > 0 ? -1 : (event.scrollingDeltaY < 0 ? 1 : 0)
        let nt = max(0, min(maxTop, top + step))
        guard nt != top else { return }
        top = nt
        selected = max(top, min(selected, top + visible - 1))
        needsDisplay = true
    }
}
