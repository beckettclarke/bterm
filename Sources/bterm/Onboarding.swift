import AppKit

/// The welcome card shown over the first terminal window on a new install: the logo, then the
/// few choices worth making before the first command (theme, text, cursor, window). Every
/// choice is the real setting, applied as it is picked, so the terminal behind changes with it.
final class Onboarding: NSView {
    enum Step: Int, CaseIterable {
        case welcome, theme, text, cursor, finish

        var title: String {
            switch self {
            case .welcome: return "Welcome to bterm"
            case .theme: return "Theme"
            case .text: return "Text"
            case .cursor: return "Cursor"
            case .finish: return "Finish Setup"
            }
        }
    }

    private static let doneKey = "onboarded"
    private static var current: Onboarding?

    /// True on the first launch of a new install: bterm has never stored a preference. Read it
    /// before anything writes to UserDefaults. `BTERM_WELCOME=1` forces it.
    static var isFirstLaunch: Bool {
        if ProcessInfo.processInfo.environment["BTERM_WELCOME"] == "1" { return true }
        guard let id = Bundle.main.bundleIdentifier else { return false }
        return UserDefaults.standard.persistentDomain(forName: id)?.isEmpty ?? true
    }

    static func present(in controller: TerminalWindowController) {
        guard current == nil else { return }
        let o = Onboarding(controller: controller)
        current = o
        o.present()
        // BTERM_WELCOME_STEP=2 opens on a later step (for screenshots).
        if let n = ProcessInfo.processInfo.environment["BTERM_WELCOME_STEP"].flatMap(Int.init),
           let step = Step(rawValue: n) {
            o.go(to: step, animated: false)
        }
    }

    static let cardSize = NSSize(width: 600, height: 436)
    static let footerHeight: CGFloat = 66

    private weak var controller: TerminalWindowController?
    private let scrim = Scrim()
    private let card = CardSurface(radius: 22, shadowRadius: 44, shadowY: 20)
    private var clip: FlippedView { card.content }
    private var footer: OnboardingFooter?
    private var page: NSView?
    private var step: Step = .welcome
    private var theme = Settings.shared.theme
    private var refreshers: [() -> Void] = []
    private var observer: NSObjectProtocol?
    private var closing = false
    private var tracking: NSTrackingArea?

