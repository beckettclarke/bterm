import AppKit

/// File-type icons for path suggestions: a glyph per language or tool (the Swift bird, the JS
/// badge, a picture for images…), tinted per type. The artwork lives in `FileIconData`.
enum FileIcons {
    /// The icon for a file name, matched like the file tree it comes from: the whole name first,
    /// then each extension from longest to shortest (`app.test.ts`: `test.ts`, then `ts`).
    static func token(for name: String, isDirectory: Bool) -> String {
        if isDirectory { return "folder" }
        let lower = name.lowercased()
        if let t = FileIconData.fileNames[lower] { return t }
        var rest = Substring(lower)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if let t = FileIconData.extensions[String(rest)] { return t }
        }
        return "default"
    }

    private static var images: [String: NSImage] = [:]
    private static var paths: [String: [CGPath]] = [:]

    /// A 16pt image for `token` in `theme`'s tint, drawn sharp at any scale.
    static func image(for token: String, theme: Theme) -> NSImage {
        let key = "\(token)|\(theme.isDark)|\(theme.fg)"
        if let hit = images[key] { return hit }
        let token = FileIconData.icons[token] == nil ? "default" : token
        let layers = FileIconData.icons[token] ?? []
        let shapes = paths[token] ?? layers.map { path(from: $0.path) }
        paths[token] = shapes
        let tint = FileIconData.colors[token].map { NSColor(hex: theme.isDark ? $0.dark : $0.light) } ?? theme.fgColor

        // Flipped, so the artwork's y-down coordinates draw as they are.
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: rect.width / 16, y: rect.height / 16)
            for (layer, shape) in zip(layers, shapes) {
                ctx.setFillColor(tint.withAlphaComponent(tint.alphaComponent * layer.opacity).cgColor)
                ctx.addPath(shape)
                ctx.fillPath(using: layer.evenOdd ? .evenOdd : .winding)
            }
            return true
        }
        images[key] = image
        return image
    }

    /// Reads the generator's absolute `M`/`L`/`C`/`Z` path data.
    private static func path(from data: String) -> CGPath {
        let path = CGMutablePath()
        var numbers: [CGFloat] = []
        var command: Character = "M"

        func flush() {
            let n = numbers
            switch command {
            case "M" where n.count >= 2: path.move(to: CGPoint(x: n[0], y: n[1]))
            case "L" where n.count >= 2: path.addLine(to: CGPoint(x: n[0], y: n[1]))
            case "C" where n.count >= 6:
                path.addCurve(to: CGPoint(x: n[4], y: n[5]),
                              control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
            default: break
            }
            numbers.removeAll(keepingCapacity: true)
        }

        for part in data.split(separator: " ") {
            if let c = part.first, part.count == 1, "MLCZ".contains(c) {
                flush()
                command = c
                if c == "Z" { path.closeSubpath() }
            } else if let v = Double(part) {
                numbers.append(CGFloat(v))
            }
        }
        flush()
        return path
    }
}
