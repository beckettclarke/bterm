import AppKit

/// A named place to open a tab in, with an optional command to run there.
struct Profile: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var directory: String
    var command: String?

    init(name: String = "", directory: String = NSHomeDirectory(), command: String? = nil) {
        self.name = name
        self.directory = directory
        self.command = command
    }
}

extension Settings {
    var profiles: [Profile] {
        get { d.data(forKey: "profiles").flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? [] }
        set {
            if let data = try? JSONEncoder().encode(newValue) { d.set(data, forKey: "profiles") }
            notify()
        }
    }

    /// Profiles worth offering: those with a name and a folder that still exists.
    var usableProfiles: [Profile] {
        profiles.filter { !$0.name.isEmpty && FileManager.default.fileExists(atPath: $0.directory) }
    }
}

/// The Profiles page: a card per profile with its name, folder and optional command.
final class ProfileList: FlippedView {
    var onLayoutChange: (() -> Void)?
    private var cards: [ProfileCard] = []
    private let theme: Theme

    init(theme: Theme) {
        self.theme = theme
        super.init(frame: .zero)
        rebuild()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static let cardH: CGFloat = 3 * 48 + 20
    var height: CGFloat { CGFloat(max(cards.count, 1)) * (ProfileList.cardH + 12) }

    func rebuild() {
        cards.forEach { $0.removeFromSuperview() }
        cards = Settings.shared.profiles.enumerated().map { i, profile in
            let card = ProfileCard(profile: profile, theme: theme)
            card.onChange = { [weak self] p in self?.set(p, at: i) }
            card.onRemove = { [weak self] in self?.remove(at: i) }
            addSubview(card)
            return card
        }
        needsLayout = true
        superview?.needsLayout = true
    }

    func addProfile() {
        var all = Settings.shared.profiles
        all.append(Profile(name: "Profile \(all.count + 1)"))
        Settings.shared.profiles = all
        rebuild()
    }

    private func set(_ profile: Profile, at index: Int) {
        var all = Settings.shared.profiles
        guard all.indices.contains(index) else { return }
        all[index] = profile
        Settings.shared.profiles = all
    }

    private func remove(at index: Int) {
        var all = Settings.shared.profiles
        guard all.indices.contains(index) else { return }
        all.remove(at: index)
        Settings.shared.profiles = all
        rebuild()
        onLayoutChange?()
    }

    override func layout() {
        super.layout()
        for (i, c) in cards.enumerated() {
            c.frame = NSRect(x: 0, y: CGFloat(i) * (ProfileList.cardH + 12), width: bounds.width, height: ProfileList.cardH)
        }
    }
}

final class ProfileCard: FlippedView {
    var onChange: ((Profile) -> Void)?
    var onRemove: (() -> Void)?

    private let profileID: UUID
    private let nameField: NSTextField
    private let folderField: NSTextField
    private let commandField: NSTextField
    private let labels: [NSTextField]
    private let chooseButton: NSButton
    private let removeButton: NSButton

    init(profile: Profile, theme: Theme) {
        func field(_ value: String) -> NSTextField {
            let f = NSTextField(string: value)
            f.font = .systemFont(ofSize: 13)
            f.textColor = theme.fgColor
            f.backgroundColor = theme.bgColor
            f.isBordered = true
            f.bezelStyle = .roundedBezel
            f.controlSize = .small
            return f
        }
        profileID = profile.id
        nameField = field(profile.name)
        folderField = field(profile.directory)
        commandField = field(profile.command ?? "")
        commandField.placeholderString = "Optional: a command to run when the tab opens"
        labels = ["Name", "Folder", "Command"].map { label($0, size: 12, weight: .medium, color: theme.mutedColor) }
        chooseButton = NSButton(title: "Choose…", target: nil, action: nil)
        removeButton = NSButton(title: "", target: nil, action: nil)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = theme.borderColor.cgColor
        layer?.backgroundColor = theme.panelColor.cgColor

        for f in [nameField, folderField, commandField] {
            f.cell?.sendsActionOnEndEditing = true
            f.onAction { [weak self] _ in self?.changed() }
            addSubview(f)
        }
        labels.forEach(addSubview)
        chooseButton.bezelStyle = .rounded
        chooseButton.controlSize = .small
        chooseButton.onAction { [weak self] _ in self?.chooseFolder() }
        addSubview(chooseButton)
        removeButton.image = NSImage(systemSymbolName: "minus.circle.fill", accessibilityDescription: "Remove profile")
        removeButton.isBordered = false
        removeButton.contentTintColor = theme.mutedColor
        removeButton.toolTip = "Remove profile"
        removeButton.onAction { [weak self] _ in self?.onRemove?() }
        addSubview(removeButton)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private func changed() {
        var updated = Profile(name: nameField.stringValue.trimmingCharacters(in: .whitespaces),
                              directory: (folderField.stringValue as NSString).expandingTildeInPath,
                              command: commandField.stringValue.isEmpty ? nil : commandField.stringValue)
        updated.id = profileID
        onChange?(updated)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = URL(fileURLWithPath: folderField.stringValue.isEmpty ? NSHomeDirectory() : folderField.stringValue)
        panel.begin { [weak self] r in
            guard r == .OK, let url = panel.url, let self else { return }
            self.folderField.stringValue = url.path
            self.changed()
        }
    }

    override func layout() {
        super.layout()
        let rowH: CGFloat = 48, labelW: CGFloat = 64
        for (i, f) in [nameField, folderField, commandField].enumerated() {
            let y = 10 + CGFloat(i) * rowH
            let h = labels[i].intrinsicContentSize.height
            labels[i].frame = NSRect(x: 16, y: y + (24 - h) / 2, width: labelW, height: h)
            var width = bounds.width - 16 - labelW - 16 - 36
            if f === folderField { width -= 92 }
            f.frame = NSRect(x: 16 + labelW, y: y, width: max(120, width), height: 24)
        }
        chooseButton.frame = NSRect(x: folderField.frame.maxX + 8, y: 10 + rowH, width: 84, height: 24)
        removeButton.frame = NSRect(x: bounds.width - 34, y: 8, width: 26, height: 26)
    }
}