    private init(controller: TerminalWindowController) {
        self.controller = controller
        super.init(frame: .zero)
        wantsLayer = true
        scrim.wantsLayer = true
        addSubview(scrim)

        addSubview(card)

        applyTheme()
        observer = NotificationCenter.default.addObserver(forName: .btermSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.settingsChanged()
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: presentation

    private func present() {
        guard let controller else { return }
        let host = controller.root
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        showPage(animated: false)
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(self)

        guard Motion.enabled else { return }
        scrim.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.3), forKey: nil)
        let scale = Motion.spring("transform", response: 0.45, damping: 0.86,
                                  from: Motion.scale(0.96, size: card.bounds.size), to: CATransform3DIdentity)
        card.layer?.add(scale, forKey: nil)
        card.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.25), forKey: nil)
    }

    private func next() {
        if let following = Step(rawValue: step.rawValue + 1) { go(to: following, animated: true) } else { finish() }
    }

    private func back() {
        if let previous = Step(rawValue: step.rawValue - 1), previous != .welcome { go(to: previous, animated: true) }
    }

    private func go(to target: Step, animated: Bool) {
        guard target != step else { return }
        let forward = target.rawValue > step.rawValue
        step = target
        showPage(animated: animated, forward: forward)
    }

    private func finish() {
        guard !closing else { return }
        closing = true
        if ProcessInfo.processInfo.environment["BTERM_WELCOME"] != "1" {
            UserDefaults.standard.set(true, forKey: Onboarding.doneKey)
        }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let done = { [weak self] in
            guard let self else { return }
            self.removeFromSuperview()
            if let c = self.controller { c.focus(c.focusedPane) }
            Onboarding.current = nil
        }
        guard Motion.enabled else { return done() }
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        for l in [scrim.layer, card.layer] {
            l?.opacity = 0
            l?.add(Motion.fade(from: 1, to: 0, duration: 0.22), forKey: nil)
        }
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        shrink.toValue = NSValue(caTransform3D: Motion.scale(0.97, size: card.bounds.size))
        shrink.duration = 0.22
        shrink.timingFunction = CAMediaTimingFunction(name: .easeIn)
        card.layer?.add(shrink, forKey: nil)
        CATransaction.commit()
    }

    // MARK: theme

    private func applyTheme() {
        theme = Settings.shared.theme
        appearance = theme.appearance
        scrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.35 : 0.18).cgColor
        card.apply(theme)
    }

    private func settingsChanged() {
        guard Settings.shared.theme.id != theme.id else { return refreshers.forEach { $0() } }
        if Motion.enabled {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.3
            clip.layer?.add(fade, forKey: "theme")
        }
        applyTheme()
        showPage(animated: false)
    }

    // MARK: layout

    override func layout() {
        super.layout()
        scrim.frame = bounds
        let s = Onboarding.cardSize
        card.frame = NSRect(x: ((bounds.width - s.width) / 2).rounded(), y: ((bounds.height - s.height) / 2).rounded(),
                            width: s.width, height: s.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: next()     // Return, Enter
        default: break          // Keep keys away from the shell behind.
        }
    }

    // MARK: pages

    private func showPage(animated: Bool, forward: Bool = true) {
        refreshers.removeAll()
        let size = Onboarding.cardSize
        let hasFooter = step != .welcome
        let pageHeight = size.height - (hasFooter ? Onboarding.footerHeight : 0)

        let v = build(step, size: NSSize(width: size.width, height: pageHeight))
        v.frame = NSRect(x: 0, y: 0, width: size.width, height: pageHeight)
        let old = page
        page = v
        clip.addSubview(v)

        // Footer: fades in after the welcome page, then updates in place.
        let wasShowingFooter = footer != nil
        if hasFooter {
            if !animated || footer == nil || !wasShowingFooter {
                footer?.removeFromSuperview()
                let f = OnboardingFooter(theme: theme, steps: Step.allCases.count - 1)
                f.onBack = { [weak self] in self?.back() }
                f.onNext = { [weak self] in self?.next() }
                f.frame = NSRect(x: 0, y: size.height - Onboarding.footerHeight, width: size.width, height: Onboarding.footerHeight)
                clip.addSubview(f)
                footer = f
                if animated && Motion.enabled { f.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.3), forKey: nil) }
            }
            footer?.update(index: step.rawValue - 1, last: step == Step.allCases.last, animated: animated)
        } else {
            footer?.removeFromSuperview()
            footer = nil
        }

        guard animated, Motion.enabled, let layer = v.layer else {
            old?.removeFromSuperview()
            return
        }
        let distance: CGFloat = forward ? 44 : -44
        let slideIn = Motion.spring("transform.translation.x", response: 0.42, damping: 0.88, from: distance, to: 0)
        slideIn.isAdditive = true
        layer.add(slideIn, forKey: nil)
        layer.add(Motion.fade(from: 0, to: 1, duration: 0.25), forKey: nil)
        if let old, let l = old.layer {
            CATransaction.begin()
            CATransaction.setCompletionBlock { old.removeFromSuperview() }
            l.opacity = 0
            let slideOut = Motion.spring("transform.translation.x", response: 0.42, damping: 0.88, from: 0, to: -distance)
            slideOut.isAdditive = true
            slideOut.fillMode = .forwards
            slideOut.isRemovedOnCompletion = false
            l.add(slideOut, forKey: nil)
            l.add(Motion.fade(from: 1, to: 0, duration: 0.2), forKey: nil)
            CATransaction.commit()
        }
    }

    private func build(_ step: Step, size: NSSize) -> NSView {
        if step == .welcome { return welcomePage(size: size) }
        let v = FlippedView(frame: NSRect(origin: .zero, size: size))
        v.wantsLayer = true
        let title = makeLabel(step.title, size: 24, weight: .semibold, color: theme.fgColor)
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: 32, y: 30, width: size.width - 64, height: th)
        v.addSubview(title)
        let content = NSRect(x: 32, y: 30 + th + 20, width: size.width - 64, height: size.height - 30 - th - 20)
        switch step {
        case .welcome: break
        case .theme: themeChoice(in: v, rect: content)
        case .text: textChoice(in: v, rect: content)
        case .cursor: cursorChoice(in: v, rect: content)
        case .finish: finishChoice(in: v, rect: content)
        }
        return v
    }

    private func welcomePage(size: NSSize) -> NSView {
        let v = FlippedView(frame: NSRect(origin: .zero, size: size))
        v.wantsLayer = true
        let logo = AnimatedLogo(size: 112)
        logo.frame = NSRect(x: (size.width - 112) / 2, y: 94, width: 112, height: 112)
        v.addSubview(logo)

        let title = makeLabel(Step.welcome.title, size: 30, weight: .semibold, color: theme.fgColor)
        title.alignment = .center
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: 0, y: logo.frame.maxY + 30, width: size.width, height: th)
        title.wantsLayer = true
        v.addSubview(title)

        let button = PillButton(title: "Get Started", key: "↩", fill: theme.accentColor, text: theme.accentColor.inkColor)
        button.onPress = { [weak self] in self?.next() }
        let bw = button.fittingWidth
        button.frame = NSRect(x: ((size.width - bw) / 2).rounded(), y: size.height - 40 - PillButton.height,
                              width: bw, height: PillButton.height)
        v.addSubview(button)

        if Motion.enabled {
            logo.play()
            Motion.rise(title.layer, delay: 0.65, distance: 10)
            Motion.rise(button.layer, delay: 0.85, distance: 8)
        }
        return v
    }

    private func themeChoice(in v: NSView, rect: NSRect) {
        let columns = 3, gap: CGFloat = 12
        let w = ((rect.width - gap * CGFloat(columns - 1)) / CGFloat(columns)).rounded(.down)
        let h: CGFloat = 132
        let all = Theme.all
        let rows = (all.count + columns - 1) / columns
        let totalH = CGFloat(rows) * h + CGFloat(max(0, rows - 1)) * gap
        let host: NSView
        if totalH > rect.height {
            let scroll = NSScrollView(frame: rect)
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.backgroundColor = .clear
            let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: rect.width, height: totalH))
            scroll.documentView = doc
            v.addSubview(scroll)
            host = doc
        } else {
            host = v
        }
        let ox = host === v ? rect.minX : 0
        let oy = host === v ? rect.minY : 0
        for (i, t) in all.enumerated() {
            let preview = MiniTerminal(theme: t)
            let tile = ChoiceTile(title: t.name, theme: theme, preview: preview,
                                  selected: t.id == Settings.shared.resolvedThemeID) {
                Settings.shared.previewThemeID = nil
                Settings.shared.pick(theme: t.id)
            }
            let col = CGFloat(i % columns), row = CGFloat(i / columns)
            tile.frame = NSRect(x: ox + col * (w + gap), y: oy + row * (h + gap), width: w, height: h)
            host.addSubview(tile)
        }
    }

    private func textChoice(in v: NSView, rect: NSRect) {
        let preview = FontPreview(theme: theme)
        preview.frame = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 150)
        refreshers.append { [weak preview] in preview?.needsDisplay = true }
        v.addSubview(preview)

        let fonts = fontPopUp()
        refreshers.append { [weak fonts] in fonts?.selectItem(withTitle: Settings.shared.displayFontName) }
        let size = SizeControl(theme: theme)
        refreshers.append { [weak size] in size?.refresh() }
        let group = OnboardingGroup(theme: theme, rows: [("Font", fonts), ("Size", size)])
        group.frame = NSRect(x: rect.minX, y: preview.frame.maxY + 18, width: rect.width, height: group.height)
        v.addSubview(group)
    }

    private func cursorChoice(in v: NSView, rect: NSRect) {
        let shapes = CursorShape.allCases, gap: CGFloat = 14
        let w = ((rect.width - gap * CGFloat(shapes.count - 1)) / CGFloat(shapes.count)).rounded(.down)
        var tiles: [(CursorShape, ChoiceTile, CursorPreview)] = []
        for (i, shape) in shapes.enumerated() {
            let preview = CursorPreview(theme: theme, shape: shape)
            let tile = ChoiceTile(title: shape.rawValue.capitalized, theme: theme, preview: preview,
                                  selected: shape == Settings.shared.cursor) {
                Settings.shared.cursor = shape
            }
            tile.frame = NSRect(x: rect.minX + CGFloat(i) * (w + gap), y: rect.minY, width: w, height: 172)
            preview.blinking = shape == Settings.shared.cursor
            v.addSubview(tile)
            tiles.append((shape, tile, preview))
        }
        refreshers.append {
            for (shape, tile, preview) in tiles {
                let on = shape == Settings.shared.cursor
                tile.selected = on
                preview.blinking = on
            }
        }
        let group = OnboardingGroup(theme: theme, rows: [("Smooth cursor movement", toggle(\.cursorGlide))])
        group.frame = NSRect(x: rect.minX, y: rect.minY + 172 + 18, width: rect.width, height: group.height)
        v.addSubview(group)
    }

    private func finishChoice(in v: NSView, rect: NSRect) {
        let settings = OnboardingGroup(theme: theme, rows: [
            ("Glass background", toggle(\.glass)),
            ("Restore previous session", toggle(\.restoreSession)),
        ])
        settings.frame = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: settings.height)
        v.addSubview(settings)

        let shortcuts: [(String, NSView)] = [
            ("New Tab", KeyChip("⌘T", color: theme.fgColor)),
            ("Split Pane", KeyChip("⌘D", color: theme.fgColor)),
            ("Command Palette", KeyChip("⌘P", color: theme.fgColor)),
            ("Settings", KeyChip("⌘,", color: theme.fgColor)),
        ]
        let keys = OnboardingGroup(theme: theme, title: "Shortcuts", rows: shortcuts, rowHeight: 36)
        keys.frame = NSRect(x: rect.minX, y: settings.frame.maxY + 18, width: rect.width, height: keys.height)
        v.addSubview(keys)
    }

    private func toggle(_ kp: ReferenceWritableKeyPath<Settings, Bool>) -> NSView {
        let sw = NSSwitch()
        sw.controlSize = .small
        sw.state = Settings.shared[keyPath: kp] ? .on : .off
        sw.onAction { c in Settings.shared[keyPath: kp] = (c as? NSSwitch)?.state == .on }
        refreshers.append { [weak sw] in sw?.state = Settings.shared[keyPath: kp] ? .on : .off }
        return sw
    }
}


