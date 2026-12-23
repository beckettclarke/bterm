import AppKit

enum TabState: Equatable { case idle, running, activity }

struct TabInfo: Equatable {
    let id: UUID
    var title: String
    var state: TabState
}

let easeOutExpo = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)

func animate(_ duration: TimeInterval = 0.28, _ changes: () -> Void, completion: (() -> Void)? = nil) {
    // With Reduce Motion on, everything lands where it was going without the trip.
    guard Motion.enabled else { changes(); completion?(); return }
    NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = duration
        ctx.timingFunction = easeOutExpo
        ctx.allowsImplicitAnimation = true
        changes()
    }, completionHandler: completion)
}

/// A single tab, built from layers so hover, state and position changes animate for free.
final class TabItemView: NSView, NSTextFieldDelegate {
    let id: UUID
    var info: TabInfo { didSet { refresh() } }
    var selected = false { didSet { refresh() } }
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onDrag: ((NSEvent, CGFloat) -> Void)?
    var onDragEnd: (() -> Void)?
    /// Rename finished: the new name, or nil when cancelled.
    var onRename: ((String?) -> Void)?
    var onMenu: (() -> NSMenu?)?

    private let pill = CALayer()
    private let dot = CALayer()
    private let label = CATextLayer()
    private let closeBg = CALayer()
    private let closeX = CAShapeLayer()
    private var hovering = false
    private var closeHover = false
    private var tracking: NSTrackingArea?
    private var dragStart: NSPoint?
    private var renameField: NSTextField?
    var dragging = false { didSet { if dragging != oldValue { refresh() } } }
    private var theme = Settings.shared.theme

    static let font = NSFont.systemFont(ofSize: 12.5, weight: .medium)

