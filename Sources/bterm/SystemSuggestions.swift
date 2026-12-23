import Foundation
import Darwin

/// Inline suggestions powered by local system state:
/// - SSH hosts from `~/.ssh/config` and `~/.ssh/known_hosts` (`ssh`, `scp`, `rsync`, `sftp`, `mosh`)
/// - User processes via `libproc` (`kill`, `pkill`, `killall`)
/// - Environment variables and `.env` keys (`$VAR`, `${VAR`)
enum SystemSuggestions {
    private static let sshCommands: Set<String> = ["ssh", "scp", "rsync", "sftp", "mosh"]
    private static let queue = DispatchQueue(label: "bterm.system-suggestions", qos: .userInitiated)

    private struct SSHHost {
        let alias: String
        let detail: String?
        let fromConfig: Bool
    }
    private static var sshCache: (at: Date, hosts: [SSHHost])?

    static func register() {
        SuggestionEngine.sshBuilder = { parsed, _ in sshRequest(for: parsed) }
        SuggestionEngine.processBuilder = { parsed, _ in processRequest(for: parsed) }
        SuggestionEngine.envBuilder = { parsed, cwd in envRequest(for: parsed, cwd: cwd) }

        SuggestionEngine.extraHandlers["sshHost"] = { req, done in
            guard case .sshHost(let partial) = req.kind else { return DispatchQueue.main.async { done([]) } }
            sshItems(partial: partial, done: done)
        }
        SuggestionEngine.extraHandlers["process"] = { req, done in
            guard case .process(let byName, let partial) = req.kind else { return DispatchQueue.main.async { done([]) } }
            processItems(byName: byName, partial: partial, done: done)
        }
        SuggestionEngine.extraHandlers["envVar"] = { req, done in
            guard case .envVar(let cwd, let partial) = req.kind else { return DispatchQueue.main.async { done([]) } }
            envItems(cwd: cwd, partial: partial, done: done)
        }
    }

    // MARK: SSH hosts

    private static func sshRequest(for parsed: PromptLine) -> SuggestionRequest? {
        guard let cmd = parsed.command, sshCommands.contains(cmd) else { return nil }
        let word = parsed.current
        guard !word.value.hasPrefix("-"), !word.value.contains("/"), !word.value.contains(":") else { return nil }
        // Don't suggest a host when the previous flag takes a value (e.g. `ssh -i `, `ssh -p `, `ssh -L `).
        if let prev = parsed.previous, ["-i", "-p", "-l", "-F", "-L", "-R", "-D", "-o", "-J", "-W", "-e"].contains(prev) {
            return nil
        }
        // For `ssh`, once a host arg is already present, subsequent args are the remote command.
        if cmd == "ssh" {
            let nonFlagArgs = parsed.commandWords.dropFirst().filter { !$0.hasPrefix("-") }
            // Rough check: if there is already a positional arg not paired with a value-taking flag, stop.
            if nonFlagArgs.count >= 1, let prev = parsed.previous, !prev.hasPrefix("-") { return nil }
        }
        return SuggestionRequest(kind: .sshHost(partial: word.value),
                                 typed: word.typed, quote: word.wordQuote,
                                 scopeKey: "ssh-hosts")
    }