/// Back, where you are, and Continue (↩).
private final class OnboardingFooter: FlippedView {
    var onBack: (() -> Void)?
    var onNext: (() -> Void)?
    private let back: PillButton
    private let next: PillButton
    private var dots: [CALayer] = []
    private let theme: Theme
    private var index = 0

    init(theme: Theme, steps: Int) {
        self.theme = theme
        back = PillButton(title: "Back", key: nil, fill: theme.fgColor.withAlphaComponent(0.1), text: theme.fgColor)
        next = PillButton(title: "Continue", key: "↩", fill: theme.accentColor, text: theme.accentColor.inkColor)
        super.init(frame: .zero)
        wantsLayer = true
        back.onPress = { [weak self] in self?.onBack?() }
        next.onPress = { [weak self] in self?.onNext?() }
        addSubview(back)
        addSubview(next)
        for _ in 0..<steps {
            let d = CALayer()
            d.cornerRadius = 3
            layer?.addSublayer(d)
            dots.append(d)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(index: Int, last: Bool, animated: Bool) {
        self.index = index
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.3)
        CATransaction.setAnimationTimingFunction(easeOutExpo)
        back.layer?.opacity = index > 0 ? 1 : 0
        back.isHidden = false
        next.title = last ? "Done" : "Continue"
        layoutDots()
        CATransaction.commit()
        needsLayout = true
    }

    private func layoutDots() {
        let widths = dots.indices.map { $0 == index ? CGFloat(18) : 6 }
        let total = widths.reduce(0, +) + CGFloat(dots.count - 1) * 6
        var x = ((bounds.width - total) / 2).rounded()
        for (i, d) in dots.enumerated() {
            let alpha: CGFloat = i == index ? 0.75 : (i < index ? 0.35 : 0.16)
            d.backgroundColor = theme.fgColor.withAlphaComponent(alpha).cgColor
            d.frame = CGRect(x: x, y: (bounds.height - 6) / 2, width: widths[i], height: 6)
            x += widths[i] + 6
        }
    }

    override func layout() {
        super.layout()
        let y = (bounds.height - PillButton.height) / 2
        back.frame = NSRect(x: 24, y: y, width: back.fittingWidth, height: PillButton.height)
        let w = next.fittingWidth
        next.frame = NSRect(x: bounds.width - 24 - w, y: y, width: w, height: PillButton.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutDots()
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let v = super.hitTest(point)
        return v === back && index == 0 ? nil : v
    }
}

/// Rows of title + control in a soft rounded box, with an optional heading above.
private final class OnboardingGroup: FlippedView {
    private let heading: NSTextField?
    private let box = FlippedView()
    private let rowHeight: CGFloat
    private var rows: [(NSTextField, NSView)] = []
    private var lines: [NSView] = []

    init(theme: Theme, title: String? = nil, rows: [(String, NSView)], rowHeight: CGFloat = 44) {
        heading = title.map { makeLabel($0, size: 12, weight: .semibold, color: theme.fgColor.withAlphaComponent(0.5)) }
        self.rowHeight = rowHeight
        super.init(frame: .zero)
        if let heading { addSubview(heading) }
        box.wantsLayer = true
        box.layer?.cornerRadius = 13
        box.layer?.cornerCurve = .continuous
        box.layer?.backgroundColor = theme.fgColor.withAlphaComponent(0.055).cgColor
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = theme.fgColor.withAlphaComponent(0.07).cgColor
        addSubview(box)
        for (i, (title, control)) in rows.enumerated() {
            if i > 0 {
                let line = NSView()
                line.wantsLayer = true
                line.layer?.backgroundColor = theme.fgColor.withAlphaComponent(0.07).cgColor
                box.addSubview(line)
                lines.append(line)
            }
            let l = makeLabel(title, size: 13, weight: .medium, color: theme.fgColor)
            box.addSubview(l)
            box.addSubview(control)
            self.rows.append((l, control))
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var headingHeight: CGFloat { heading == nil ? 0 : 15 + 7 }
    var height: CGFloat { headingHeight + CGFloat(rows.count) * rowHeight }

    override func layout() {
        super.layout()
        heading?.frame = NSRect(x: 6, y: 0, width: bounds.width - 12, height: 15)
        box.frame = NSRect(x: 0, y: headingHeight, width: bounds.width, height: bounds.height - headingHeight)
        for (i, (label, control)) in rows.enumerated() {
            let y = CGFloat(i) * rowHeight
            if i > 0 { lines[i - 1].frame = NSRect(x: 14, y: y, width: box.bounds.width - 14, height: 0.5) }
            var cs = control.fittingSize
            if cs.width < 1 { cs = control.frame.size }
            control.frame = NSRect(x: box.bounds.width - 14 - cs.width, y: y + (rowHeight - cs.height) / 2,
                                   width: cs.width, height: cs.height)
            let h = label.intrinsicContentSize.height
            label.frame = NSRect(x: 14, y: y + (rowHeight - h) / 2, width: control.frame.minX - 28, height: h)
        }
    }
}

/// A choice drawn as a picture with its name under it, ringed in the accent when picked.
private final class ChoiceTile: FlippedView {
    var selected: Bool { didSet { refresh(animated: true) } }
    private let theme: Theme
    private let preview: NSView
    private let label: NSTextField
    private let action: () -> Void
    private var hovering = false
    private var pressing = false
    private var tracking: NSTrackingArea?

    init(title: String, theme: Theme, preview: NSView, selected: Bool, action: @escaping () -> Void) {
        self.theme = theme
        self.preview = preview
        self.selected = selected
        self.action = action
        label = makeLabel(title, size: 13, weight: .medium, color: theme.fgColor)
        label.alignment = .center
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        preview.wantsLayer = true
        preview.layer?.cornerRadius = 9
        preview.layer?.cornerCurve = .continuous
        preview.layer?.masksToBounds = true
        addSubview(preview)
        addSubview(label)
        refresh(animated: false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var mouseDownCanMoveWindow: Bool { false }

    private func refresh(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.2)
        let fill: CGFloat = selected ? 0.08 : (pressing ? 0.09 : (hovering ? 0.06 : 0.035))
        layer?.backgroundColor = theme.fgColor.withAlphaComponent(fill).cgColor
        layer?.borderWidth = selected ? 2 : 0.5
        layer?.borderColor = selected ? theme.accentColor.cgColor : theme.fgColor.withAlphaComponent(0.08).cgColor
        CATransaction.commit()
        label.font = .systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
        label.textColor = theme.fgColor.withAlphaComponent(selected ? 0.95 : 0.65)
    }

    override func layout() {
        super.layout()
        let lh = label.intrinsicContentSize.height
        preview.frame = NSRect(x: 8, y: 8, width: bounds.width - 16, height: bounds.height - 8 - 10 - lh - 10)
        label.frame = NSRect(x: 8, y: preview.frame.maxY + 9, width: bounds.width - 16, height: lh)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh(animated: true) }
    override func mouseExited(with event: NSEvent) { hovering = false; refresh(animated: true) }
    override func mouseDown(with event: NSEvent) { pressing = true; refresh(animated: true) }
    override func mouseUp(with event: NSEvent) {
        pressing = false
        refresh(animated: true)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
    }
}

/// A terminal window in miniature, drawn in a theme's own colors.
private final class MiniTerminal: FlippedView {
    private let theme: Theme

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds
        theme.bgColor.setFill()
        r.fill()
        theme.chromeColor.setFill()
        NSRect(x: 0, y: 0, width: r.width, height: 18).fill()
        theme.borderColor.setFill()
        NSRect(x: 0, y: 18, width: r.width, height: 1).fill()
        for (i, hex) in [0xff5f57, 0xfebc2e, 0x28c840].enumerated() {
            NSColor(hex: UInt32(hex)).setFill()
            NSBezierPath(ovalIn: NSRect(x: 9 + CGFloat(i) * 10, y: 6, width: 6, height: 6)).fill()
        }
        theme.accentColor.setFill()
        NSRect(x: 46, y: 16, width: 24, height: 2).fill()

        func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 5), xRadius: 2.5, yRadius: 2.5).fill()
        }
        let a = { (i: Int) in NSColor(hex: self.theme.ansi[i]) }
        let fg = theme.fgColor
        bar(11, 29, 28, a(4)); bar(43, 29, 10, a(2)); bar(57, 29, 44, fg)
        bar(11, 41, 18, a(3)); bar(33, 41, 60, fg.withAlphaComponent(0.7))
        bar(11, 53, 18, a(1)); bar(33, 53, 42, fg.withAlphaComponent(0.7))
        bar(11, 65, 28, a(4)); bar(43, 65, 10, a(2))
        NSColor(hex: theme.cursor).setFill()
        NSRect(x: 57, y: 63, width: 2, height: 9).fill()
    }
}

/// A prompt with the cursor drawn in one shape; it blinks while that shape is the one picked.
private final class CursorPreview: FlippedView {
    var blinking = false { didSet { if blinking != oldValue { updateBlink() } } }
    private let theme: Theme
    private let shape: CursorShape
    private let cursor = CALayer()
    private let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    init(theme: Theme, shape: CursorShape) {
        self.theme = theme
        self.shape = shape
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = theme.bgColor.cgColor
        cursor.backgroundColor = NSColor(hex: theme.cursor).cgColor
        layer?.addSublayer(cursor)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var lineHeight: CGFloat { ceil(font.ascender - font.descender + font.leading) + 4 }
    private var cellWidth: CGFloat { ("M" as NSString).size(withAttributes: [.font: font]).width }

    override func draw(_ dirtyRect: NSRect) {
        let c = { (i: Int) in NSColor(hex: self.theme.ansi[i]) }
        let lines: [[(String, NSColor)]] = [
            [("~", c(4)), (" ❯ ", c(2)), ("ls", theme.fgColor)],
            [("README.md  src", theme.mutedColor)],
            [("~", c(4)), (" ❯ ", c(2))],
        ]
        for (i, line) in lines.enumerated() {
            let s = NSMutableAttributedString()
            for (text, color) in line {
                s.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
            }
            s.draw(at: NSPoint(x: 14, y: 14 + CGFloat(i) * lineHeight))
        }
    }

    override func layout() {
        super.layout()
        let x = 14 + cellWidth * 4, y = 14 + lineHeight * 2
        let h = ceil(font.ascender - font.descender) + 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        switch shape {
        case .bar: cursor.frame = CGRect(x: x, y: y, width: 2, height: h)
        case .block: cursor.frame = CGRect(x: x, y: y, width: ceil(cellWidth), height: h)
        case .underline: cursor.frame = CGRect(x: x, y: y + h - 2, width: ceil(cellWidth), height: 2)
        }
        CATransaction.commit()
    }

    private func updateBlink() {
        cursor.removeAnimation(forKey: "blink")
        guard blinking, Motion.enabled else { return }
        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [1, 0, 1]
        blink.keyTimes = [0, 0.5, 1]
        blink.calculationMode = .discrete
        blink.duration = 1.1
        blink.repeatCount = .infinity
        cursor.add(blink, forKey: "blink")
    }
}

/// The app icon, built up: the tile springs in, the prompt's chevron is traced, the cursor
/// lands and blinks, then a light passes over it. Geometry follows scripts/make-icon.swift.
private final class AnimatedLogo: FlippedView {
    private let side: CGFloat
    private let body = CALayer()
    private let tile = CALayer()
    private let chevron = CAShapeLayer()
    private let cursor = CALayer()
    private let sheen = CAGradientLayer()

