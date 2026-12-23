import AppKit

/// Detects clickable `file:line:col` paths, hex colors, and Unix timestamps under the pointer
/// in terminal output, opens clicked paths, and renders compact `⌘`-hover preview cards.
enum TerminalToken {
    struct FileLocation: Equatable {
        let path: String
        let line: Int?
        let column: Int?
        let isDirectory: Bool
    }

    enum Match: Equatable {
        case file(FileLocation)
        case hexColor(hex: String, rgba: UInt32, r: Int, g: Int, b: Int)
        case timestamp(raw: String, date: Date, isMilliseconds: Bool)
    }

    private static let queue = DispatchQueue(label: "bterm.hover-preview", qos: .userInitiated)
    private static let tokenDelimiters = CharacterSet(charactersIn: " \t\"'<>()[]{}`|;,")

    /// Extracts the whitespace/bracket-delimited token containing `col` on `line`.
    static func token(in line: String, at col: Int) -> String? {
        let chars = Array(line)
        guard col >= 0, col < chars.count else { return nil }
        func isDelim(_ c: Character) -> Bool {
            c.unicodeScalars.allSatisfy { tokenDelimiters.contains($0) }
        }
        guard !isDelim(chars[col]) else { return nil }
        var lo = col
        while lo > 0 && !isDelim(chars[lo - 1]) { lo -= 1 }
        var hi = col
        while hi + 1 < chars.count && !isDelim(chars[hi + 1]) { hi += 1 }
        var raw = String(chars[lo...hi])
        // Trim trailing punctuation that commonly follows tokens in logs/prose.
        while let last = raw.last, ".:!?".contains(last) {
            // Preserve `file.ext` or `file:42`, only strip trailing `.` / `:` with nothing after.
            raw.removeLast()
        }
        return raw.isEmpty ? nil : raw
    }

    /// Classifies `token` (resolving relative paths against `cwd`).
    static func detect(token: String, cwd: String?) -> Match? {
        if token.contains("://") { return nil }
        if let color = parseHexColor(token) { return color }
        if let ts = parseTimestamp(token) { return ts }
        if let file = parseFileLocation(token, cwd: cwd) { return .file(file) }
        return nil
    }

    // MARK: hex color

    private static func parseHexColor(_ raw: String) -> Match? {
        guard raw.hasPrefix("#") else { return nil }
        let hex = String(raw.dropFirst())
        guard hex.count == 3 || hex.count == 6 || hex.count == 8,
              hex.unicodeScalars.allSatisfy({
                  ($0.value >= 48 && $0.value <= 57) || ($0.value >= 65 && $0.value <= 70) || ($0.value >= 97 && $0.value <= 102)
              }) else { return nil }
        let expanded: String
        if hex.count == 3 {
            expanded = hex.map { "\($0)\($0)" }.joined()
        } else {
            expanded = String(hex.prefix(6))
        }
        guard let rgb = UInt32(expanded, radix: 16) else { return nil }
        let r = Int((rgb >> 16) & 0xff), g = Int((rgb >> 8) & 0xff), b = Int(rgb & 0xff)
        return .hexColor(hex: raw, rgba: rgb, r: r, g: g, b: b)
    }

    // MARK: Unix timestamp

    private static func parseTimestamp(_ raw: String) -> Match? {
        guard raw.count == 10 || raw.count == 13,
              raw.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
              let value = Double(raw) else { return nil }
        let isMs = raw.count == 13
        let seconds = isMs ? value / 1000.0 : value
        // Plausible modern Unix epoch range: 2001-09-09 to 2039-01-01.
        guard seconds >= 1_000_000_000 && seconds <= 2_177_452_800 else { return nil }
        return .timestamp(raw: raw, date: Date(timeIntervalSince1970: seconds), isMilliseconds: isMs)
    }

    // MARK: file:line:col path