    private static func sshItems(partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let hosts = loadSSHHosts()
            var scored: [(SSHHost, Int, [Int])] = []
            for h in hosts {
                guard let m = SuggestionEngine.match(query: partial, candidate: h.alias) else { continue }
                let bonus = h.fromConfig ? 2_000 : 0
                scored.append((h, m.rank + bonus, m.indices))
            }
            scored.sort { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                return a.0.alias.localizedStandardCompare(b.0.alias) == .orderedAscending
            }
            var items = scored.prefix(40).map { h, _, indices in
                SuggestionItem(
                    title: h.alias,
                    detail: h.detail,
                    insert: h.alias,
                    icon: .symbol("network", ansiIndex: h.fromConfig ? 6 : nil),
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

    private static func loadSSHHosts() -> [SSHHost] {
        if let hit = sshCache, Date().timeIntervalSince(hit.at) < 15 { return hit.hosts }
        let sshDir = (NSHomeDirectory() as NSString).appendingPathComponent(".ssh")
        var hosts: [SSHHost] = []
        var seen: Set<String> = []

        func parseConfig(at path: String, depth: Int) {
            guard depth < 4, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return }
            var currentAliases: [String] = []
            var user: String?
            var hostName: String?
            var port: String?

            func flush() {
                for alias in currentAliases where seen.insert(alias).inserted {
                    var parts: [String] = []
                    if let hn = hostName {
                        parts.append(user.map { "\($0)@\(hn)" } ?? hn)
                    } else if let u = user {
                        parts.append(u)
                    }
                    if let p = port, p != "22" { parts.append(":\(p)") }
                    hosts.append(SSHHost(alias: alias, detail: parts.isEmpty ? nil : parts.joined(), fromConfig: true))
                }
                currentAliases = []
                user = nil; hostName = nil; port = nil
            }

            for raw in text.components(separatedBy: .newlines) {
                let line = raw.split(separator: "#", maxSplits: 1).first.map(String.init)?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                guard !line.isEmpty else { continue }
                let parts = line.split(whereSeparator: { $0.isWhitespace || $0 == "=" }).map(String.init)
                guard parts.count >= 2 else { continue }
                switch parts[0].lowercased() {
                case "host":
                    flush()
                    currentAliases = parts.dropFirst().filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                case "hostname":
                    hostName = parts[1]
                case "user":
                    user = parts[1]
                case "port":
                    port = parts[1]
                case "include":
                    for pattern in parts.dropFirst() {
                        let expanded = pattern.hasPrefix("/") ? pattern : (sshDir as NSString).appendingPathComponent(pattern)
                        if FileManager.default.fileExists(atPath: expanded) {
                            parseConfig(at: expanded, depth: depth + 1)
                        }
                    }
                default:
                    break
                }
            }
            flush()
        }

        parseConfig(at: (sshDir as NSString).appendingPathComponent("config"), depth: 0)

        let knownPath = (sshDir as NSString).appendingPathComponent("known_hosts")
        if let text = try? String(contentsOfFile: knownPath, encoding: .utf8) {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("|") else { continue }
                guard let firstField = line.split(whereSeparator: \.isWhitespace).first else { continue }
                for entry in firstField.split(separator: ",") {
                    var host = String(entry)
                    if host.hasPrefix("["), let close = host.firstIndex(of: "]") {
                        host = String(host[host.index(after: host.startIndex)..<close])
                    }
                    guard !host.isEmpty, !host.contains("*"), seen.insert(host).inserted else { continue }
                    hosts.append(SSHHost(alias: host, detail: "known_hosts", fromConfig: false))
                }
            }
        }

        sshCache = (Date(), hosts)
        return hosts
    }

    // MARK: processes (`kill`, `pkill`, `killall`)

    private static func processRequest(for parsed: PromptLine) -> SuggestionRequest? {
        guard let cmd = parsed.command, ["kill", "pkill", "killall"].contains(cmd) else { return nil }
        let word = parsed.current
        guard !word.value.hasPrefix("-") else { return nil }
        let byName = cmd != "kill"
        return SuggestionRequest(kind: .process(byName: byName, partial: word.value),
                                 typed: word.typed, quote: word.wordQuote,
                                 scopeKey: "proc:\(byName)")
    }

    private static func processItems(byName: Bool, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let myPid = getpid()
            let uid = getuid()
            let byteCount = proc_listpids(UInt32(PROC_UID_ONLY), uid, nil, 0)
            guard byteCount > 0 else { return DispatchQueue.main.async { done([]) } }
            let cap = Int(byteCount) / MemoryLayout<pid_t>.stride + 32
            var pids = [pid_t](repeating: 0, count: cap)
            let actual = proc_listpids(UInt32(PROC_UID_ONLY), uid, &pids, Int32(cap * MemoryLayout<pid_t>.stride))
            let count = max(0, Int(actual) / MemoryLayout<pid_t>.stride)

            struct ProcEntry {
                let pid: pid_t
                let name: String
                let cmdline: String?
            }
            var procs: [ProcEntry] = []
            for pid in pids.prefix(count) where pid > 1 && pid != myPid {
                guard let name = ProcInfo.name(of: pid), !name.isEmpty else { continue }
                if name == "bterm" { continue }
                let cmd = ProcInfo.commandLine(of: pid)
                procs.append(ProcEntry(pid: pid, name: name, cmdline: cmd))
            }
            // Most recently launched processes first.
            procs.sort { $0.pid > $1.pid }

            var items: [SuggestionItem] = []
            if byName {
                var seen: Set<String> = []
                var scored: [(String, Int, Int, [Int])] = []
                var counts: [String: Int] = [:]
                for p in procs { counts[p.name, default: 0] += 1 }
                for p in procs where seen.insert(p.name).inserted {
                    guard let m = SuggestionEngine.match(query: partial, candidate: p.name) else { continue }
                    scored.append((p.name, counts[p.name] ?? 1, m.rank, m.indices))
                }
                if !partial.isEmpty { scored.sort { $0.2 > $1.2 } }
                items = scored.prefix(40).map { name, n, _, indices in
                    SuggestionItem(
                        title: name,
                        detail: n > 1 ? "\(n) processes" : nil,
                        insert: name,
                        icon: .symbol("cpu", ansiIndex: 1),
                        matchIndices: indices,
                        appendSlash: false,
                        appendSpace: true,
                        escapeForShell: true,
                        keepOpenAfterAccept: false
                    )
                }
            } else {
                var scored: [(ProcEntry, Int, [Int])] = []
                for p in procs {
                    let pidStr = "\(p.pid)"
                    let mName = SuggestionEngine.match(query: partial, candidate: p.name)
                    let mPid = SuggestionEngine.match(query: partial, candidate: pidStr)
                    guard let best = mName ?? mPid else { continue }
                    let rank = max(mName?.rank ?? Int.min, mPid?.rank ?? Int.min)
                    scored.append((p, rank, mName?.indices ?? []))
                    _ = best
                }
                if !partial.isEmpty { scored.sort { $0.1 > $1.1 } }
                items = scored.prefix(40).map { p, _, indices in
                    var detail = "pid \(p.pid)"
                    if let c = p.cmdline, c != p.name {
                        let compact = c.count > 44 ? String(c.prefix(44)) + "…" : c
                        detail += " · \(compact)"
                    }
                    return SuggestionItem(
                        title: p.name,
                        detail: detail,
                        insert: "\(p.pid)",
                        icon: .symbol("cpu", ansiIndex: 1),
                        matchIndices: indices,
                        appendSlash: false,
                        appendSpace: true,
                        escapeForShell: false,
                        keepOpenAfterAccept: false
                    )
                }
            }
            if items.count == 1 && items[0].insert == partial { items = [] }
            DispatchQueue.main.async { done(items) }
        }
    }

