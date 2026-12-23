import Foundation
import Darwin

/// Cheap kernel queries used to label tabs and the status bar without shell integration.
enum ProcInfo {
    static func name(of pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: 256)
        if proc_name(pid, &buf, UInt32(buf.count)) > 0 { return String(cString: buf) }
        // proc_name is denied for setuid/root processes (top, sudo…); sysctl still reports p_comm.
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return withUnsafePointer(to: &info.kp_proc.p_comm) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
        }
    }

    static func commandLine(of pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var data = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &data, &size, nil, 0) == 0 else { return nil }
        let argc = data.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }
        var offset = MemoryLayout<Int32>.size

        func argument() -> String? {
            guard offset < data.count else { return nil }
            guard let end = data[offset...].firstIndex(of: 0) else { return nil }
            let value = String(decoding: data[offset..<end], as: UTF8.self)
            offset = end + 1
            return value
        }

        _ = argument()
        while offset < data.count, data[offset] == 0 { offset += 1 }
        guard let first = argument() else { return nil }
        // A program that rewrote its title to a whole command line ("vim 'my file.txt'") keeps
        // its quoting only as typed, so it goes back verbatim instead of word by word.
        if first.contains(where: \.isWhitespace) { return first }
        let rest = (1..<argc).compactMap { _ in argument() }
        return ([first] + rest).map(shellEscape).joined(separator: " ")
    }

    static func cwd(of pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }

    /// Current branch for a directory, read straight from `.git/HEAD`.
    static func gitBranch(in dir: String) -> String? {
        var url = URL(fileURLWithPath: dir)
        let fm = FileManager.default
        for _ in 0..<40 {
            let git = url.appendingPathComponent(".git")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: git.path, isDirectory: &isDir) {
                var headURL = git.appendingPathComponent("HEAD")
                if !isDir.boolValue, let s = try? String(contentsOf: git, encoding: .utf8),
                   s.hasPrefix("gitdir:") {
                    let p = s.dropFirst(7).trimmingCharacters(in: .whitespacesAndNewlines)
                    headURL = URL(fileURLWithPath: p, relativeTo: url).appendingPathComponent("HEAD")
                }
                guard let head = try? String(contentsOf: headURL, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
                if head.hasPrefix("ref: refs/heads/") { return String(head.dropFirst(16)) }
                return String(head.prefix(7))
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    /// Whether a repository has uncommitted or untracked files. Returns the last cached answer
    /// immediately (so the status bar never flickers) and refreshes off the main thread when stale;
    /// `done` runs on the main thread when a fresh check finishes.
    @discardableResult
    static func gitDirty(in dir: String, done: @escaping (Bool?) -> Void) -> Bool? {
        let cached = dirtyCache[dir]
        if let hit = cached, Date().timeIntervalSince(hit.at) < 10 { return hit.value }
        if !dirtyChecks.contains(dir) {
            dirtyChecks.insert(dir)
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                p.arguments = ["status", "--porcelain", "--untracked-files=normal"]
                p.currentDirectoryURL = URL(fileURLWithPath: dir)
                let pipe = Pipe()
                p.standardOutput = pipe
                p.standardError = FileHandle.nullDevice
                let value: Bool?
                if (try? p.run()) != nil {
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    p.waitUntilExit()
                    value = p.terminationStatus == 0 ? !data.isEmpty : nil
                } else {
                    value = nil
                }
                DispatchQueue.main.async {
                    if dirtyCache.count > 64 { dirtyCache.removeAll() }
                    dirtyCache[dir] = (Date(), value)
                    dirtyChecks.remove(dir)
                    done(value)
                }
            }
        }
        return cached?.value
    }

    private static var dirtyCache: [String: (at: Date, value: Bool?)] = [:]
    private static var dirtyChecks: Set<String> = []

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    static var loginShell: String {
        if let pw = getpwuid(getuid()), let sh = pw.pointee.pw_shell {
            let s = String(cString: sh)
            if !s.isEmpty, FileManager.default.isExecutableFile(atPath: s) { return s }
        }
        return "/bin/zsh"
    }

    /// `LANG` for a shell that would start without one: the system language and region as a UTF-8
    /// locale (en_GB.UTF-8), so dates, sorting and messages match what the rest of macOS shows.
    static var defaultLocale: String {
        let locale = Locale.current.language
        var id = locale.languageCode?.identifier ?? "en"
        if let region = locale.region?.identifier { id += "_" + region }
        id += ".UTF-8"
        return availableLocales.contains(id) ? id : "en_US.UTF-8"
    }

    private static let availableLocales: Set<String> = {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/locale")
        p.arguments = ["-a"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))
    }()

    static func shellEscape(_ path: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+,@%:~"))
        if path.unicodeScalars.allSatisfy({ safe.contains($0) }) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
