import Foundation

/// Inline CLI flag and option suggestions when typing `-` or `--` after a command.
/// Uses a fast curated table for everyday tools and falls back to cached `--help` parsing for others.
enum FlagSuggestions {
    struct Flag {
        let name: String
        let detail: String
    }

    private static let queue = DispatchQueue(label: "bterm.flag-suggestions", qos: .userInitiated)
    private static var helpCache: [String: [Flag]] = [:]

    static func register() {
        SuggestionEngine.flagBuilder = { parsed, _ in request(for: parsed) }
        SuggestionEngine.extraHandlers["flag"] = { req, done in
            guard case .flag(let cmd, let sub, let partial) = req.kind else {
                return DispatchQueue.main.async { done([]) }
            }
            items(command: cmd, subcommand: sub, partial: partial, done: done)
        }
    }

    private static let subcommandTools: Set<String> = [
        "git", "docker", "gh", "cargo", "swift", "npm", "pnpm", "bun", "brew", "kubectl"
    ]

    private static func request(for parsed: PromptLine) -> SuggestionRequest? {
        guard let cmd = parsed.command else { return nil }
        let word = parsed.current
        guard word.value.hasPrefix("-"), !word.value.contains("="), word.wordQuote == nil else { return nil }
        // Ignore bare `--` followed by space (end-of-options marker).
        guard word.value != "--" || !parsed.trailingSpace else { return nil }
        let sub: String? = subcommandTools.contains(cmd)
            ? parsed.commandWords.dropFirst().first { !$0.hasPrefix("-") }
            : nil
        return SuggestionRequest(kind: .flag(command: cmd, subcommand: sub, partial: word.value),
                                 typed: word.typed, quote: nil,
                                 scopeKey: "flag:\(cmd):\(sub ?? "")")
    }