    private static func parseFileLocation(_ raw: String, cwd: String?) -> FileLocation? {
        // Split optional `:line` and `:line:col` suffixes.
        var pathPart = raw
        var lineNum: Int?
        var colNum: Int?

        let parts = raw.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count >= 3, let l = Int(parts[parts.count - 2]), let c = Int(parts[parts.count - 1]), l > 0, c > 0 {
            pathPart = parts.dropLast(2).joined(separator: ":")
            lineNum = l
            colNum = c
        } else if parts.count >= 2, let l = Int(parts[parts.count - 1]), l > 0 {
            pathPart = parts.dropLast().joined(separator: ":")
            lineNum = l
        }
        guard !pathPart.isEmpty else { return nil }
        // Strip common `a/` or `b/` git diff prefixes if the raw path doesn't exist.
        var candidates: [String] = []
        let expanded: String
        if pathPart.hasPrefix("~/") {
            expanded = NSHomeDirectory() + pathPart.dropFirst()
        } else if pathPart.hasPrefix("/") {
            expanded = pathPart
        } else if let cwd {
            expanded = (cwd as NSString).appendingPathComponent(pathPart)
        } else {
            return nil
        }
        candidates.append((expanded as NSString).standardizingPath)
        if (pathPart.hasPrefix("a/") || pathPart.hasPrefix("b/")), let cwd {
            let trimmed = String(pathPart.dropFirst(2))
            candidates.append(((cwd as NSString).appendingPathComponent(trimmed) as NSString).standardizingPath)
        }

        let fm = FileManager.default
        for candidate in candidates {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir) {
                // Avoid matching tiny single-letter tokens unless they contain a slash or extension.
                if !pathPart.contains("/") && !pathPart.contains(".") && pathPart.count < 3 { continue }
                return FileLocation(path: candidate, line: lineNum, column: colNum, isDirectory: isDir.boolValue)
            }
        }
        return nil
    }

    // MARK: opening clicked files

    /// Opens `location` in a code editor at `line:col` when available, or via Finder/NSWorkspace.
    /// Returns a short toast description.
    @discardableResult
    static func open(_ location: FileLocation) -> String {
        let name = (location.path as NSString).lastPathComponent
        let url = URL(fileURLWithPath: location.path)
        if location.isDirectory {
            NSWorkspace.shared.open(url)
            return "Opened \(ProcInfo.abbreviate(location.path))"
        }
        if let line = location.line, openInEditor(path: location.path, line: line, column: location.column) {
            return "Opened \(name):\(line)"
        }
        NSWorkspace.shared.open(url)
        return location.line.map { "Opened \(name):\($0)" } ?? "Opened \(name)"
    }

    private static func openInEditor(path: String, line: Int, column: Int?) -> Bool {
        let target = column.map { "\(path):\(line):\($0)" } ?? "\(path):\(line)"
        let env = ProcessInfo.processInfo.environment
        let editorHint = (env["VISUAL"] ?? env["EDITOR"] ?? "").lowercased()

        // Prefer the user's configured editor CLI, then common macOS editors with line-jump support.
        let candidates: [(cli: String, args: [String])] = [
            ("cursor", ["-g", target]),
            ("code", ["-g", target]),
            ("zed", [target]),
            ("subl", [target]),
        ]
        var ordered = candidates
        if let idx = candidates.firstIndex(where: { editorHint.contains($0.cli) }) {
            let preferred = ordered.remove(at: idx)
            ordered.insert(preferred, at: 0)
        }
        let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin",
                           "/Applications/Cursor.app/Contents/Resources/app/bin",
                           "/Applications/Visual Studio Code.app/Contents/Resources/app/bin",
                           "/Applications/Zed.app/Contents/MacOS"]
        let fm = FileManager.default
        for item in ordered {
            for dir in searchPaths {
                let bin = (dir as NSString).appendingPathComponent(item.cli)
                if fm.isExecutableFile(atPath: bin) {
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: bin)
                    p.arguments = item.args
                    p.standardOutput = FileHandle.nullDevice
                    p.standardError = FileHandle.nullDevice
                    if (try? p.run()) != nil { return true }
                }
            }
        }
        return false
    }

    // MARK: loading rich preview data off the main thread

    enum PreviewPayload {
        case color(hex: String, rgb: UInt32, r: Int, g: Int, b: Int)
        case timestamp(raw: String, local: String, relative: String, isMs: Bool)
        case directory(path: String, count: Int)
        case image(path: String, image: NSImage, sizeLabel: String)
        case text(path: String, line: Int?, lines: [(number: Int, text: String)], sizeLabel: String)
        case genericFile(path: String, sizeLabel: String)
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "heic", "tiff", "bmp", "ico"]

    static func loadPreview(for match: Match, done: @escaping (PreviewPayload?) -> Void) {
        switch match {
        case .hexColor(let hex, let rgb, let r, let g, let b):
            DispatchQueue.main.async { done(.color(hex: hex, rgb: rgb, r: r, g: g, b: b)) }
        case .timestamp(let raw, let date, let isMs):
            let fmt = DateFormatter()
            fmt.dateStyle = .medium
            fmt.timeStyle = .medium
            let rel = RelativeDateTimeFormatter()
            rel.unitsStyle = .full
            let local = fmt.string(from: date)
            let relative = rel.localizedString(for: date, relativeTo: Date())
            DispatchQueue.main.async { done(.timestamp(raw: raw, local: local, relative: relative, isMs: isMs)) }
        case .file(let loc):
            queue.async {
                let payload = buildFilePreview(loc)
                DispatchQueue.main.async { done(payload) }
            }
        }
    }

    private static func buildFilePreview(_ loc: FileLocation) -> PreviewPayload? {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: loc.path)
        if loc.isDirectory {
            let items = (try? fm.contentsOfDirectory(atPath: loc.path))?.filter { !$0.hasPrefix(".") }.count ?? 0
            return .directory(path: loc.path, count: items)
        }
        let attrs = try? fm.attributesOfItem(atPath: loc.path)
        let bytes = (attrs?[.size] as? Int64) ?? 0
        let sizeStr = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let ext = url.pathExtension.lowercased()

        if imageExtensions.contains(ext), bytes < 20_000_000, let img = NSImage(contentsOf: url) {
            let dim = "\(Int(img.size.width))×\(Int(img.size.height)) · \(sizeStr)"
            return .image(path: loc.path, image: img, sizeLabel: dim)
        }

        // Read a small snippet for text files (skip huge binaries).
        if bytes > 0, bytes < 2_000_000, let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            let cap = loc.line != nil ? 256_000 : 8_192
            let data = handle.readData(ofLength: cap)
            // Reject binary files containing NUL bytes.
            if !data.prefix(2048).contains(0), let text = String(data: data, encoding: .utf8) {
                let allLines = text.components(separatedBy: .newlines)
                let startLine: Int
                if let target = loc.line, target > 0 {
                    startLine = max(1, min(target - 2, max(1, allLines.count - 5)))
                } else {
                    startLine = 1
                }
                let endLine = min(allLines.count, startLine + 5)
                var snippet: [(Int, String)] = []
                if startLine <= endLine {
                    for n in startLine...endLine {
                        let raw = allLines[n - 1].replacingOccurrences(of: "\t", with: "  ")
                        snippet.append((n, raw.count > 72 ? String(raw.prefix(72)) + "…" : raw))
                    }
                }
                if !snippet.isEmpty {
                    return .text(path: loc.path, line: loc.line, lines: snippet, sizeLabel: sizeStr)
                }
            }
        }
        return .genericFile(path: loc.path, sizeLabel: sizeStr)
    }
}

