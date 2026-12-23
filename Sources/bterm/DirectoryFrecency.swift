import Foundation

/// Tracks recently and frequently visited folders so `cd <partial>` can jump to them from anywhere
/// (like a built-in, zero-setup zoxide).
enum DirectoryFrecency {
    private struct Entry: Codable {
        var score: Double
        var lastVisited: Date
    }

    private static let queue = DispatchQueue(label: "bterm.frecency", qos: .utility)
    private static var url: URL { Session.directory.appendingPathComponent("frecency.json") }
    private static var entries: [String: Entry] = [:]
    private static var loaded = false
    private static var saveScheduled = false

    static func register() {
        queue.async { loadLocked() }
        PathCompletion.frecencyProvider = { partial, cwd, existing in
            matches(for: partial, excludingCwd: cwd, existing: existing)
        }
    }

    /// Records a visit to `path` (called when a pane's working directory changes).
    static func record(_ path: String) {
        let clean = (path as NSString).standardizingPath
        let home = NSHomeDirectory()
        guard clean != "/", clean != home, !clean.isEmpty else { return }
        queue.async {
            loadLocked()
            let now = Date()
            if var e = entries[clean] {
                // Ignore rapid repeat polls for the same visit.
                guard now.timeIntervalSince(e.lastVisited) > 30 else { return }
                e.score = decayed(e, now: now) + 1.0
                e.lastVisited = now
                entries[clean] = e
            } else {
                entries[clean] = Entry(score: 1.0, lastVisited: now)
            }
            if entries.count > 300 {
                let sorted = entries.sorted { decayed($0.value, now: now) > decayed($1.value, now: now) }
                entries = Dictionary(uniqueKeysWithValues: sorted.prefix(240).map { ($0.key, $0.value) })
            }
            scheduleSaveLocked()
        }
    }

    /// Saves pending frecency updates immediately (called on quit).
    static func flush() {
        queue.sync {
            guard loaded else { return }
            saveLocked()
        }
    }

    private static func matches(for partial: String, excludingCwd cwd: String, existing: Set<String>) -> [SuggestionItem] {
        let snapshot: [(String, Double)] = queue.sync {
            loadLocked()
            let now = Date()
            return entries.map { ($0.key, decayed($0.value, now: now)) }
        }
        let fm = FileManager.default
        let cleanCwd = (cwd as NSString).standardizingPath
        var scored: [(path: String, name: String, abbrev: String, rank: Double, indices: [Int])] = []

        for (path, frecency) in snapshot {
            guard path != cleanCwd, !existing.contains(path) else { continue }
            let name = (path as NSString).lastPathComponent
            let abbrev = ProcInfo.abbreviate(path)
            let nameMatch = SuggestionEngine.match(query: partial, candidate: name)
            let pathMatch = nameMatch == nil ? SuggestionEngine.match(query: partial, candidate: abbrev) : nil
            guard let match = nameMatch ?? pathMatch else { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            let bonus = nameMatch != nil ? 10_000.0 : 0.0
            let total = Double(match.rank) + bonus + log2(1.0 + frecency) * 400.0
            scored.append((path, name, abbrev, total, nameMatch?.indices ?? []))
        }
        scored.sort { $0.rank > $1.rank }

        return scored.prefix(8).map { row in
            // Preserve leading `~/` unescaped so the shell expands it cleanly; escape the rest.
            let insert: String
            if row.abbrev.hasPrefix("~/") {
                insert = "~/" + escapePathComponents(String(row.abbrev.dropFirst(2)))
            } else {
                insert = escapePathComponents(row.path)
            }
            return SuggestionItem(
                title: row.name,
                detail: row.abbrev,
                insert: insert,
                icon: .symbol("clock.arrow.circlepath", ansiIndex: 4),
                matchIndices: row.indices,
                appendSlash: true,
                appendSpace: false,
                escapeForShell: false,
                keepOpenAfterAccept: true
            )
        }
    }

    private static func escapePathComponents(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { PathCompletion.escape(String($0), quote: nil) }
            .joined(separator: "/")
    }

    private static func decayed(_ e: Entry, now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(e.lastVisited) / 86_400)
        // 14-day half-life: recent folders stay near the top while old ones fade gracefully.
        return e.score * pow(0.5, days / 14.0)
    }

    private static func loadLocked() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = decoded
    }

    private static func scheduleSaveLocked() {
        guard !saveScheduled else { return }
        saveScheduled = true
        queue.asyncAfter(deadline: .now() + 5) {
            saveScheduled = false
            saveLocked()
        }
    }

    private static func saveLocked() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