    init(info: TabInfo) {
        id = info.id
        self.info = info
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for l in [pill, dot, label, closeBg, closeX] as [CALayer] { layer?.addSublayer(l) }
        pill.cornerRadius = 7
        dot.cornerRadius = 3
        closeBg.cornerRadius = 4
        label.font = TabItemView.font
        label.fontSize = TabItemView.font.pointSize
        label.truncationMode = .end
        label.alignmentMode = .left
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        closeX.lineWidth = 1.4
        closeX.lineCap = .round
        closeX.fillColor = nil
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var mouseDownCanMoveWindow: Bool { false }

    static func idealWidth(for title: String) -> CGFloat {
        let w = (title as NSString).size(withAttributes: [.font: font]).width
        return min(max(ceil(w) + 58, 104), 220)
    }

    func applyTheme(_ t: Theme) {
        theme = t
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let s = window?.backingScaleFactor ?? 2
        for l in [pill, dot, label, closeBg, closeX] as [CALayer] { l.contentsScale = s }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let h = bounds.height
        pill.frame = bounds.insetBy(dx: 2, dy: 0)
        dot.frame = NSRect(x: 14, y: (h - 6) / 2, width: 6, height: 6)
        let textH = ceil(TabItemView.font.ascender - TabItemView.font.descender) + 1
        label.frame = NSRect(x: 28, y: (h - textH) / 2 - 1, width: max(0, bounds.width - 28 - 30), height: textH)
        closeBg.frame = closeRect
        if let renameField {
            let fh = renameField.intrinsicContentSize.height
            renameField.frame = NSRect(x: 24, y: (h - fh) / 2, width: max(0, bounds.width - 24 - 8), height: fh)
        }
        let c = closeRect.insetBy(dx: 5.5, dy: 5.5)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: c.minX, y: c.minY)); p.addLine(to: CGPoint(x: c.maxX, y: c.maxY))
        p.move(to: CGPoint(x: c.minX, y: c.maxY)); p.addLine(to: CGPoint(x: c.maxX, y: c.minY))
        closeX.path = p
        CATransaction.commit()
    }

    private var closeRect: NSRect {
        NSRect(x: bounds.width - 26, y: (bounds.height - 18) / 2, width: 18, height: 18)
    }

    private func refresh() {
        let fg = selected || hovering ? theme.fgColor : theme.mutedColor
        let renaming = renameField != nil
        label.string = info.title
        setAccessibilityLabel(selected ? "\(info.title), selected tab" : info.title)
        label.foregroundColor = fg.cgColor
        label.opacity = renaming ? 0 : 1
        pill.backgroundColor = (hovering || dragging || renaming ? theme.hoverColor : .clear).cgColor
        pill.borderColor = theme.accentColor.cgColor
        pill.borderWidth = renaming ? 1 : 0
        let showClose = (hovering || selected) && !renaming
        closeX.strokeColor = (closeHover ? theme.fgColor : theme.mutedColor).cgColor
        closeX.opacity = showClose ? 1 : 0
        closeBg.backgroundColor = (closeHover ? theme.borderColor : .clear).cgColor

        switch info.state {
        case .idle:
            dot.backgroundColor = theme.mutedColor.withAlphaComponent(selected ? 0.9 : 0.5).cgColor
            dot.removeAnimation(forKey: "pulse")
        case .running:
            dot.backgroundColor = theme.successColor.cgColor
            if dot.animation(forKey: "pulse") == nil {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 1
                a.toValue = 0.35
                a.duration = 0.9
                a.autoreverses = true
                a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                dot.add(a, forKey: "pulse")
            }
        case .activity:
            dot.backgroundColor = NSColor(hex: theme.ansi[12]).cgColor
            dot.removeAnimation(forKey: "pulse")
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovering = false; closeHover = false; refresh() }
    override func mouseMoved(with event: NSEvent) {
        let inside = closeRect.contains(convert(event.locationInWindow, from: nil))
        if inside != closeHover { closeHover = inside; refresh() }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if closeRect.contains(p) && (hovering || selected) && renameField == nil {
            onClose?()
            return
        }
        if event.clickCount == 1 { onSelect?() }
        if event.clickCount == 2 {
            beginRename()
            return
        }
        dragStart = event.locationInWindow
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        let dx = event.locationInWindow.x - start.x
        if !dragging && hypot(dx, event.locationInWindow.y - start.y) < 4 { return }
        dragging = true
        onDrag?(event, dx)
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { dragging = false; onDragEnd?() }
        dragStart = nil
    }

    /// Ends a drag whose mouse-up will never arrive here (the tab was torn off into its own window).
    func cancelDrag() {
        dragging = false
        dragStart = nil
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2 { onClose?() }   // middle-click closes
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    // MARK: rename

    /// Swaps the label for an inline text field. Return commits, Escape cancels, and an empty name
    /// goes back to the automatic title.
    func beginRename() {
        guard renameField == nil, let window else { return }
        let field = NSTextField(string: info.title)
        field.font = TabItemView.font
        field.textColor = theme.fgColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.delegate = self
        renameField = field
        addSubview(field)
        needsLayout = true
        layoutSubtreeIfNeeded()
        refresh()
        window.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private func endRename(commit: Bool) {
        guard let field = renameField else { return }
        renameField = nil
        let name = field.stringValue
        field.removeFromSuperview()
        refresh()
        onRename?(commit ? name : nil)
    }

    func controlTextDidEndEditing(_ obj: Notification) { endRename(commit: true) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        guard sel == #selector(cancelOperation(_:)) else { return false }
        endRename(commit: false)
        return true
    }
}

/// Small icon button used in the chrome (new tab, etc).
final class ChromeButton: NSView {
    var onClick: (() -> Void)?
    private let bg = CALayer()
    private let icon = CALayer()
    private var symbol: String
    private var hovering = false
    private var theme = Settings.shared.theme
    private var tracking: NSTrackingArea?

    init(symbol: String, label: String) {
        self.symbol = symbol
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
        wantsLayer = true
        bg.cornerRadius = 7
        layer?.addSublayer(bg)
        layer?.addSublayer(icon)
        icon.contentsGravity = .center
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var mouseDownCanMoveWindow: Bool { false }

    func applyTheme(_ t: Theme) { theme = t; refresh() }

    private func refresh() {
        bg.backgroundColor = (hovering ? theme.hoverColor : .clear).cgColor
        let cfg = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [hovering ? theme.fgColor : theme.mutedColor]))
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        icon.contents = img
        icon.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func viewDidChangeBackingProperties() { refresh() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bg.frame = bounds
        icon.frame = bounds
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return true
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; refresh() }
    override func mouseExited(with event: NSEvent) { hovering = false; refresh() }
    override func mouseDown(with event: NSEvent) {
        bg.opacity = 0.6
    }
    override func mouseUp(with event: NSEvent) {
        bg.opacity = 1
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }
}

/// Vercel-style search trigger: "Search commands…  ⌘P".
final class PaletteTrigger: NSView {
    var onClick: (() -> Void)?
    private var theme = Settings.shared.theme
    private var hovering = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func applyTheme(_ t: Theme) { theme = t; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Search commands")
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7)
        (hovering ? theme.hoverColor : theme.bgColor).setFill()
        path.fill()
        theme.borderColor.setStroke()
        path.lineWidth = 1
        path.stroke()

        let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            .applying(.init(paletteColors: [theme.mutedColor]))
        if let img = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(cfg) {
            img.draw(in: NSRect(x: 10, y: (bounds.height - img.size.height) / 2,
                                width: img.size.width, height: img.size.height))
        }
        let text = NSAttributedString(string: "Commands", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .regular),
            .foregroundColor: hovering ? theme.fgColor : theme.mutedColor])
        let ts = text.size()
        text.draw(at: NSPoint(x: 28, y: (bounds.height - ts.height) / 2))
        let kbd = Shortcut.palette.label
        if !kbd.isEmpty { drawKbd(kbd, rightEdge: bounds.width - 6, theme: theme, in: bounds) }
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
    override func mouseDown(with event: NSEvent) {}   // don't pass it on to the bar's window drag
    override func mouseUp(with event: NSEvent) { onClick?() }
}