/// Floating `⌘`-hover card drawn over a pane for file previews, hex color swatches and timestamps.
final class HoverPreviewView: PassthroughView {
    private var payload: TerminalToken.PreviewPayload?
    private var theme = Settings.shared.theme

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = 16
        layer?.shadowOffset = CGSize(width: 0, height: -6)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func apply(theme: Theme) {
        self.theme = theme
        layer?.backgroundColor = theme.panelColor.cgColor
        layer?.borderColor = theme.borderColor.cgColor
        layer?.shadowOpacity = theme.isDark ? 0.48 : 0.16
        needsDisplay = true
    }

    func show(_ payload: TerminalToken.PreviewPayload) -> NSSize {
        self.payload = payload
        needsDisplay = true
        return preferredSize(for: payload)
    }

    private func preferredSize(for payload: TerminalToken.PreviewPayload) -> NSSize {
        switch payload {
        case .color(let hex, _, let r, let g, let b):
            let s1 = (hex as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)]).width
            let s2 = ("rgb(\(r), \(g), \(b))" as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]).width
            return NSSize(width: max(s1, s2) + 52, height: 46)
        case .timestamp(_, let local, let relative, _):
            let w1 = (local as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12.5, weight: .medium)]).width
            let w2 = (relative as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
            return NSSize(width: max(w1, w2) + 46, height: 46)
        case .directory(let path, _):
            let title = ProcInfo.abbreviate(path)
            let w = (title as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)]).width
            return NSSize(width: min(max(w + 48, 220), 420), height: 48)
        case .genericFile(let path, _):
            let name = (path as NSString).lastPathComponent
            let w = (name as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)]).width
            return NSSize(width: min(max(w + 48, 210), 380), height: 48)
        case .image(_, let img, _):
            let maxW: CGFloat = 220, maxH: CGFloat = 140
            let aspect = img.size.height > 0 ? img.size.width / img.size.height : 1
            let w = min(maxW, max(140, maxH * aspect))
            let h = min(maxH, w / max(0.2, aspect))
            return NSSize(width: ceil(w) + 20, height: ceil(h) + 54)
        case .text(let path, _, let lines, _):
            let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            let maxLineW = lines.map { ("\($0.number)  \($0.text)" as NSString).size(withAttributes: [.font: mono]).width }.max() ?? 160
            let headerW = ((path as NSString).lastPathComponent as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)]).width + 90
            let w = min(max(max(maxLineW, headerW) + 28, 260), 480)
            let h = 38 + CGFloat(lines.count) * 16 + 14
            return NSSize(width: ceil(w), height: h)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let payload else { return }
        switch payload {
        case .color(let hex, let rgb, let r, let g, let b):
            let swatch = NSRect(x: 10, y: 10, width: 26, height: 26)
            let p = NSBezierPath(roundedRect: swatch, xRadius: 6, yRadius: 6)
            NSColor(hex: rgb).setFill()
            p.fill()
            theme.borderColor.setStroke()
            p.lineWidth = 1
            p.stroke()
            NSAttributedString(string: hex, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold),
                .foregroundColor: theme.fgColor]).draw(at: NSPoint(x: 44, y: 7))
            NSAttributedString(string: "rgb(\(r), \(g), \(b))", attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: theme.mutedColor]).draw(at: NSPoint(x: 44, y: 24))

        case .timestamp(_, let local, let relative, let isMs):
            drawSymbol("clock", tint: theme.accentColor, in: NSRect(x: 12, y: 14, width: 18, height: 18))
            NSAttributedString(string: local, attributes: [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: theme.fgColor]).draw(at: NSPoint(x: 36, y: 7))
            NSAttributedString(string: relative + (isMs ? " · ms" : ""), attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: theme.mutedColor]).draw(at: NSPoint(x: 36, y: 24))

        case .directory(let path, let count):
            FileIcons.image(for: "folder", theme: theme).draw(
                in: NSRect(x: 12, y: 15, width: 18, height: 18),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let title = ProcInfo.abbreviate(path)
            NSAttributedString(string: title, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: theme.fgColor]).draw(
                    with: NSRect(x: 36, y: 8, width: bounds.width - 46, height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            NSAttributedString(string: "\(count) \(count == 1 ? "item" : "items") · ⌘-click to open", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: theme.mutedColor]).draw(at: NSPoint(x: 36, y: 26))

        case .genericFile(let path, let sizeLabel):
            let name = (path as NSString).lastPathComponent
            FileIcons.image(for: FileIcons.token(for: name, isDirectory: false), theme: theme).draw(
                in: NSRect(x: 12, y: 15, width: 18, height: 18),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSAttributedString(string: name, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: theme.fgColor]).draw(
                    with: NSRect(x: 36, y: 8, width: bounds.width - 46, height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            NSAttributedString(string: "\(sizeLabel) · ⌘-click to open", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: theme.mutedColor]).draw(at: NSPoint(x: 36, y: 26))

        case .image(let path, let img, let sizeLabel):
            let name = (path as NSString).lastPathComponent
            let imgRect = NSRect(x: 10, y: 10, width: bounds.width - 20, height: bounds.height - 54)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: imgRect, xRadius: 6, yRadius: 6).addClip()
            img.draw(in: imgRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            NSAttributedString(string: name, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: theme.fgColor]).draw(
                    with: NSRect(x: 10, y: imgRect.maxY + 8, width: bounds.width - 20, height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            NSAttributedString(string: "\(sizeLabel) · ⌘-click to open", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5),
                .foregroundColor: theme.mutedColor]).draw(at: NSPoint(x: 10, y: imgRect.maxY + 25))

        case .text(let path, let targetLine, let lines, let sizeLabel):
            let name = (path as NSString).lastPathComponent
            FileIcons.image(for: FileIcons.token(for: name, isDirectory: false), theme: theme).draw(
                in: NSRect(x: 10, y: 9, width: 16, height: 16),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            let header = targetLine.map { "\(name):\($0)" } ?? name
            let meta = NSAttributedString(string: sizeLabel, attributes: [
                .font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: theme.mutedColor])
            let mw = ceil(meta.size().width)
            meta.draw(at: NSPoint(x: bounds.width - 12 - mw, y: 10))
            NSAttributedString(string: header, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: theme.fgColor]).draw(
                    with: NSRect(x: 32, y: 9, width: max(0, bounds.width - 48 - mw), height: 16),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

            theme.borderColor.setFill()
            NSRect(x: 10, y: 31, width: bounds.width - 20, height: 1).fill()

            let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
            let numW = CGFloat(String(lines.last?.number ?? 1).count) * 7 + 12
            var y: CGFloat = 38
            for row in lines {
                let isTarget = row.number == targetLine
                if isTarget {
                    theme.hoverColor.setFill()
                    NSBezierPath(roundedRect: NSRect(x: 6, y: y - 1, width: bounds.width - 12, height: 16),
                                 xRadius: 4, yRadius: 4).fill()
                }
                let numStr = NSAttributedString(string: "\(row.number)", attributes: [
                    .font: mono,
                    .foregroundColor: isTarget ? theme.accentColor : theme.mutedColor.withAlphaComponent(0.6)])
                numStr.draw(at: NSPoint(x: 12, y: y))
                let textStr = NSAttributedString(string: row.text, attributes: [
                    .font: mono,
                    .foregroundColor: isTarget ? theme.fgColor : theme.fgColor.withAlphaComponent(0.8)])
                textStr.draw(with: NSRect(x: 12 + numW, y: y, width: bounds.width - 22 - numW, height: 15),
                             options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
                y += 16
            }
        }
    }

    private func drawSymbol(_ name: String, tint: NSColor, in rect: NSRect) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium).applying(.init(paletteColors: [tint]))
        if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
            let s = img.size
            img.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                     from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
