import Foundation

/// Inline suggestions for project scripts and build tasks:
/// `npm run` / `pnpm` / `bun` / `yarn` (package.json), `make` (Makefile), `just` (justfile),
/// `cargo run --bin` (Cargo.toml) and `swift run` (Package.swift).
enum TaskSuggestions {
    struct TaskEntry {
        let name: String
        let detail: String?
        let symbol: String
        let ansiIndex: Int
    }

    private static let queue = DispatchQueue(label: "bterm.task-suggestions", qos: .userInitiated)
    private static var cache: [String: (at: Date, items: [TaskEntry])] = [:]

    static func register() {
        SuggestionEngine.taskBuilder = { parsed, cwd in request(for: parsed, cwd: cwd) }
        SuggestionEngine.extraHandlers["task"] = { req, done in
            guard case .task(let runner, let cwd, let partial) = req.kind else {
                return DispatchQueue.main.async { done([]) }
            }
            items(runner: runner, cwd: cwd, partial: partial, done: done)
        }
    }

    private static func request(for parsed: PromptLine, cwd: String?) -> SuggestionRequest? {
        guard let cwd, let cmd = parsed.command else { return nil }
        let word = parsed.current
        guard !word.value.hasPrefix("-"), !word.value.contains("/") else { return nil }
        let words = parsed.commandWords

        let runner: String?
        switch cmd {
        case "npm":
            runner = (words.count == 2 && (words[1] == "run" || words[1] == "run-script")) ? "package.json" : nil
        case "pnpm", "yarn", "bun":
            if words.count == 1 || (words.count == 2 && words[1] == "run") {
                runner = "package.json"
            } else {
                runner = nil
            }
        case "make":
            runner = "Makefile"
        case "just":
            runner = "justfile"
        case "swift":
            runner = (words.count == 2 && words[1] == "run") ? "Package.swift" : nil
        case "cargo":
            if words.count >= 2 && words[1] == "run" && parsed.previous == "--bin" {
                runner = "Cargo.toml"
            } else {
                runner = nil
            }
        default:
            runner = nil
        }

        guard let runner else { return nil }
        return SuggestionRequest(kind: .task(runner: runner, cwd: cwd, partial: word.value),
                                 typed: word.typed, quote: word.wordQuote,
                                 scopeKey: "task:\(runner):\(cwd)")
    }

