import AppKit

/// bterm's own confirmation dialog, used in place of `NSAlert`: a card near the top of a
/// terminal window with Cancel (Esc) and a confirm button showing its key.
final class ConfirmPrompt: NSView {
    /// The key that confirms. Destructive actions need ⌘ so a stray Return can't confirm them.
    enum Key {
        /// Return, or ⌘ plus `also` (e.g. "q" for Quit, so pressing the shortcut again confirms).
        /// Shown as ↩.
        case returnKey(also: String?)
        case commandReturn

        var label: String {
            switch self {
            case .returnKey: return "↩"
            case .commandReturn: return "⌘↩"
            }
        }

        func matches(_ event: NSEvent) -> Bool {
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.capsLock, .numericPad, .function])
            let isReturn = event.keyCode == 36 || event.keyCode == 76
            switch self {
            case .returnKey(let also):
                if isReturn && mods.isEmpty { return true }
                guard let also, mods == .command else { return false }
                return event.charactersIgnoringModifiers?.lowercased() == also.lowercased()
            case .commandReturn:
                return isReturn && mods == .command
            }
        }
    }

    static let width: CGFloat = 400
    private static let padding: CGFloat = 20

    private weak var controller: TerminalWindowController?
    private let key: Key
    private let completion: (Bool) -> Void
    private let scrim = Scrim()
    private let card = CardSurface(radius: 18, shadowRadius: 40, shadowY: 18)
    private let icon = NSImageView()
    private let title: NSTextField
    private let message: NSTextField?
    private let cancel: PillButton
    private let confirm: PillButton
    private var resolved = false

    /// Shows the prompt over `controller`'s window and calls `completion` once with the answer.
    /// `allowsQuit` lets ⌘Q through: only the quit prompt itself wants that (pressing ⌘Q again
    /// confirms it); for any other prompt ⌘Q waits like every other shortcut, instead of opening
    /// a second prompt on top of the first.
    @discardableResult
    static func present(in controller: TerminalWindowController, title: String, message: String?,
                        confirmTitle: String, key: Key, allowsQuit: Bool = false,
                        completion: @escaping (Bool) -> Void) -> ConfirmPrompt {
        let p = ConfirmPrompt(controller: controller, title: title, message: message,
                              confirmTitle: confirmTitle, key: key, allowsQuit: allowsQuit, completion: completion)
        p.present()
        return p
    }

    private let allowsQuit: Bool

    private init(controller: TerminalWindowController, title: String, message: String?,
                 confirmTitle: String, key: Key, allowsQuit: Bool, completion: @escaping (Bool) -> Void) {
        self.controller = controller
        self.key = key
        self.allowsQuit = allowsQuit
        self.completion = completion
        let theme = Settings.shared.theme
        self.title = makeLabel(title, size: 15, weight: .semibold, color: theme.fgColor)
        self.message = message.map {
            let l = NSTextField(wrappingLabelWithString: $0)
            l.font = .systemFont(ofSize: 13)
            l.textColor = theme.mutedColor
            l.isSelectable = false
            return l
        }
        cancel = PillButton(title: "Cancel", key: nil, fill: theme.fgColor.withAlphaComponent(0.1), text: theme.fgColor)
        confirm = PillButton(title: confirmTitle, key: key.label, fill: .systemRed, text: .white)
        super.init(frame: .zero)
        wantsLayer = true
        appearance = theme.appearance

        scrim.wantsLayer = true
        scrim.layer?.backgroundColor = NSColor.black.withAlphaComponent(theme.isDark ? 0.3 : 0.14).cgColor
        addSubview(scrim)
        card.apply(theme)
        addSubview(card)

        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        card.content.addSubview(icon)
        card.content.addSubview(self.title)
        if let m = self.message { card.content.addSubview(m) }
        cancel.onPress = { [weak self] in self?.resolve(false) }
        confirm.onPress = { [weak self] in self?.resolve(true) }
        card.content.addSubview(cancel)
        card.content.addSubview(confirm)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    // MARK: presentation

    private func present() {
        guard let host = controller?.root else { return completion(false) }
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(self)

        guard Motion.enabled else { return }
        scrim.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.2), forKey: nil)
        // Grows from its top edge as it drops into place.
        let s = card.bounds.size
        var from = CATransform3DMakeTranslation(s.width / 2, -10, 0)
        from = CATransform3DScale(from, 0.96, 0.96, 1)
        from = CATransform3DTranslate(from, -s.width / 2, 0, 0)
        card.layer?.add(Motion.spring("transform", response: 0.3, damping: 0.8, from: from, to: CATransform3DIdentity), forKey: nil)
        card.layer?.add(Motion.fade(from: 0, to: 1, duration: 0.18), forKey: nil)
    }

    private func resolve(_ confirmed: Bool) {
        guard !resolved else { return }
        resolved = true
        let done = { [weak self] in
            guard let self else { return }
            self.removeFromSuperview()
            if !confirmed, let c = self.controller { c.focus(c.focusedPane) }
        }
        completion(confirmed)
        guard Motion.enabled else { return done() }
        CATransaction.begin()
        CATransaction.setCompletionBlock(done)
        for l in [scrim.layer, card.layer] {
            l?.opacity = 0
            l?.add(Motion.fade(from: 1, to: 0, duration: 0.15), forKey: nil)
        }
        CATransaction.commit()
    }

    // MARK: layout

    private var cardHeight: CGFloat {
        let inner = ConfirmPrompt.width - ConfirmPrompt.padding * 2
        message?.preferredMaxLayoutWidth = inner
        let messageH = message.map { ceil($0.fittingSize.height) + 16 } ?? 0
        return ConfirmPrompt.padding + 42 + 16 + messageH + PillButton.height + ConfirmPrompt.padding
    }

    override func layout() {
        super.layout()
        scrim.frame = bounds
        let p = ConfirmPrompt.padding, w = ConfirmPrompt.width
        let h = cardHeight
        // Near the top, like a sheet, but clear of the tab bar.
        let top = min(96, max(16, (bounds.height - h) / 2))
        card.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: top.rounded(), width: w, height: h)

        // The icon carries the macOS grid's transparent margin; draw it a little larger to match a 42pt tile.
        icon.frame = NSRect(x: p - 4, y: p - 4, width: 50, height: 50)
        let th = title.intrinsicContentSize.height
        title.frame = NSRect(x: p + 42 + 14, y: p + (42 - th) / 2, width: w - p * 2 - 56, height: th)
        var y = p + 42 + 16
        if let m = message {
            let mh = ceil(m.fittingSize.height)
            m.frame = NSRect(x: p, y: y, width: w - p * 2, height: mh)
            y += mh + 16
        }
        let cw = confirm.fittingWidth, xw = cancel.fittingWidth
        confirm.frame = NSRect(x: w - p - cw, y: y, width: cw, height: PillButton.height)
        cancel.frame = NSRect(x: confirm.frame.minX - 8 - xw, y: y, width: xw, height: PillButton.height)
    }

    // MARK: keys

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !resolved, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        if key.matches(event) {
            resolve(true)
            return true
        }
        // Everything else waits until the prompt is answered (⌘W, ⌘T, and ⌘Q unless this is the
        // quit prompt, which ⌘Q confirms).
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "q", !allowsQuit { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if key.matches(event) { resolve(true) }
        else if event.keyCode == 53 { resolve(false) }   // Esc; other keys stay away from the shell.
    }

    override func cancelOperation(_ sender: Any?) { resolve(false) }
}
