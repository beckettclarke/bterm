import AppKit

// Pieces shared by bterm's own cards: the onboarding and the confirmation prompts.

// MARK: - motion

enum Motion {
    static var enabled: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A spring described like SwiftUI's: `response` in seconds, `damping` as a fraction of critical.
    static func spring(_ keyPath: String, response: Double, damping: Double, from: Any?, to: Any?) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = 1
        a.stiffness = pow(2 * .pi / response, 2)
        a.damping = 4 * .pi * damping / response
        a.fromValue = (from as? CATransform3D).map { NSValue(caTransform3D: $0) } ?? from
        a.toValue = (to as? CATransform3D).map { NSValue(caTransform3D: $0) } ?? to
        a.duration = a.settlingDuration
        return a
    }

    static func fade(from: Float, to: Float, duration: CFTimeInterval, delay: CFTimeInterval = 0) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if delay > 0 {
            a.beginTime = CACurrentMediaTime() + delay
            a.fillMode = .backwards
        }
        return a
    }

    /// Scale about the center (layer-backed views anchor at their origin).
    static func scale(_ s: CGFloat, size: CGSize) -> CATransform3D {
        var t = CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -size.width / 2, -size.height / 2, 0)
    }

    /// Fades a layer in while it rises into place, after `delay`.
    static func rise(_ layer: CALayer?, delay: CFTimeInterval, distance: CGFloat) {
        guard let layer else { return }
        let start = CACurrentMediaTime() + delay
        let move = spring("transform.translation.y", response: 0.6, damping: 0.85, from: distance, to: 0)
        move.isAdditive = true
        move.beginTime = start
        move.fillMode = .backwards
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.35
        fade.beginTime = start
        fade.fillMode = .backwards
        layer.add(move, forKey: nil)
        layer.add(fade, forKey: nil)
    }
}

// MARK: - pieces

/// Dims the window behind the card and keeps clicks off it; the top strip still drags the window.
final class Scrim: NSView {
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard convert(event.locationInWindow, from: nil).y < 36 else { return }
        if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

extension NSColor {
    var luminance: CGFloat {
        guard let c = usingColorSpace(.sRGB) else { return 0 }
        return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
    }

    /// Text drawn on this color: near-black on light fills, white on dark ones.
    var inkColor: NSColor { luminance > 0.45 ? NSColor.black.withAlphaComponent(0.85) : .white }
}

/// A keyboard-shortcut chip (e.g. "⌘T"), drawn in `color` on a faint capsule of it.
final class KeyChip: NSView {
    private let text: NSTextField

    init(_ keys: String, color: NSColor) {
        text = makeLabel(keys, size: 11, weight: .semibold, color: color.withAlphaComponent(0.75))
        text.alignment = .center
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = color.withAlphaComponent(0.16).cgColor
        addSubview(text)
        frame.size = fittingSize
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var fittingSize: NSSize { NSSize(width: max(20, ceil(text.intrinsicContentSize.width) + 12), height: 20) }

    override func layout() {
        super.layout()
        let h = text.intrinsicContentSize.height
        text.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }
}

/// Capsule button, optionally ending in a key chip that sits in the curve.
final class PillButton: NSView {
    static let height: CGFloat = 30
    var onPress: (() -> Void)?
    private let label: NSTextField
    private let chip: KeyChip?
    private let press = CALayer()
    private var hasChip: Bool { chip != nil }

    init(title: String, key: String?, fill: NSColor, text: NSColor) {
        label = makeLabel(title, size: 13, weight: .semibold, color: text)
        label.lineBreakMode = .byClipping
        chip = key.map { KeyChip($0, color: text) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PillButton.height / 2
        layer?.backgroundColor = fill.cgColor
        press.backgroundColor = NSColor.black.withAlphaComponent(0.15).cgColor
        press.opacity = 0
        layer?.addSublayer(press)
        addSubview(label)
        if let chip { addSubview(chip) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    var title: String {
        get { label.stringValue }
        set { label.stringValue = newValue; needsLayout = true }
    }

    /// Text fields measure a hair short of what they draw; the extra point keeps them from truncating.
    private var textWidth: CGFloat { ceil(label.intrinsicContentSize.width) + 2 }

    var fittingWidth: CGFloat {
        guard let chip else { return 16 + textWidth + 16 }
        return 16 + textWidth + 8 + chip.fittingSize.width + 6
    }

    override func layout() {
        super.layout()
        press.frame = bounds
        press.cornerRadius = bounds.height / 2
        let h = label.intrinsicContentSize.height
        label.frame = NSRect(x: 16, y: (bounds.height - h) / 2, width: textWidth, height: h)
        if let chip {
            let s = chip.fittingSize
            chip.frame = NSRect(x: bounds.width - 6 - s.width, y: (bounds.height - s.height) / 2, width: s.width, height: s.height)
        }
    }

    private func pressed(_ on: Bool) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(on ? 0.05 : 0.15)
        press.opacity = on ? 1 : 0
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) { pressed(true) }
    override func mouseDragged(with event: NSEvent) { pressed(bounds.contains(convert(event.locationInWindow, from: nil))) }
    override func mouseUp(with event: NSEvent) {
        pressed(false)
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
}

/// A floating card: the window's content blurred under a tint of the theme, a hairline edge and
/// a soft shadow. Put the card's own views in `content`.
final class CardSurface: NSView {
    let content = FlippedView()
    private let material = NSVisualEffectView()
    private let tint = NSView()
    private let radius: CGFloat

    init(radius: CGFloat, shadowRadius: CGFloat, shadowY: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowRadius = shadowRadius
        layer?.shadowOffset = CGSize(width: 0, height: -shadowY)

        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        content.layer?.borderWidth = 1
        addSubview(content)

        material.blendingMode = .withinWindow
        material.state = .active
        // Effect views ignore their superlayer's corner mask, so they need one of their own.
        material.maskImage = CardSurface.roundedMask(radius: radius)
        tint.wantsLayer = true
        content.addSubview(material)
        content.addSubview(tint)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func apply(_ theme: Theme) {
        material.material = theme.isDark ? .hudWindow : .popover
        material.appearance = theme.appearance
        tint.layer?.backgroundColor = theme.panelColor.withAlphaComponent(0.82).cgColor
        content.layer?.borderColor = theme.fgColor.withAlphaComponent(theme.isDark ? 0.14 : 0.1).cgColor
        layer?.shadowOpacity = theme.isDark ? 0.4 : 0.18
    }

    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        content.frame = bounds
        material.frame = content.bounds
        tint.frame = content.bounds
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let side = radius * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) -> NSTextField {
    let l = NSTextField(labelWithString: text)
    l.font = .systemFont(ofSize: size, weight: weight)
    l.textColor = color
    l.lineBreakMode = .byTruncatingTail
    return l
}
