import AppKit
import SwiftTerm

extension Notification.Name {
    static let btermSettingsChanged = Notification.Name("btermSettingsChanged")
    static let btermFontsChanged = Notification.Name("btermFontsChanged")
}

enum CursorShape: String, CaseIterable {
    case bar, block, underline

    var style: CursorStyle {
        switch self {
        case .bar: return .blinkBar
        case .block: return .blinkBlock
        case .underline: return .blinkUnderline
        }
    }
}

/// How strongly unfocused split panes are dimmed.
enum DimLevel: String, CaseIterable {
    case off, low, medium, high

    var alpha: CGFloat {
        switch self {
        case .off: return 0
        case .low: return 0.15
        case .medium: return 0.3
        case .high: return 0.45
        }
    }
}

/// Space between a pane's edge and its text.
enum Padding: String, CaseIterable {
    case none, compact, normal, relaxed

    var inset: NSEdgeInsets {
        switch self {
        case .none: return NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        case .compact: return NSEdgeInsets(top: 6, left: 10, bottom: 2, right: 4)
        case .normal: return NSEdgeInsets(top: 10, left: 14, bottom: 4, right: 4)
        case .relaxed: return NSEdgeInsets(top: 16, left: 22, bottom: 10, right: 8)
        }
    }

    var title: String { rawValue.capitalized }
}

/// User preferences, persisted in UserDefaults. Every change posts `.btermSettingsChanged`.
final class Settings {
    static let shared = Settings()
    let d = UserDefaults.standard

    /// Set while the palette previews a theme so the preview is not persisted.
    var previewThemeID: String? { didSet { notify() } }

    var themeID: String {
        get { d.string(forKey: "theme") ?? "vercel" }
        set { d.set(newValue, forKey: "theme"); notify() }
    }
    /// The theme in use: a palette preview, else the one for the current appearance.
    var theme: Theme { Theme.named(previewThemeID ?? resolvedThemeID) }

    /// Switch between a light and a dark theme as macOS does, instead of keeping one theme.
    var followSystem: Bool { get { bool("followSystem", false) } set { set("followSystem", newValue) } }
    var lightThemeID: String {
        get { d.string(forKey: "lightTheme") ?? "vercel-light" }
        set { d.set(newValue, forKey: "lightTheme"); notify() }
    }
    var darkThemeID: String {
        get { d.string(forKey: "darkTheme") ?? "vercel" }
        set { d.set(newValue, forKey: "darkTheme"); notify() }
    }
    var resolvedThemeID: String { followSystem ? (isSystemDark ? darkThemeID : lightThemeID) : themeID }

    private var isSystemDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Choosing a theme from a card or the palette: the one for the current appearance when
    /// following the system, otherwise the only one.
    func pick(theme id: String) {
        if followSystem {
            if isSystemDark { darkThemeID = id } else { lightThemeID = id }
        } else {
            themeID = id
        }
    }

    /// Themes imported from iTerm2 `.itermcolors` files. Decoded once: `Theme.all` is read on
    /// every status bar refresh.
    var customThemes: [Theme] {
        get {
            if let cached = Settings.cachedThemes { return cached }
            let loaded = d.data(forKey: "customThemes").flatMap { try? JSONDecoder().decode([Theme].self, from: $0) } ?? []
            Settings.cachedThemes = loaded
            return loaded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { d.set(data, forKey: "customThemes") }
            Settings.cachedThemes = newValue
            notify()
        }
    }
    private static var cachedThemes: [Theme]?

