import Foundation

/// Inline git suggestions: local branches/tags after `git checkout`/`switch`/`merge`/`rebase`/etc.,
/// and modified/untracked files with status badges after `git add`/`diff`/`restore`.
enum GitSuggestions {
    struct Branch {
        let name: String
        let isCurrent: Bool
        let isTag: Bool
        let age: String
    }

    struct DirtyFile {
        let path: String
        let badge: String
        let ansiIndex: Int
        let statusLabel: String
    }

    private static let branchSubcommands: Set<String> = [
        "checkout", "switch", "merge", "rebase", "cherry-pick", "branch", "reset", "log", "show"
    ]
    private static let fileSubcommands: Set<String> = [
        "add", "restore", "diff", "stage", "rm"
    ]

    private static let queue = DispatchQueue(label: "bterm.git-suggestions", qos: .userInitiated)
    private static var branchCache: [String: (at: Date, items: [Branch])] = [:]
    private static var fileCache: [String: (at: Date, items: [DirtyFile])] = [:]

    static func register() {
        SuggestionEngine.gitBuilder = { parsed, cwd in request(for: parsed, cwd: cwd) }
        SuggestionEngine.extraHandlers["gitBranch"] = { req, done in
            guard case .gitBranch(let repo, let partial) = req.kind else { return DispatchQueue.main.async { done([]) } }
            branchItems(in: repo, partial: partial, done: done)
        }
        SuggestionEngine.extraHandlers["gitFiles"] = { req, done in
            guard case .gitFiles(let repo, let partial) = req.kind else { return DispatchQueue.main.async { done([]) } }
            fileItems(in: repo, partial: partial, done: done)
        }
    }

    private static func request(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? {
        guard let cwd, parsed.command == "git", parsed.commandWords.count >= 2 else { return nil }
        let word = parsed.current
        guard !word.value.hasPrefix("-") else { return nil }

        // Find the git subcommand (skip global flags like `-C dir`).
        let sub = parsed.commandWords.dropFirst().first { !$0.hasPrefix("-") }
        guard let sub else { return nil }

        let afterDoubleDash = parsed.commandWords.contains("--")
        if fileSubcommands.contains(sub) || (sub == "checkout" && afterDoubleDash) {
            guard ProcInfo.gitBranch(in: cwd) != nil else { return nil }
            return SuggestionRequest(kind: .gitFiles(repoDir: cwd, partial: word.value),
                                     typed: word.typed, quote: word.wordQuote,
                                     scopeKey: "git-files:\(cwd)")
        }

        if branchSubcommands.contains(sub) {
            // For `git branch`, only suggest branches when deleting/renaming (`-d`/`-D`/`-m`/`-M`).
            if sub == "branch" {
                let flags = Set(parsed.commandWords.dropFirst(2))
                guard !flags.isDisjoint(with: ["-d", "-D", "-m", "-M", "--delete", "--move"]) else { return nil }
            }
            guard !word.value.contains("/"), ProcInfo.gitBranch(in: cwd) != nil else { return nil }
            return SuggestionRequest(kind: .gitBranch(repoDir: cwd, partial: word.value),
                                     typed: word.typed, quote: word.wordQuote,
                                     scopeKey: "git-branch:\(cwd)")
        }

        // `git push origin <branch>` / `git pull origin <branch>`
        if (sub == "push" || sub == "pull") && parsed.commandWords.count >= 3,
           !word.value.contains("/"), ProcInfo.gitBranch(in: cwd) != nil {
            return SuggestionRequest(kind: .gitBranch(repoDir: cwd, partial: word.value),
                                     typed: word.typed, quote: word.wordQuote,
                                     scopeKey: "git-branch:\(cwd)")
        }
        return nil
    }

    // MARK: branches

    /// Lists local branches (and recent tags) sorted by most recent commit date.
    static func branches(in dir: String, includeTags: Bool = true, done: @escaping ([Branch]) -> Void) {
        queue.async {
            let list = loadBranches(in: dir)
            let filtered = includeTags ? list : list.filter { !$0.isTag }
            DispatchQueue.main.async { done(filtered) }
        }
    }

    private static func branchItems(in dir: String, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let all = loadBranches(in: dir)
            var scored: [(Branch, Int, [Int])] = []
            for b in all {
                guard let m = SuggestionEngine.match(query: partial, candidate: b.name) else { continue }
                // Local branches rank ahead of tags; most recently touched preserved within same match tier.
                let bonus = b.isTag ? -200 : 0
                scored.append((b, m.rank + bonus, m.indices))
            }
            if !partial.isEmpty {
                scored.sort { $0.1 > $1.1 }
            }
            var items = scored.prefix(40).map { b, _, indices in
                let detail = b.isCurrent ? "current · \(b.age)" : (b.isTag ? "tag · \(b.age)" : b.age)
                let sym = b.isTag ? "tag" : "arrow.triangle.branch"
                let ansi = b.isCurrent ? 2 : (b.isTag ? 3 : 5)
                return SuggestionItem(
                    title: b.name,
                    detail: detail,
                    insert: b.name,
                    icon: .symbol(sym, ansiIndex: ansi),
                    matchIndices: indices,
                    appendSlash: false,
                    appendSpace: true,
                    escapeForShell: true,
                    keepOpenAfterAccept: false
                )
            }
            if items.count == 1 && items[0].title == partial { items = [] }
            DispatchQueue.main.async { done(items) }
        }
    }