    init(size: CGFloat) {
        side = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let s = size / 824
        let radius = 185 * s

        body.frame = bounds
        body.shadowColor = NSColor.black.cgColor
        body.shadowOpacity = 0.35
        body.shadowRadius = 22
        body.shadowOffset = CGSize(width: 0, height: -10)
        body.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer?.addSublayer(body)

        tile.frame = bounds
        tile.cornerRadius = radius
        tile.cornerCurve = .continuous
        tile.masksToBounds = true
        tile.borderWidth = 1
        tile.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        body.addSublayer(tile)

        let base = CAGradientLayer()
        base.frame = bounds
        base.colors = [NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1).cgColor,
                       NSColor(srgbRed: 0.02, green: 0.02, blue: 0.02, alpha: 1).cgColor]
        tile.addSublayer(base)

        let green = NSColor(srgbRed: 0.24, green: 0.81, blue: 0.56, alpha: 1)
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = bounds
        glow.colors = [green.withAlphaComponent(0.28).cgColor, green.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 230.0 / 824, y: 164.0 / 824)
        glow.endPoint = CGPoint(x: (230.0 + 520) / 824, y: (164.0 + 520) / 824)
        tile.addSublayer(glow)

        let path = CGMutablePath()
        path.move(to: CGPoint(x: 190 * s, y: 274 * s))
        path.addLine(to: CGPoint(x: 350 * s, y: 412 * s))
        path.addLine(to: CGPoint(x: 190 * s, y: 550 * s))
        chevron.path = path
        chevron.fillColor = nil
        chevron.strokeColor = NSColor.white.cgColor
        chevron.lineWidth = 58 * s
        chevron.lineCap = .round
        chevron.lineJoin = .round
        tile.addSublayer(chevron)