    var fontSize: CGFloat {
        get { let v = d.double(forKey: "fontSize"); return v > 0 ? v : 13 }
        set { d.set(min(max(newValue, 8), 36), forKey: "fontSize"); notify() }
    }
    var fontName: String {
        get { d.string(forKey: "fontName") ?? "" }
        set { d.set(newValue, forKey: "fontName"); notify() }
    }
    var cursor: CursorShape {
        get { CursorShape(rawValue: d.string(forKey: "cursor") ?? "") ?? .bar }
        set { d.set(newValue.rawValue, forKey: "cursor"); notify() }
    }
    var dimLevel: DimLevel {
        get { DimLevel(rawValue: d.string(forKey: "dimLevel") ?? "") ?? .high }
        set { d.set(newValue.rawValue, forKey: "dimLevel"); notify() }
    }
    var glass: Bool { get { bool("glass", false) } set { set("glass", newValue) } }
    var smoothScroll: Bool { get { bool("smoothScroll", true) } set { set("smoothScroll", newValue) } }
    var cursorGlide: Bool { get { bool("cursorGlide", true) } set { set("cursorGlide", newValue) } }
    var optionAsMeta: Bool { get { bool("optionAsMeta", true) } set { set("optionAsMeta", newValue) } }
    var gpu: Bool { get { bool("gpu", false) } set { set("gpu", newValue) } }
    /// Reopen last session's windows, tabs and scrollback at launch.
    var restoreSession: Bool { get { bool("restoreSession", true) } set { set("restoreSession", newValue) } }
    var rerunCommands: Bool { get { bool("rerunCommands", false) } set { set("rerunCommands", newValue) } }
    /// Write "Restored session · <date>" between restored scrollback and the new prompt.
    var restoreMarker: Bool { get { bool("restoreMarker", true) } set { set("restoreMarker", newValue) } }

    /// Suggest files, git branches, scripts, flags and more while typing at the prompt.
    var pathSuggestions: Bool { get { bool("pathSuggestions", true) } set { set("pathSuggestions", newValue) } }
    /// Inline ghost history completions as you type at the prompt (→ accepts).
    var historySuggestions: Bool { get { bool("historySuggestions", true) } set { set("historySuggestions", newValue) } }

    /// Lines kept above the screen to scroll back through.
    var scrollback: Int {
        get { let v = d.integer(forKey: "scrollback"); return v > 0 ? v : 10_000 }
        set { d.set(newValue, forKey: "scrollback"); notify() }
    }
    var padding: Padding {
        get { Padding(rawValue: d.string(forKey: "padding") ?? "") ?? .normal }
        set { d.set(newValue.rawValue, forKey: "padding"); notify() }
    }
    var audibleBell: Bool { get { bool("audibleBell", false) } set { set("audibleBell", newValue) } }
    /// Copy whatever gets selected, as X11 terminals do.
    var copyOnSelect: Bool { get { bool("copyOnSelect", false) } set { set("copyOnSelect", newValue) } }
    var middleClickPaste: Bool { get { bool("middleClickPaste", false) } set { set("middleClickPaste", newValue) } }
    var showStatusBar: Bool { get { bool("showStatusBar", true) } set { set("showStatusBar", newValue) } }

    /// Ask before pasting more than one line into a shell without bracketed paste, where every
    /// line would run.
    var warnOnPaste: Bool { get { bool("warnOnPaste", true) } set { set("warnOnPaste", newValue) } }

    // MARK: notifications

    /// A system notification when a command ends, if it ran at least `notifyAfter` seconds and
    /// the user isn't looking at that pane.
    var notifyCommands: Bool { get { bool("notifyCommands", true) } set { set("notifyCommands", newValue) } }
    var notifyAfter: Int {
        get { let v = d.integer(forKey: "notifyAfter"); return v > 0 ? v : 5 }
        set { d.set(newValue, forKey: "notifyAfter"); notify() }
    }
    /// A notification and a Dock bounce when a hidden pane rings the bell.
    var notifyBell: Bool { get { bool("notifyBell", true) } set { set("notifyBell", newValue) } }

    // MARK: shortcuts