    private static func loadBranches(in dir: String) -> [Branch] {
        if let hit = branchCache[dir], Date().timeIntervalSince(hit.at) < 4 { return hit.items }
        let out = runGit(["for-each-ref", "--sort=-committerdate",
                          "--format=%(HEAD)\t%(refname)\t%(refname:short)\t%(committerdate:relative)",
                          "refs/heads", "refs/tags"], in: dir)
        var list: [Branch] = []
        for line in out.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 4 else { continue }
            let isHead = cols[0] == "*"
            let full = String(cols[1])
            let short = String(cols[2])
            let age = String(cols[3])
            list.append(Branch(name: short, isCurrent: isHead, isTag: full.hasPrefix("refs/tags/"), age: age))
        }
        if branchCache.count > 24 { branchCache.removeAll() }
        branchCache[dir] = (Date(), list)
        return list
    }

    // MARK: dirty files

    private static func fileItems(in dir: String, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let all = loadDirtyFiles(in: dir)
            var scored: [(DirtyFile, Int, [Int])] = []
            for f in all {
                guard let m = SuggestionEngine.match(query: partial, candidate: f.path) else { continue }
                scored.append((f, m.rank, m.indices))
            }
            if !partial.isEmpty { scored.sort { $0.1 > $1.1 } }
            var items = scored.prefix(60).map { f, _, indices in
                SuggestionItem(
                    title: f.path,
                    detail: f.statusLabel,
                    insert: f.path,
                    icon: .badge(f.badge, ansiIndex: f.ansiIndex),
                    matchIndices: indices,
                    appendSlash: false,
                    appendSpace: true,
                    escapeForShell: true,
                    keepOpenAfterAccept: false
                )
            }
            if items.count == 1 && items[0].title == partial { items = [] }
            DispatchQueue.main.async { done(items) }
        }
    }

    private static func loadDirtyFiles(in dir: String) -> [DirtyFile] {
        if let hit = fileCache[dir], Date().timeIntervalSince(hit.at) < 2 { return hit.items }
        // `--relative` isn't supported by `git status`, so ask for `-uall` and resolve relative to `dir` when needed.
        let out = runGit(["status", "--porcelain", "-uall"], in: dir)
        let prefix = runGit(["rev-parse", "--show-prefix"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        var list: [DirtyFile] = []
        for line in out.split(separator: "\n") where line.count >= 4 {
            let xy = String(line.prefix(2))
            var rawPath = String(line.dropFirst(3))
            // Handle renames (`old -> new`).
            if let arrow = rawPath.range(of: " -> ") { rawPath = String(rawPath[arrow.upperBound...]) }
            // Strip git's surrounding quotes if present.
            if rawPath.hasPrefix("\"") && rawPath.hasSuffix("\"") && rawPath.count >= 2 {
                rawPath = String(rawPath.dropFirst().dropLast())
            }
            let relPath = !prefix.isEmpty && rawPath.hasPrefix(prefix) ? String(rawPath.dropFirst(prefix.count)) : rawPath
            let (badge, ansi, label) = parseStatus(xy)
            list.append(DirtyFile(path: relPath, badge: badge, ansiIndex: ansi, statusLabel: label))
        }
        if fileCache.count > 24 { fileCache.removeAll() }
        fileCache[dir] = (Date(), list)
        return list
    }

    private static func parseStatus(_ xy: String) -> (String, Int, String) {
        if xy == "??" { return ("?", 4, "untracked") }
        let idx = xy.first ?? " "
        let wt = xy.last ?? " "
        if idx == "U" || wt == "U" { return ("U", 1, "conflict") }
        if wt == "D" || idx == "D" { return ("D", 1, idx == "D" ? "staged delete" : "deleted") }
        if idx == "R" { return ("R", 6, "renamed") }
        if idx == "A" { return ("A", 2, wt == "M" ? "added · modified" : "staged") }
        if idx == "M" && wt == "M" { return ("M", 3, "staged · modified") }
        if idx == "M" { return ("M", 2, "staged") }
        return ("M", 3, "modified")
    }

    /// Reads the `origin` remote URL of the repo in `dir` and converts SSH remotes to HTTPS for opening in a browser.
    static func remoteWebURL(in dir: String) -> URL? {
        let raw = runGit(["remote", "get-url", "origin"], in: dir).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        var s = raw
        if s.hasPrefix("git@"), let colon = s.firstIndex(of: ":") {
            let host = s[s.index(s.startIndex, offsetBy: 4)..<colon]
            let path = s[s.index(after: colon)...]
            s = "https://\(host)/\(path)"
        } else if s.hasPrefix("ssh://git@") {
            s = "https://" + s.dropFirst("ssh://git@".count)
        }
        if s.hasSuffix(".git") { s = String(s.dropLast(4)) }
        return URL(string: s)
    }

    private static func runGit(_ args: [String], in dir: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