/// Draws a keyboard shortcut chip right-aligned at `rightEdge`, vertically centered; returns its width.
@discardableResult
func drawKbd(_ keys: String, rightEdge: CGFloat, theme: Theme, in rect: NSRect, y: CGFloat? = nil) -> CGFloat {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10.5, weight: .medium),
        .foregroundColor: theme.mutedColor]
    let s = NSAttributedString(string: keys, attributes: attrs)
    let size = s.size()
    let w = ceil(size.width) + 10, h: CGFloat = 18
    let chip = NSRect(x: rightEdge - w, y: y ?? (rect.midY - h / 2), width: w, height: h)
    let p = NSBezierPath(roundedRect: chip.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
    theme.hoverColor.setFill()
    p.fill()
    theme.borderColor.setStroke()
    p.lineWidth = 1
    p.stroke()
    s.draw(at: NSPoint(x: chip.minX + 5, y: chip.midY - size.height / 2))
    return w
}

/// The window's top bar: traffic-light gutter, tabs with a sliding indicator, new-tab and palette buttons.
///
/// It's an NSControl so the window server leaves its mouse-downs to the app. The bar sits under the
/// transparent titlebar, where the server drags the window itself unless a control is there, using a
/// region AppKit doesn't refresh as tabs come and go. Empty space starts the window drag in mouseDown.
final class TabBarView: NSControl {
    var onSelect: ((UUID) -> Void)?
    var onClose: ((UUID) -> Void)?
    var onNew: (() -> Void)?
    var onPalette: (() -> Void)?
    var onReorder: (([UUID]) -> Void)?
    /// A tab was dragged out of the bar; the CGFloat is the cursor's x offset within the tab.
    var onTearOff: ((UUID, CGFloat) -> Void)?
    var onRename: ((UUID, String?) -> Void)?
    /// The right-click menu for a tab.
    var menuForTab: ((UUID) -> NSMenu?)?