    /// Reassigned menu keys by `Shortcut` id; actions missing from here use their default key.
    var shortcutOverrides: [String: String] {
        get { d.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "shortcuts"); notify() }
    }

    func shortcut(_ s: Shortcut) -> Shortcut.Key? {
        shortcutOverrides[s.rawValue].flatMap(Shortcut.Key.init(encoded:))
    }

    /// Reassigns `s`, unassigning any other action that ends up with the same key.
    func setShortcut(_ s: Shortcut, to key: Shortcut.Key?) {
        var all = shortcutOverrides
        if let key { all[s.rawValue] = key.encoded } else { all.removeValue(forKey: s.rawValue) }
        for other in Shortcut.allCases where other != s {
            let current = all[other.rawValue].flatMap(Shortcut.Key.init(encoded:)) ?? other.defaultKey
            if let key, current == key { all[other.rawValue] = Shortcut.Key.none.encoded }
        }
        shortcutOverrides = all
    }

    func resetShortcuts() {
        d.removeObject(forKey: "shortcuts")
        notify()
    }

    /// Monospaced families offered in the pickers: SF Mono, then the favourites, then every other
    /// installed fixed-pitch family in alphabetical order. Starts with the fonts every Mac has
    /// and is completed by `scanFonts` shortly after launch.
    static let fontCandidates = ["Geist Mono", "JetBrains Mono", "Berkeley Mono",
                                 "Fira Code", "Cascadia Code", "IBM Plex Mono", "Menlo", "Monaco"]
    static private(set) var installedFonts: [String] = ["SF Mono", "Menlo", "Monaco"]

    /// Asks the font system which families are fixed-pitch. The first scan takes a noticeable
    /// moment, so it runs off the main thread; a `.btermFontsChanged` notification follows.
    static func scanFonts() {
        DispatchQueue.global(qos: .utility).async {
            let manager = NSFontManager.shared
            let fixedPitch = NSFontTraitMask.fixedPitchFontMask.rawValue
            let mono = manager.availableFontFamilies.filter { family in
                (manager.availableMembers(ofFontFamily: family) ?? []).contains {
                    $0.count > 3 && ((($0[3] as? NSNumber)?.uintValue ?? 0) & fixedPitch) != 0
                }
            }
            let favourites = fontCandidates.filter(mono.contains)
            let rest = mono.filter { !fontCandidates.contains($0) }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            DispatchQueue.main.async {
                installedFonts = ["SF Mono"] + favourites + rest
                NotificationCenter.default.post(name: .btermFontsChanged, object: nil)
            }
        }
    }

    var font: NSFont { Self.monoFont(family: fontName, size: fontSize) }

    /// The regular face of an installed monospaced family; SF Mono is the system's, not a family.
    static func monoFont(family: String, size: CGFloat) -> NSFont {
        if !family.isEmpty, family != "SF Mono" {
            let manager = NSFontManager.shared
            if let f = manager.font(withFamily: family, traits: .fixedPitchFontMask, weight: 5, size: size)
                ?? manager.font(withFamily: family, traits: [], weight: 5, size: size) {
                return f
            }
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var displayFontName: String { fontName.isEmpty ? "SF Mono" : fontName }

    /// Every preference `resetAll` clears.
    static let allKeys = ["theme", "fontSize", "fontName", "cursor", "glass", "dimLevel", "smoothScroll", "cursorGlide",
                          "optionAsMeta", "gpu", "restoreSession", "rerunCommands", "restoreMarker", "pathSuggestions",
                          "historySuggestions", "notifyCommands", "notifyAfter", "notifyBell", "warnOnPaste", "scrollback",
                          "padding", "audibleBell", "copyOnSelect", "middleClickPaste", "showStatusBar", "profiles",
                          "customThemes", "followSystem", "lightTheme", "darkTheme", "shortcuts"]

    func resetAll() {
        for k in Settings.allKeys { d.removeObject(forKey: k) }
        Settings.cachedThemes = nil
        notify()
    }

    private func bool(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
    private func set(_ k: String, _ v: Bool) { d.set(v, forKey: k); notify() }
    func notify() { NotificationCenter.default.post(name: .btermSettingsChanged, object: nil) }
}