    private static func items(runner: String, cwd: String, partial: String, done: @escaping ([SuggestionItem]) -> Void) {
        queue.async {
            let all = loadTasks(runner: runner, cwd: cwd)
            var scored: [(TaskEntry, Int, [Int])] = []
            for t in all {
                guard let m = SuggestionEngine.match(query: partial, candidate: t.name) else { continue }
                scored.append((t, m.rank, m.indices))
            }
            if !partial.isEmpty {
                scored.sort { a, b in
                    if a.1 != b.1 { return a.1 > b.1 }
                    return a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending
                }
            }
            var items = scored.prefix(40).map { t, _, indices in
                SuggestionItem(
                    title: t.name,
                    detail: t.detail,
                    insert: t.name,
                    icon: .symbol(t.symbol, ansiIndex: t.ansiIndex),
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

    private static func loadTasks(runner: String, cwd: String) -> [TaskEntry] {
        let key = "\(runner)|\(cwd)"
        if let hit = cache[key], Date().timeIntervalSince(hit.at) < 5 { return hit.items }
        let items: [TaskEntry]
        switch runner {
        case "package.json": items = parsePackageJSON(in: cwd)
        case "Makefile": items = parseMakefile(in: cwd)
        case "justfile": items = parseJustfile(in: cwd)
        case "Package.swift": items = parsePackageSwift(in: cwd)
        case "Cargo.toml": items = parseCargoToml(in: cwd)
        default: items = []
        }
        if cache.count > 32 { cache.removeAll() }
        cache[key] = (Date(), items)
        return items
    }

    /// Walks up from `cwd` (at most 6 parents) looking for any of `names`.
    private static func findFile(named names: [String], from cwd: String) -> URL? {
        var url = URL(fileURLWithPath: cwd, isDirectory: true)
        let fm = FileManager.default
        for _ in 0..<6 {
            for name in names {
                let candidate = url.appendingPathComponent(name)
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    private static func parsePackageJSON(in cwd: String) -> [TaskEntry] {
        guard let url = findFile(named: ["package.json"], from: cwd),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let scripts = json["scripts"] as? [String: String] else { return [] }
        return scripts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { name in
            TaskEntry(name: name, detail: scripts[name], symbol: "play.fill", ansiIndex: 2)
        }
    }

    private static func parseMakefile(in cwd: String) -> [TaskEntry] {
        guard let url = findFile(named: ["Makefile", "makefile", "GNUmakefile"], from: cwd),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [TaskEntry] = []
        var seen: Set<String> = []
        let lines = text.components(separatedBy: .newlines)
        for (i, line) in lines.enumerated() {
            guard !line.isEmpty, let first = line.first, !first.isWhitespace, first != "#", first != "." else { continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            // Skip variable assignments (`FOO := bar`, `FOO ::= bar`).
            let after = line.index(after: colon)
            if after < line.endIndex && (line[after] == "=" || line[after] == ":") { continue }
            let lhs = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard !lhs.isEmpty, !lhs.contains("="), !lhs.contains("$"), !lhs.contains("%") else { continue }
            let comment: String?
            if let hash = line.range(of: "##") {
                comment = line[hash.upperBound...].trimmingCharacters(in: .whitespaces)
            } else if i + 1 < lines.count, lines[i + 1].hasPrefix("\t") {
                let cmd = lines[i + 1].trimmingCharacters(in: .whitespaces)
                comment = cmd.hasPrefix("@") ? String(cmd.dropFirst()) : cmd
            } else {
                comment = nil
            }
            for target in lhs.split(separator: " ").map(String.init) where !target.hasPrefix(".") && seen.insert(target).inserted {
                out.append(TaskEntry(name: target, detail: comment, symbol: "hammer", ansiIndex: 3))
            }
        }
        return out
    }

    private static func parseJustfile(in cwd: String) -> [TaskEntry] {
        guard let url = findFile(named: ["justfile", "Justfile", ".justfile"], from: cwd),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [TaskEntry] = []
        var seen: Set<String> = []
        let lines = text.components(separatedBy: .newlines)
        var lastComment: String?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                lastComment = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                continue
            }
            if trimmed.isEmpty || line.first?.isWhitespace == true {
                if trimmed.isEmpty { lastComment = nil }
                continue
            }
            // Skip `alias`, `set`, `export`, `import`, variable assignments `x := y`.
            if trimmed.hasPrefix("set ") || trimmed.hasPrefix("export ") || trimmed.hasPrefix("import")
                || trimmed.hasPrefix("mod ") || trimmed.hasPrefix("[") || trimmed.contains(":=") {
                lastComment = nil
                continue
            }
            if trimmed.hasPrefix("alias "), let eq = trimmed.firstIndex(of: "=") {
                let lhs = trimmed.dropFirst(6)[..<eq].trimmingCharacters(in: .whitespaces)
                let rhs = trimmed[trimmed.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if !lhs.isEmpty && seen.insert(lhs).inserted {
                    out.append(TaskEntry(name: lhs, detail: "→ \(rhs)", symbol: "bolt.fill", ansiIndex: 4))
                }
                lastComment = nil
                continue
            }
            if let colon = line.firstIndex(of: ":") {
                let head = line[..<colon].trimmingCharacters(in: .whitespaces)
                if let name = head.split(separator: " ").first.map(String.init),
                   !name.isEmpty, !name.hasPrefix("_"), seen.insert(name).inserted {
                    out.append(TaskEntry(name: name, detail: lastComment, symbol: "bolt.fill", ansiIndex: 4))
                }
            }
            lastComment = nil
        }
        return out
    }

    private static func parsePackageSwift(in cwd: String) -> [TaskEntry] {
        guard let url = findFile(named: ["Package.swift"], from: cwd),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let pattern = #"(?:executableTarget|executable)\s*\(\s*name:\s*"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        var seen: Set<String> = []
        var out: [TaskEntry] = []
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: match.range(at: 1))
            if seen.insert(name).inserted {
                out.append(TaskEntry(name: name, detail: "Package.swift", symbol: "swift", ansiIndex: 1))
            }
        }
        return out
    }

    private static func parseCargoToml(in cwd: String) -> [TaskEntry] {
        guard let url = findFile(named: ["Cargo.toml"], from: cwd),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var out: [TaskEntry] = []
        var seen: Set<String> = []
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line
                continue
            }
            if (section == "[package]" || section == "[[bin]]"),
               line.hasPrefix("name"), let eq = line.firstIndex(of: "=") {
                let rhs = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                if !rhs.isEmpty && seen.insert(rhs).inserted {
                    out.append(TaskEntry(name: rhs, detail: section == "[[bin]]" ? "bin" : "package",
                                         symbol: "shippingbox", ansiIndex: 3))
                }
            }
        }
        return out
    }
}
