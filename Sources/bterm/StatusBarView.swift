import AppKit

/// Footer in the style of a deployment dashboard: status dot, process, directory, branch, grid size.
final class StatusBarView: NSView {
    struct Segment {
        var symbol: String?
        var text: String
        var mono = false
        /// Drawn in the theme's red, for a failed command's exit code.
        var isError = false
    }

    private let dot = CALayer()
    private let topLine = CALayer()
    private var left: [SegmentView] = []
    private var right: [SegmentView] = []
    private var theme = Settings.shared.theme
    private var running = false

    var onClickProcess: ((NSView) -> Void)?
    var onClickDirectory: ((NSView) -> Void)?
    var onClickBranch: ((NSView) -> Void)?
    var onClickExitCode: ((NSView) -> Void)?

    static let height: CGFloat = 26

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(topLine)
        layer?.addSublayer(dot)
        dot.cornerRadius = 3.5
        left = (0..<4).map { _ in SegmentView() }
        right = (0..<2).map { _ in SegmentView() }
        left[0].onClick = { [weak self] v in self?.onClickProcess?(v) }
        left[1].onClick = { [weak self] v in self?.onClickDirectory?(v) }
        left[2].onClick = { [weak self] v in self?.onClickBranch?(v) }
        left[3].onClick = { [weak self] v in self?.onClickExitCode?(v) }
        (left + right).forEach { addSubview($0) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    func applyTheme(_ t: Theme, glass: Bool) {
        theme = t
        layer?.backgroundColor = t.chromeColor.withAlphaComponent(glass ? 0.7 : 1).cgColor
        topLine.backgroundColor = t.borderColor.cgColor
        (left + right).forEach { $0.theme = t }
        setRunning(running)
    }

    func update(process: String, running: Bool, directory: String?, branch: String?, cols: Int, rows: Int,
                exitCode: Int32? = nil) {
        setRunning(running)
        left[0].set(Segment(symbol: nil, text: process, mono: true))
        left[1].set(directory.map { Segment(symbol: "folder", text: $0) })
        left[2].set(branch.map { Segment(symbol: "arrow.triangle.branch", text: $0) })
        // Shown by a shell with bterm's integration, until the next command starts.
        left[3].set(exitCode.flatMap { $0 == 0 ? nil : Segment(symbol: "xmark.circle", text: "exit \($0)", mono: true, isError: true) })
        setAccessibilityElement(true)
        setAccessibilityLabel("Status: " + (left.compactMap { $0.segment?.text } + right.compactMap { $0.segment?.text }).joined(separator: ", "))
        right[0].set(Segment(symbol: nil, text: "\(cols) × \(rows)", mono: true))
        right[1].set(Segment(symbol: nil, text: "UTF-8"))
        needsLayout = true
    }

    private func setRunning(_ r: Bool) {
        let changed = r != running
        running = r
        dot.backgroundColor = (r ? theme.successColor : theme.mutedColor.withAlphaComponent(0.6)).cgColor
        if r && (changed || dot.animation(forKey: "pulse") == nil) {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1; a.toValue = 0.3
            a.duration = 0.9; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            dot.add(a, forKey: "pulse")
            // Halo ring that expands once when a command starts.
            if changed { ping() }
        } else if !r {
            dot.removeAnimation(forKey: "pulse")
        }
    }

    private func ping() {
        guard Motion.enabled else { return }
        let ring = CALayer()
        ring.frame = dot.frame
        ring.cornerRadius = dot.cornerRadius
        ring.borderWidth = 1
        ring.borderColor = theme.successColor.cgColor
        layer?.addSublayer(ring)
        let s = CABasicAnimation(keyPath: "transform.scale")
        s.fromValue = 1; s.toValue = 3
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = 0.9; o.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [s, o]
        g.duration = 0.7
        g.timingFunction = easeOutExpo
        g.isRemovedOnCompletion = false
        g.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(g, forKey: nil)
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        topLine.frame = NSRect(x: 0, y: 0, width: bounds.width, height: 1)
        dot.frame = NSRect(x: 14, y: (bounds.height - 7) / 2 + 0.5, width: 7, height: 7)
        CATransaction.commit()
        var x: CGFloat = 22
        for s in left where !s.isHidden {
            let w = s.fittingWidth
            s.frame = NSRect(x: x, y: 1, width: w, height: bounds.height - 1)
            x += w + 6
        }
        var rx = bounds.width - 14
        for s in right where !s.isHidden {
            let w = s.fittingWidth
            rx -= w
            s.frame = NSRect(x: rx, y: 1, width: w, height: bounds.height - 1)
            rx -= 14
        }
    }
}

/// Icon + label pair whose text cross-fades when it changes; interactive when `onClick` is set.
final class SegmentView: NSView {
    var theme = Settings.shared.theme { didSet { render() } }
    var onClick: ((SegmentView) -> Void)?
    private let bg = CALayer()
    private let label = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var hovering = false
    private var tracking: NSTrackingArea?
    var segment: StatusBarView.Segment?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bg.cornerRadius = 5
        layer?.addSublayer(bg)
        label.lineBreakMode = .byTruncatingHead
        addSubview(icon)
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { onClick == nil }

    func set(_ s: StatusBarView.Segment?) {
        isHidden = s == nil
        guard let s else { return }
        let changed = segment?.text != s.text && segment != nil
        segment = s
        if changed, Motion.enabled, let l = label.layer {
            let t = CATransition()
            t.type = .fade
            t.duration = 0.25
            l.add(t, forKey: "text")
        }
        render()
    }

    private func render() {
        guard let s = segment else { return }
        let activeHover = hovering && onClick != nil
        bg.backgroundColor = (activeHover ? theme.hoverColor : .clear).cgColor
        let tint = s.isError ? NSColor(hex: theme.ansi[9]) : nil
        label.font = s.mono ? NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
                            : NSFont.systemFont(ofSize: 11.5, weight: .regular)
        label.textColor = tint ?? (activeHover ? theme.fgColor : (s.mono ? theme.fgColor.withAlphaComponent(0.85) : theme.mutedColor))
        label.stringValue = s.text
        label.wantsLayer = true
        if let sym = s.symbol {
            icon.isHidden = false
            icon.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 10, weight: .medium))
            icon.contentTintColor = tint ?? (activeHover ? theme.fgColor : theme.mutedColor)
        } else {
            icon.isHidden = true
        }
        needsLayout = true
    }

    private var padX: CGFloat { onClick != nil ? 6 : 0 }

    var fittingWidth: CGFloat {
        let iconW: CGFloat = icon.isHidden ? 0 : 17
        return min(padX * 2 + iconW + ceil(label.intrinsicContentSize.width) + 4, 420)
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bg.frame = NSRect(x: 0, y: 3, width: bounds.width, height: max(0, bounds.height - 6))
        CATransaction.commit()
        let iconW: CGFloat = icon.isHidden ? 0 : 17
        icon.frame = NSRect(x: padX, y: (bounds.height - 14) / 2, width: 13, height: 14)
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: padX + iconW, y: (bounds.height - h) / 2, width: max(0, bounds.width - padX * 2 - iconW), height: h)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; render() }
    override func mouseExited(with event: NSEvent) { hovering = false; render() }
    override func mouseDown(with event: NSEvent) {
        if onClick == nil { super.mouseDown(with: event) }
    }
    override func mouseUp(with event: NSEvent) {
        guard let onClick else { return super.mouseUp(with: event) }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick(self) }
    }
}