    private static func items(command: String, subcommand: String?, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let flags = flagsFor(command: command, subcommand: subcommand)
            var scored: [(Flag, Int, [Int])] = []
            for f in flags {
                guard let m = SuggestionEngine.match(query: partial, candidate: f.name) else { continue }
                scored.append((f, m.rank, m.indices))
            }
            if partial.count > 1 {
                scored.sort { a, b in
                    if a.1 != b.1 { return a.1 > b.1 }
                    return a.0.name < b.0.name
                }
            }
            var items = scored.prefix(40).map { f, _, indices in
                SuggestionItem(
                    title: f.name,
                    detail: f.detail,
                    insert: f.name,
                    icon: .symbol("switch.2", ansiIndex: 6),
                    matchIndices: indices,
                    appendSlash: false,
                    appendSpace: true,
                    escapeForShell: false,
                    keepOpenAfterAccept: false
                )
            }
            if items.count == 1 && items[0].title == partial { items = [] }
            DispatchQueue.main.async { done(items) }
        }
    }

    private static func flagsFor(command: String, subcommand: String?) -> [Flag] {
        let key = subcommand.map { "\(command) \($0)" } ?? command
        if let builtIn = curated[key] { return builtIn }
        if subcommand != nil, let base = curated[command] { return base }
        if let cached = helpCache[key] { return cached }
        let parsed = parseHelp(command: command, subcommand: subcommand)
        if helpCache.count > 64 { helpCache.removeAll() }
        helpCache[key] = parsed
        return parsed
    }

    /// Opportunistically parses `<command> [subcommand] --help` with a short timeout and caches it.
    private static func parseHelp(command: String, subcommand: String?) -> [Flag] {
        // Only run simple alphanumeric command names (no paths or shell builtins).
        guard command.unicodeScalars.allSatisfy({
            ($0.value >= 97 && $0.value <= 122) || ($0.value >= 65 && $0.value <= 90)
                || ($0.value >= 48 && $0.value <= 57) || $0.value == 45 || $0.value == 95
        }) else { return [] }
        let skip: Set<String> = ["cd", "echo", "exit", "export", "alias", "source", "fg", "bg", "jobs", "history", "clear", "open"]
        guard !skip.contains(command) else { return [] }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        var args = [command]
        if let subcommand { args.append(subcommand) }
        args.append("--help")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }

        let sem = DispatchSemaphore(value: 0)
        var data = Data()
        DispatchQueue.global(qos: .utility).async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            sem.signal()
        }
        if sem.wait(timeout: .now() + 0.35) == .timedOut {
            p.terminate()
            return []
        }
        p.waitUntilExit()
        let text = String(decoding: data.prefix(64_000), as: UTF8.self)
        return extractFlags(from: text)
    }

    /// Extracts `-s, --long  Description` style lines from `--help` output.
    private static func extractFlags(from text: String) -> [Flag] {
        // Matches leading indent + short/long flag(s) + 2+ spaces + description.
        let pattern = #"^\s+((?:-[A-Za-z0-9](?:,\s*)?)?--[A-Za-z0-9][A-Za-z0-9-]*|-[A-Za-z0-9])(?:[ =]<[^>]+>|[ =][A-Z_]+)?(?:\s{2,}|\t+)(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return [] }
        let ns = text as NSString
        var out: [Flag] = []
        var seen: Set<String> = []
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let rawFlag = ns.substring(with: m.range(at: 1))
            let desc = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            // If both `-f, --force` appear, prefer adding both `--force` and `-f`.
            let parts = rawFlag.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            for flag in parts.reversed() where seen.insert(flag).inserted {
                let shortDesc = desc.count > 56 ? String(desc.prefix(56)) + "…" : desc
                out.append(Flag(name: flag, detail: shortDesc))
            }
            if out.count >= 60 { break }
        }
        return out
    }

    // MARK: curated table

    private static let curated: [String: [Flag]] = [
        "git commit": [
            Flag(name: "-m", detail: "Commit message"),
            Flag(name: "--amend", detail: "Amend the previous commit"),
            Flag(name: "--no-edit", detail: "Keep the previous commit message"),
            Flag(name: "-a", detail: "Stage all modified tracked files"),
            Flag(name: "--no-verify", detail: "Skip pre-commit and commit-msg hooks"),
            Flag(name: "-p", detail: "Interactively choose hunks to commit"),
            Flag(name: "--fixup", detail: "Construct a fixup commit for autosquash"),
            Flag(name: "--allow-empty", detail: "Create a commit with no changes"),
            Flag(name: "-S", detail: "GPG-sign the commit"),
        ],
        "git log": [
            Flag(name: "--oneline", detail: "One line per commit"),
            Flag(name: "--graph", detail: "Draw ASCII commit graph"),
            Flag(name: "--stat", detail: "Show diffstat for each commit"),
            Flag(name: "-p", detail: "Show patch for each commit"),
            Flag(name: "-n", detail: "Limit number of commits"),
            Flag(name: "--all", detail: "Show all branches and tags"),
            Flag(name: "--grep", detail: "Filter commits by message pattern"),
            Flag(name: "--author", detail: "Filter commits by author"),
            Flag(name: "--since", detail: "Show commits more recent than date"),
        ],
        "git diff": [
            Flag(name: "--staged", detail: "Diff staged changes against HEAD"),
            Flag(name: "--stat", detail: "Show summary of changed files"),
            Flag(name: "--name-only", detail: "Show only names of changed files"),
            Flag(name: "--name-status", detail: "Show names and status of changed files"),
            Flag(name: "-w", detail: "Ignore whitespace changes"),
            Flag(name: "--word-diff", detail: "Highlight changed words inline"),
        ],
        "git push": [
            Flag(name: "-u", detail: "Set upstream tracking branch"),
            Flag(name: "--force-with-lease", detail: "Safe force push"),
            Flag(name: "--tags", detail: "Push all tags"),
            Flag(name: "--delete", detail: "Delete remote branch"),
            Flag(name: "--dry-run", detail: "Simulate push without sending"),
            Flag(name: "--no-verify", detail: "Bypass pre-push hook"),
        ],
        "git pull": [
            Flag(name: "--rebase", detail: "Rebase local commits on top of upstream"),
            Flag(name: "--ff-only", detail: "Refuse to merge unless fast-forward"),
            Flag(name: "--autostash", detail: "Stash and reapply dirty changes"),
            Flag(name: "--prune", detail: "Remove deleted remote-tracking branches"),
        ],
        "git branch": [
            Flag(name: "-a", detail: "List local and remote branches"),
            Flag(name: "-r", detail: "List remote-tracking branches"),
            Flag(name: "-d", detail: "Delete a merged branch"),
            Flag(name: "-D", detail: "Force delete a branch"),
            Flag(name: "-m", detail: "Rename a branch"),
            Flag(name: "-vv", detail: "Show upstream and latest commit"),
        ],
        "git checkout": [
            Flag(name: "-b", detail: "Create and switch to a new branch"),
            Flag(name: "-B", detail: "Create or reset a branch"),
            Flag(name: "-p", detail: "Interactively restore hunks"),
            Flag(name: "--track", detail: "Set up upstream tracking"),
        ],
        "git switch": [
            Flag(name: "-c", detail: "Create and switch to a new branch"),
            Flag(name: "-C", detail: "Create or reset a branch"),
            Flag(name: "--detach", detail: "Switch to a commit in detached HEAD"),
        ],
        "git add": [
            Flag(name: "-p", detail: "Interactively stage hunks"),
            Flag(name: "-A", detail: "Stage all changes across the repo"),
            Flag(name: "-u", detail: "Stage modified and deleted tracked files"),
            Flag(name: "-N", detail: "Record intent to add untracked files"),
            Flag(name: "--dry-run", detail: "Show what would be staged"),
        ],
        "git status": [
            Flag(name: "-s", detail: "Short format output"),
            Flag(name: "-b", detail: "Include branch info in short format"),
            Flag(name: "--ignored", detail: "Also show ignored files"),
            Flag(name: "-uall", detail: "Show individual untracked files"),
        ],
        "git stash": [
            Flag(name: "-u", detail: "Include untracked files"),
            Flag(name: "-p", detail: "Interactively select hunks to stash"),
            Flag(name: "-m", detail: "Attach a description to the stash"),
            Flag(name: "--staged", detail: "Stash only staged changes"),
        ],
        "git rebase": [
            Flag(name: "-i", detail: "Interactive rebase"),
            Flag(name: "--continue", detail: "Continue after resolving conflicts"),
            Flag(name: "--abort", detail: "Abort rebase and restore original branch"),
            Flag(name: "--autosquash", detail: "Automatically reorder fixup/squash commits"),
            Flag(name: "--autostash", detail: "Stash dirty changes before rebasing"),
        ],
        "git reset": [
            Flag(name: "--soft", detail: "Move HEAD, keep staged changes"),
            Flag(name: "--mixed", detail: "Move HEAD, unstage changes (default)"),
            Flag(name: "--hard", detail: "Discard all working tree changes"),
        ],
        "curl": [
            Flag(name: "-s", detail: "Silent mode (no progress meter)"),
            Flag(name: "-S", detail: "Show error even in silent mode"),
            Flag(name: "-L", detail: "Follow HTTP redirects"),
            Flag(name: "-i", detail: "Include response headers in output"),
            Flag(name: "-I", detail: "Fetch headers only (HEAD)"),
            Flag(name: "-X", detail: "HTTP request method (GET, POST, …)"),
            Flag(name: "-H", detail: "Add custom request header"),
            Flag(name: "-d", detail: "HTTP POST request body"),
            Flag(name: "--json", detail: "Send JSON body with Content-Type/Accept"),
            Flag(name: "-o", detail: "Write output to file"),
            Flag(name: "-O", detail: "Save using remote filename"),
            Flag(name: "-f", detail: "Fail silently on HTTP errors"),
            Flag(name: "-v", detail: "Verbose request/response trace"),
            Flag(name: "-k", detail: "Allow insecure TLS certificates"),
        ],
        "rg": [
            Flag(name: "-i", detail: "Case-insensitive search"),
            Flag(name: "-S", detail: "Smart-case search"),
            Flag(name: "-l", detail: "Only print matching filenames"),
            Flag(name: "-n", detail: "Show line numbers"),
            Flag(name: "-F", detail: "Treat pattern as literal string"),
            Flag(name: "-w", detail: "Match whole words only"),
            Flag(name: "-g", detail: "Include or exclude files by glob"),
            Flag(name: "-t", detail: "Filter by file type (swift, ts, rust…)"),
            Flag(name: "--hidden", detail: "Search hidden files and directories"),
            Flag(name: "--no-ignore", detail: "Do not respect .gitignore"),
            Flag(name: "-C", detail: "Lines of context before and after"),
            Flag(name: "-A", detail: "Lines of context after match"),
            Flag(name: "-B", detail: "Lines of context before match"),
            Flag(name: "-c", detail: "Count matching lines per file"),
        ],
        "fd": [
            Flag(name: "-H", detail: "Include hidden files and directories"),
            Flag(name: "-I", detail: "Do not respect .gitignore"),
            Flag(name: "-t", detail: "Filter by type (f=file, d=dir, l=link)"),
            Flag(name: "-e", detail: "Filter by file extension"),
            Flag(name: "-d", detail: "Maximum search depth"),
            Flag(name: "-x", detail: "Execute command for each result"),
            Flag(name: "-X", detail: "Execute command once with all results"),
        ],
        "tar": [
            Flag(name: "-xvf", detail: "Extract archive verbosely"),
            Flag(name: "-xzvf", detail: "Extract gzip archive (.tar.gz)"),
            Flag(name: "-czvf", detail: "Create gzip archive (.tar.gz)"),
            Flag(name: "-tvf", detail: "List contents of archive"),
            Flag(name: "-C", detail: "Change to directory before operating"),
            Flag(name: "--strip-components", detail: "Strip leading path components"),
        ],
        "rsync": [
            Flag(name: "-avz", detail: "Archive, verbose, compressed"),
            Flag(name: "--progress", detail: "Show transfer progress"),
            Flag(name: "--delete", detail: "Delete extraneous files from destination"),
            Flag(name: "--dry-run", detail: "Perform a trial run with no changes"),
            Flag(name: "--exclude", detail: "Exclude files matching pattern"),
            Flag(name: "-e", detail: "Specify remote shell (e.g. ssh -p 2222)"),
        ],
        "ssh": [
            Flag(name: "-i", detail: "Identity (private key) file"),
            Flag(name: "-p", detail: "Port to connect to on remote host"),
            Flag(name: "-L", detail: "Local port forwarding (local:host:port)"),
            Flag(name: "-R", detail: "Remote port forwarding"),
            Flag(name: "-D", detail: "Dynamic SOCKS proxy port"),
            Flag(name: "-N", detail: "Do not execute a remote command"),
            Flag(name: "-A", detail: "Forward SSH authentication agent"),
            Flag(name: "-J", detail: "Jump host (ProxyJump)"),
            Flag(name: "-v", detail: "Verbose debug output"),
        ],
        "docker run": [
            Flag(name: "-it", detail: "Interactive terminal"),
            Flag(name: "--rm", detail: "Remove container when it exits"),
            Flag(name: "-d", detail: "Run container in background"),
            Flag(name: "-p", detail: "Publish port (host:container)"),
            Flag(name: "-v", detail: "Bind mount a volume"),
            Flag(name: "-e", detail: "Set environment variable"),
            Flag(name: "--name", detail: "Assign a name to the container"),
            Flag(name: "--platform", detail: "Target platform (e.g. linux/amd64)"),
        ],
        "docker ps": [
            Flag(name: "-a", detail: "Show all containers (including stopped)"),
            Flag(name: "-q", detail: "Only display container IDs"),
            Flag(name: "--format", detail: "Pretty-print with Go template"),
        ],
        "docker logs": [
            Flag(name: "-f", detail: "Follow log output"),
            Flag(name: "--tail", detail: "Number of lines from end of logs"),
            Flag(name: "-t", detail: "Show timestamps"),
        ],
        "ls": [
            Flag(name: "-la", detail: "Long listing including hidden files"),
            Flag(name: "-lh", detail: "Long listing with human-readable sizes"),
            Flag(name: "-lt", detail: "Sort by modification time, newest first"),
            Flag(name: "-lS", detail: "Sort by file size, largest first"),
            Flag(name: "-R", detail: "List subdirectories recursively"),
            Flag(name: "-1", detail: "One entry per line"),
        ],
        "grep": [
            Flag(name: "-i", detail: "Case-insensitive matching"),
            Flag(name: "-r", detail: "Search directories recursively"),
            Flag(name: "-n", detail: "Print line numbers"),
            Flag(name: "-l", detail: "Print only matching filenames"),
            Flag(name: "-v", detail: "Invert match (non-matching lines)"),
            Flag(name: "-E", detail: "Extended regular expressions"),
            Flag(name: "-F", detail: "Fixed literal strings"),
        ],
        "find": [
            Flag(name: "-name", detail: "Match filename (case-sensitive glob)"),
            Flag(name: "-iname", detail: "Match filename (case-insensitive)"),
            Flag(name: "-type", detail: "File type (f=file, d=dir, l=symlink)"),
            Flag(name: "-maxdepth", detail: "Maximum directory depth"),
            Flag(name: "-mtime", detail: "Modified N days ago"),
            Flag(name: "-size", detail: "Match by file size"),
            Flag(name: "-delete", detail: "Delete matching files"),
            Flag(name: "-exec", detail: "Run command on each match"),
        ],
        "lsof": [
            Flag(name: "-i", detail: "List network files / ports (e.g. -i :3000)"),
            Flag(name: "-nP", detail: "Numeric hostnames and port numbers"),
            Flag(name: "-p", detail: "Filter by PID"),
            Flag(name: "-t", detail: "Output only PIDs (terse)"),
        ],
        "rm": [
            Flag(name: "-rf", detail: "Remove directories recursively, forced"),
            Flag(name: "-i", detail: "Prompt before every removal"),
            Flag(name: "-v", detail: "Show files as they are removed"),
        ],
        "cp": [
            Flag(name: "-r", detail: "Copy directories recursively"),
            Flag(name: "-a", detail: "Archive mode (preserve permissions/links)"),
            Flag(name: "-i", detail: "Prompt before overwrite"),
            Flag(name: "-v", detail: "Verbose output"),
        ],
        "mv": [
            Flag(name: "-i", detail: "Prompt before overwrite"),
            Flag(name: "-n", detail: "Do not overwrite existing files"),
            Flag(name: "-v", detail: "Verbose output"),
        ],
        "mkdir": [
            Flag(name: "-p", detail: "Create intermediate parent directories"),
            Flag(name: "-v", detail: "Verbose output"),
        ],
        "kill": [
            Flag(name: "-9", detail: "SIGKILL (force kill immediately)"),
            Flag(name: "-TERM", detail: "SIGTERM (graceful shutdown)"),
            Flag(name: "-INT", detail: "SIGINT (interrupt, like ⌃C)"),
            Flag(name: "-HUP", detail: "SIGHUP (hangup / reload)"),
            Flag(name: "-l", detail: "List signal names"),
        ],
        "swift": [
            Flag(name: "--version", detail: "Print Swift version"),
            Flag(name: "-c", detail: "Build configuration (debug / release)"),
        ],
        "swift build": [
            Flag(name: "-c", detail: "Configuration (debug / release)"),
            Flag(name: "--product", detail: "Build a specific product"),
            Flag(name: "--target", detail: "Build a specific target"),
            Flag(name: "--show-bin-path", detail: "Print binary output directory"),
        ],
        "cargo": [
            Flag(name: "--release", detail: "Build optimized release artifacts"),
            Flag(name: "--bin", detail: "Target a specific binary"),
            Flag(name: "--all-targets", detail: "Include tests, benches and examples"),
            Flag(name: "--watch", detail: "Watch for changes"),
        ],
        "gh pr": [
            Flag(name: "--web", detail: "Open pull request in browser"),
            Flag(name: "--draft", detail: "Mark pull request as draft"),
            Flag(name: "--fill", detail: "Use commit info for title and body"),
            Flag(name: "--base", detail: "Base branch for the pull request"),
            Flag(name: "--squash", detail: "Squash commits when merging"),
        ],
        "brew": [
            Flag(name: "--cask", detail: "Treat argument as a macOS app cask"),
            Flag(name: "--formula", detail: "Treat argument as a CLI formula"),
            Flag(name: "--greedy", detail: "Include auto-updating casks"),
        ],
    ]
}