    // MARK: environment variables (`$VAR`, `${VAR`)

    private static let safePreviewVars: Set<String> = [
        "HOME", "USER", "LOGNAME", "SHELL", "TERM", "COLORTERM", "LANG", "LC_ALL",
        "EDITOR", "VISUAL", "PAGER", "TMPDIR", "PWD", "OLDPWD", "GOPATH", "CARGO_HOME",
        "NVM_DIR", "HOMEBREW_PREFIX", "XDG_CONFIG_HOME", "XDG_DATA_HOME"
    ]

    private static func envRequest(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? {
        let word = parsed.current
        guard word.wordQuote != "'", let dollar = word.typed.lastIndex(of: "$") else { return nil }
        var start = word.typed.index(after: dollar)
        if start < word.typed.endIndex && word.typed[start] == "{" {
            start = word.typed.index(after: start)
        }
        let partial = String(word.typed[start...])
        // Only valid identifier characters after `$` / `${`.
        guard partial.unicodeScalars.allSatisfy({
            ($0.value >= 65 && $0.value <= 90) || ($0.value >= 97 && $0.value <= 122)
                || ($0.value >= 48 && $0.value <= 57) || $0.value == 95
        }) else { return nil }
        // Don't trigger on a bare prompt `$` when it's the only character and there's no command.
        if partial.isEmpty && parsed.commandWords.isEmpty { return nil }
        return SuggestionRequest(kind: .envVar(cwd: cwd, partial: partial),
                                 typed: partial, quote: nil,
                                 scopeKey: "env:\(cwd ?? "")")
    }

    private static func envItems(cwd: String?, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            var vars: [String: String?] = [:]
            for (k, v) in ProcessInfo.processInfo.environment {
                if safePreviewVars.contains(k) {
                    let preview = ProcInfo.abbreviate(v)
                    vars[k] = preview.count > 36 ? String(preview.prefix(36)) + "…" : preview
                } else {
                    vars[k] = "env"
                }
            }
            // Merge keys from `.env` / `.env.local` in `cwd` (never exposing values).
            if let cwd {
                for name in [".env", ".env.local", ".env.development"] {
                    let path = (cwd as NSString).appendingPathComponent(name)
                    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
                    for raw in text.components(separatedBy: .newlines) {
                        let line = raw.trimmingCharacters(in: .whitespaces)
                        guard !line.isEmpty, !line.hasPrefix("#") else { continue }
                        let clean = line.hasPrefix("export ") ? String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) : line
                        guard let eq = clean.firstIndex(of: "=") else { continue }
                        let key = clean[..<eq].trimmingCharacters(in: .whitespaces)
                        if !key.isEmpty && vars[key] == nil { vars[key] = name }
                    }
                }
            }

            var scored: [(String, String?, Int, [Int])] = []
            for (k, detail) in vars {
                guard let m = SuggestionEngine.match(query: partial, candidate: k) else { continue }
                let dotEnvBonus = (detail?.hasPrefix(".env") == true) ? 500 : 0
                scored.append((k, detail, m.rank + dotEnvBonus, m.indices))
            }
            scored.sort { a, b in
                if a.2 != b.2 { return a.2 > b.2 }
                return a.0 < b.0
            }
            var items = scored.prefix(40).map { k, detail, _, indices in
                SuggestionItem(
                    title: k,
                    detail: detail,
                    insert: k,
                    icon: .symbol("dollarsign.circle", ansiIndex: 2),
                    matchIndices: indices,
                    appendSlash: false,
                    appendSpace: false,
                    escapeForShell: false,
                    keepOpenAfterAccept: false
                )
            }
            if items.count == 1 && items[0].title == partial { items = [] }
            DispatchQueue.main.async { done(items) }
        }
    }
}