        cursor.frame = CGRect(x: 420 * s, y: 516 * s, width: 220 * s, height: 56 * s)
        cursor.cornerRadius = 14 * s
        cursor.backgroundColor = green.cgColor
        tile.addSublayer(cursor)

        sheen.colors = [NSColor.white.withAlphaComponent(0).cgColor, NSColor.white.withAlphaComponent(0.13).cgColor,
                        NSColor.white.withAlphaComponent(0).cgColor]
        sheen.startPoint = CGPoint(x: 0, y: 0.5)
        sheen.endPoint = CGPoint(x: 1, y: 0.5)
        sheen.bounds = CGRect(x: 0, y: 0, width: size * 0.5, height: size * 1.6)
        sheen.position = CGPoint(x: -size, y: size / 2)
        sheen.setAffineTransform(CGAffineTransform(rotationAngle: 18 * .pi / 180))
        sheen.compositingFilter = "plusL"
        tile.addSublayer(sheen)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func play() {
        let now = CACurrentMediaTime()
        body.position = CGPoint(x: side / 2, y: side / 2)
        let tileIn = Motion.spring("transform.scale", response: 0.55, damping: 0.7, from: 0.82, to: 1)
        body.add(tileIn, forKey: nil)
        body.add(Motion.fade(from: 0, to: 1, duration: 0.3), forKey: nil)

        let trace = CABasicAnimation(keyPath: "strokeEnd")
        trace.fromValue = 0
        trace.toValue = 1
        trace.duration = 0.7
        trace.beginTime = now + 0.16
        trace.fillMode = .backwards
        trace.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        chevron.add(trace, forKey: nil)

        let blink = CAKeyframeAnimation(keyPath: "opacity")
        blink.values = [0, 1, 0, 1, 0, 1]
        blink.keyTimes = [0, 0.01, 0.25, 0.5, 0.75, 1]
        blink.calculationMode = .discrete
        blink.duration = 1.4
        blink.beginTime = now + 0.85
        blink.fillMode = .backwards
        cursor.add(blink, forKey: nil)

        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = -side * 0.4
        sweep.toValue = side * 1.4
        sweep.duration = 0.9
        sweep.beginTime = now + 1.2
        sweep.fillMode = .backwards
        sweep.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sheen.add(sweep, forKey: nil)
    }
}