    var leadingInset: CGFloat = 84 { didSet { needsLayout = true } }
    private(set) var items: [TabItemView] = []
    private var selectedID: UUID?
    private let indicator = CALayer()
    private let bottomLine = CALayer()
    private let addButton = ChromeButton(symbol: "plus", label: "New Tab")
    /// Lists the tabs that don't fit on the bar.
    private let overflowButton = ChromeButton(symbol: "chevron.down", label: "More tabs")
    private let trigger = PaletteTrigger()
    private var theme = Settings.shared.theme
    private var dragOrigin: CGFloat = 0
    private var dragItem: TabItemView?
    /// A tab from another window hovering over this bar, not yet part of `tabs`.
    private var preview: TabItemView?

    /// Which tabs are on the bar and where, decided once per layout pass.
    private struct Plan {
        var visible: [TabItemView] = []
        var frames: [NSRect] = []
        /// Some tabs are in the overflow menu instead.
        var overflow = false

        func frame(for item: TabItemView) -> NSRect? {
            guard let i = visible.firstIndex(where: { $0 === item }) else { return nil }
            return frames[i]
        }
    }
    private var plan = Plan()

    static let height: CGFloat = 40
    /// How far past the bar's top or bottom edge a tab must be dragged to tear off.
    static let tearDistance: CGFloat = 24
    /// The narrowest a tab's title may be squeezed: a dot, a few letters and room for the close button.
    static let minTabWidth: CGFloat = 88
    static let overflowWidth: CGFloat = 28

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(bottomLine)
        addSubview(addButton)
        addSubview(overflowButton)
        addSubview(trigger)
        layer?.addSublayer(indicator)
        indicator.cornerRadius = 1
        indicator.zPosition = 10
        addButton.onClick = { [weak self] in self?.onNew?() }
        overflowButton.onClick = { [weak self] in self?.showOverflow() }
        trigger.onClick = { [weak self] in self?.onPalette?() }
        updateShortcutLabels()
        overflowButton.toolTip = "More tabs"
    }

    private func updateShortcutLabels() {
        let key = Shortcut.newTab.label
        addButton.toolTip = key.isEmpty ? "New Tab" : "New Tab (\(key))"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    func applyTheme(_ t: Theme, glass: Bool) {
        theme = t
        layer?.backgroundColor = t.chromeColor.withAlphaComponent(glass ? 0.7 : 1).cgColor
        bottomLine.backgroundColor = t.borderColor.cgColor
        indicator.backgroundColor = t.accentColor.cgColor
        items.forEach { $0.applyTheme(t) }
        addButton.applyTheme(t)
        overflowButton.applyTheme(t)
        trigger.applyTheme(t)
        updateShortcutLabels()
    }

    func update(tabs: [TabInfo], selected: UUID?, animated: Bool) {
        let ids = Set(tabs.map(\.id))
        // Removed tabs collapse and fade.
        for item in items where !ids.contains(item.id) && item !== preview {
            animate(0.2, {
                item.animator().alphaValue = 0
                var f = item.frame
                f.size.width = 0
                item.animator().frame = f
            }, completion: { item.removeFromSuperview() })
        }
        var next: [TabItemView] = []
        for info in tabs {
            if let existing = items.first(where: { $0.id == info.id }) {
                if existing.info != info { existing.info = info }
                next.append(existing)
            } else {
                let item = makeItem(info)
                if animated {
                    // Grow in from the position where it will land.
                    item.alphaValue = 0
                    item.frame = NSRect(x: insertionX(for: info.id, in: tabs), y: 6, width: 0, height: TabBarView.height - 12)
                }
                next.append(item)
            }
        }
        if let preview, let i = items.firstIndex(of: preview) { next.insert(preview, at: min(i, next.count)) }
        items = next
        selectedID = selected
        for item in items { item.selected = item.id == selected }
        relayout(animated: animated)
    }

    private func makeItem(_ info: TabInfo) -> TabItemView {
        let item = TabItemView(info: info)
        item.applyTheme(theme)
        item.onSelect = { [weak self] in self?.onSelect?(info.id) }
        item.onClose = { [weak self] in self?.onClose?(info.id) }
        item.onDrag = { [weak self, weak item] e, dx in if let item { self?.drag(item, event: e, dx: dx) } }
        item.onDragEnd = { [weak self] in self?.endDrag() }
        item.onRename = { [weak self] name in self?.onRename?(info.id, name) }
        item.onMenu = { [weak self] in self?.menuForTab?(info.id) }
        addSubview(item, positioned: .below, relativeTo: addButton)
        return item
    }

    private func insertionX(for id: UUID, in tabs: [TabInfo]) -> CGFloat {
        guard let i = tabs.firstIndex(where: { $0.id == id }), i > 0,
              let prev = items.first(where: { $0.id == tabs[i - 1].id }) else { return leadingInset }
        return prev.frame.maxX
    }

    /// Shrinks titles to fit; once even the minimum widths overflow, keeps a window of tabs around
    /// the selected (or dragged) one and lists the rest in the overflow menu.
    private func makePlan() -> Plan {
        let available = max(0, bounds.width - leadingInset - 36 - 160)
        let ideals = items.map { TabItemView.idealWidth(for: $0.info.title) }
        let total = ideals.reduce(0, +)
        var p = Plan()
        if total <= available {
            p.visible = items
            p.frames = frames(widths: ideals)
            return p
        }
        let squeezed = ideals.map { max(TabBarView.minTabWidth, floor($0 * available / total)) }
        if squeezed.reduce(0, +) <= available {
            p.visible = items
            p.frames = frames(widths: squeezed)
            return p
        }
        p.overflow = true
        let room = max(TabBarView.minTabWidth, available - TabBarView.overflowWidth)
        let fit = max(1, min(items.count, Int(room / TabBarView.minTabWidth)))
        let selected = selectedID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        let anchor = dragItem.flatMap { d in items.firstIndex { $0 === d } } ?? selected
        let start = min(max(0, anchor - fit / 2), items.count - fit)
        p.visible = Array(items[start..<(start + fit)])
        p.frames = frames(widths: p.visible.map { _ in floor(room / CGFloat(fit)) })
        return p
    }

    private func frames(widths: [CGFloat]) -> [NSRect] {
        var x = leadingInset
        return widths.map { w in
            defer { x += w }
            return NSRect(x: x, y: 6, width: w, height: TabBarView.height - 12)
        }
    }

    func relayout(animated: Bool) {
        plan = makePlan()
        let addX = (plan.frames.last?.maxX ?? leadingInset) + 4
        let change = {
            for item in self.items {
                let f = self.plan.frame(for: item)
                item.isHidden = f == nil && item !== self.dragItem
                guard let f, item !== self.dragItem else { continue }
                (animated ? item.animator() : item).frame = f
                if animated { item.animator().alphaValue = 1 } else { item.alphaValue = 1 }
            }
            self.overflowButton.isHidden = !self.plan.overflow
            self.overflowButton.frame = NSRect(x: addX, y: 8, width: 24, height: 24)
            let buttonX = addX + (self.plan.overflow ? TabBarView.overflowWidth : 0)
            (animated ? self.addButton.animator() : self.addButton).frame =
                NSRect(x: buttonX, y: 8, width: 24, height: 24)
        }
        if animated { animate(0.3, change) } else { change() }
        moveIndicator(animated: animated)
    }

    private func moveIndicator(animated: Bool) {
        guard let sel = items.firstIndex(where: { $0.id == selectedID }) else {
            indicator.opacity = 0
            return
        }
        let f = dragItem?.id == selectedID ? items[sel].frame : (plan.frame(for: items[sel]) ?? items[sel].frame)
        let target = NSRect(x: f.minX + 12, y: TabBarView.height - 2, width: max(0, f.width - 24), height: 2)
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.38)
            CATransaction.setAnimationTimingFunction(easeOutExpo)
        } else {
            CATransaction.setDisableActions(true)
        }
        indicator.frame = target
        indicator.opacity = 1
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        bottomLine.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        CATransaction.commit()
        trigger.frame = NSRect(x: bounds.width - 152, y: 8, width: 140, height: 24)
        relayout(animated: false)
    }

    func beginRename(id: UUID) {
        items.first { $0.id == id }?.beginRename()
    }

    /// Menu of the tabs that don't fit on the bar; choosing one selects it (and brings it into view).
    private func showOverflow() {
        let hidden = items.filter { $0.isHidden }
        guard !hidden.isEmpty else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in hidden {
            let entry = ActionMenuItem(item.info.title, symbol: nil) { [weak self] in self?.onSelect?(item.id) }
            entry.state = item.id == selectedID ? .on : .off
            menu.addItem(entry)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: overflowButton)
    }

    // MARK: drag to reorder

    private func drag(_ item: TabItemView, event: NSEvent, dx: CGFloat) {
        let p = convert(event.locationInWindow, from: nil)
        let fullScreen = window?.styleMask.contains(.fullScreen) ?? false
        // The only tab drags its whole window (unless full screen); any tab dragged clear of the bar tears off.
        if (items.count == 1 && !fullScreen) || p.y < -TabBarView.tearDistance || p.y > bounds.height + TabBarView.tearDistance {
            let grabX = p.x - dx - (dragItem == nil ? item.frame.minX : dragOrigin)
            // The window drag that follows swallows the mouse-up, so finish this drag now.
            item.cancelDrag()
            dragItem?.layer?.zPosition = 0
            dragItem = nil
            relayout(animated: true)
            onTearOff?(item.id, grabX)
            return
        }
        move(item, dx: dx)
    }

    private func move(_ item: TabItemView, dx: CGFloat) {
        if dragItem == nil {
            dragItem = item
            dragOrigin = item.frame.minX
            item.layer?.zPosition = 5
        }
        var f = item.frame
        f.origin.x = max(leadingInset, dragOrigin + dx)
        item.frame = f
        moveIndicator(animated: false)
        // Swap with neighbours once the dragged tab's center crosses theirs.
        guard let i = items.firstIndex(where: { $0 === item }) else { return }
        if i + 1 < items.count, let next = plan.frame(for: items[i + 1]), f.maxX > next.midX {
            items.swapAt(i, i + 1)
            relayout(animated: true)
        } else if i > 0, let prev = plan.frame(for: items[i - 1]), f.minX < prev.midX {
            items.swapAt(i, i - 1)
            relayout(animated: true)
        }
    }

    private func endDrag() {
        dragItem?.layer?.zPosition = 0
        dragItem = nil
        relayout(animated: true)
        onReorder?(items.map(\.id))
    }

    // MARK: tabs dragged in from another window

    /// Shows (or moves) a placeholder for a tab dragged over this bar from another window.
    /// `screenX` is the cursor position; `grabX` the cursor's offset within the tab.
    func showDropPreview(_ info: TabInfo, screenX: CGFloat, grabX: CGFloat) {
        guard let window else { return }
        let x = convert(window.convertPoint(fromScreen: NSPoint(x: screenX, y: 0)), from: nil).x
        if preview == nil {
            let item = makeItem(info)
            item.dragging = true
            item.layer?.zPosition = 5
            let w = TabItemView.idealWidth(for: info.title)
            item.frame = NSRect(x: max(leadingInset, x - grabX), y: 6, width: w, height: TabBarView.height - 12)
            item.alphaValue = 0
            animate(0.16) { item.animator().alphaValue = 1 }
            items.insert(item, at: items.filter { $0.frame.midX < x }.count)
            preview = item
            dragItem = item
            dragOrigin = 0
            relayout(animated: true)
        }
        if let preview { move(preview, dx: x - grabX) }
    }

    /// Removes the placeholder. With `keep`, it stays in place to become the adopted tab's item and its index is returned.
    @discardableResult
    func endDropPreview(keep: Bool) -> Int? {
        guard let item = preview else { return nil }
        preview = nil
        dragItem = nil
        item.layer?.zPosition = 0
        item.dragging = false
        let index = items.firstIndex(of: item)
        if !keep {
            items.removeAll { $0 === item }
            animate(0.16, { item.animator().alphaValue = 0 }, completion: { item.removeFromSuperview() })
            relayout(animated: true)
        }
        return index
    }

    // MARK: window dragging on empty space

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            if action == "Minimize" { window?.performMiniaturize(nil) }
            else if action != "None" { window?.performZoom(nil) }
            return
        }
        window?.performDrag(with: event)
    }
}
