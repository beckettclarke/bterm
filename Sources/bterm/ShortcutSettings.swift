import AppKit

/// The Shortcuts page: every remappable action in two columns, grouped, each next to its key.
final class ShortcutGrid: FlippedView {
    private var sections: [(heading: NSTextField, rows: [ShortcutRow])] = []
    static let rowH: CGFloat = 36
    static let headingH: CGFloat = 32
    static let gap: CGFloat = 12

    init(theme: Theme) {
        super.init(frame: .zero)
        for group in ["Shell", "Tabs", "Panes", "Terminal", "View"] {
            let heading = label(group.uppercased(), size: 11, weight: .semibold, color: theme.mutedColor)
            addSubview(heading)
            let rows = Shortcut.allCases.filter { $0.group == group }.map { ShortcutRow(shortcut: $0, theme: theme) }
            rows.forEach(addSubview)
            sections.append((heading, rows))
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func height(for width: CGFloat) -> CGFloat {
        sections.reduce(0) { total, s in
            total + ShortcutGrid.headingH + CGFloat((s.rows.count + 1) / 2) * ShortcutGrid.rowH + ShortcutGrid.gap
        }
    }

    func refresh() { for s in sections { s.rows.forEach { $0.refresh() } } }

    override func layout() {
        super.layout()
        let column = (bounds.width - ShortcutGrid.gap) / 2
        var y: CGFloat = 0
        for (heading, rows) in sections {
            heading.frame = NSRect(x: 0, y: y + 6, width: bounds.width, height: 16)
            y += ShortcutGrid.headingH
            for (i, r) in rows.enumerated() {
                r.frame = NSRect(x: CGFloat(i % 2) * (column + ShortcutGrid.gap), y: y + CGFloat(i / 2) * ShortcutGrid.rowH,
                                 width: column, height: ShortcutGrid.rowH)
            }
            y += CGFloat((rows.count + 1) / 2) * ShortcutGrid.rowH + ShortcutGrid.gap
        }
    }
}

final class ShortcutRow: FlippedView {
    let shortcut: Shortcut
    private let title: NSTextField
    private let recorder: KeyRecorderButton

    init(shortcut: Shortcut, theme: Theme) {
        self.shortcut = shortcut
        title = label(shortcut.title, size: 13, color: theme.fgColor)
        recorder = KeyRecorderButton(shortcut: shortcut, theme: theme)
        super.init(frame: .zero)
        addSubview(title)
        addSubview(recorder)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func refresh() { recorder.key = shortcut.current }

    override func layout() {
        super.layout()
        let size = recorder.intrinsicContentSize
        recorder.frame = NSRect(x: bounds.width - size.width, y: (bounds.height - size.height) / 2,
                                width: size.width, height: size.height)
        let h = title.intrinsicContentSize.height
        title.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: max(0, recorder.frame.minX - 10), height: h)
    }
}

/// A shortcut drawn as a key chip. Clicking it records the next key press: Esc cancels, ⌫ unbinds.
final class KeyRecorderButton: NSControl {
    var key: Shortcut.Key { didSet { redraw() } }
    var onChange: (() -> Void)?
    private let shortcut: Shortcut
    private var theme: Theme
    private var hovering = false
    private var recording = false
    private var monitor: Any?
    private var tracking: NSTrackingArea?
    private static weak var active: KeyRecorderButton?

    init(shortcut: Shortcut, theme: Theme) {
        self.shortcut = shortcut
        self.theme = theme
        key = shortcut.current
        super.init(frame: .zero)
        toolTip = "Click, then press the keys. ⌫ removes the shortcut."
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    private var text: String {
        recording ? "Press keys…" : key.label.isEmpty ? "None" : key.label
    }

    override var intrinsicContentSize: NSSize {
        let w = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).width
        return NSSize(width: ceil(w) + 18, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        (hovering || recording ? theme.hoverColor : theme.bgColor).setFill()
        path.fill()
        (recording ? theme.accentColor : theme.borderColor).setStroke()
        path.lineWidth = recording ? 1.5 : 1
        path.stroke()
        let dim = key.label.isEmpty && !recording
        let s = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: dim ? theme.mutedColor.withAlphaComponent(0.6) : theme.fgColor])
        s.draw(at: NSPoint(x: 9, y: (bounds.height - s.size().height) / 2))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { recording ? stop() : start() }

    private func redraw() {
        needsDisplay = true
        invalidateIntrinsicContentSize()
        superview?.needsLayout = true
    }

    private func start() {
        KeyRecorderButton.active?.stop()
        KeyRecorderButton.active = self
        recording = true
        redraw()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.recording else { return event }
            switch event.keyCode {
            case 53: break                                   // Esc: keep the current key
            case 51, 117: Settings.shared.setShortcut(self.shortcut, to: Shortcut.Key.none)
            default:
                guard let pressed = Shortcut.Key(event: event) else { NSSound.beep(); return nil }
                Settings.shared.setShortcut(self.shortcut, to: pressed)
            }
            self.stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        if KeyRecorderButton.active === self { KeyRecorderButton.active = nil }
        key = shortcut.current
        onChange?()
    }
}
