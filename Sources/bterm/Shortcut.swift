import AppKit

/// A menu action whose key can be reassigned in Settings → Shortcuts.
enum Shortcut: String, CaseIterable {
    case newTab, newWindow, closePane, closeWindow, splitRight, splitDown
    case nextTab, previousTab, nextPane, previousPane
    case clearBuffer, palette, find, searchHistory, zoomPane, reopenTab
    case previousPrompt, nextPrompt, selectCommandOutput
    case movePaneToNewTab, movePaneToNewWindow
    case resizePaneLeft, resizePaneRight, resizePaneUp, resizePaneDown
    case biggerFont, smallerFont, resetFont

    struct Key: Equatable {
        var key: String
        var mods: NSEvent.ModifierFlags
    }

    var title: String {
        switch self {
        case .newTab: return "New Tab"
        case .newWindow: return "New Window"
        case .closePane: return "Close Pane"
        case .closeWindow: return "Close Window"
        case .splitRight: return "Split Right"
        case .splitDown: return "Split Down"
        case .nextTab: return "Next Tab"
        case .previousTab: return "Previous Tab"
        case .nextPane: return "Next Pane"
        case .previousPane: return "Previous Pane"
        case .clearBuffer: return "Clear Buffer"
        case .palette: return "Command Palette"
        case .find: return "Find"
        case .searchHistory: return "Search History"
        case .zoomPane: return "Zoom Pane"
        case .reopenTab: return "Reopen Closed Tab"
        case .previousPrompt: return "Previous Prompt"
        case .nextPrompt: return "Next Prompt"
        case .selectCommandOutput: return "Select Command Output"
        case .movePaneToNewTab: return "Move Pane to New Tab"
        case .movePaneToNewWindow: return "Move Pane to New Window"
        case .resizePaneLeft: return "Grow Pane Left"
        case .resizePaneRight: return "Grow Pane Right"
        case .resizePaneUp: return "Grow Pane Up"
        case .resizePaneDown: return "Grow Pane Down"
        case .biggerFont: return "Bigger Text"
        case .smallerFont: return "Smaller Text"
        case .resetFont: return "Reset Text Size"
        }
    }

    /// Grouping in the Shortcuts page.
    var group: String {
        switch self {
        case .newTab, .newWindow, .closePane, .closeWindow, .reopenTab: return "Shell"
        case .splitRight, .splitDown, .zoomPane, .nextPane, .previousPane, .movePaneToNewTab, .movePaneToNewWindow,
             .resizePaneLeft, .resizePaneRight, .resizePaneUp, .resizePaneDown: return "Panes"
        case .nextTab, .previousTab: return "Tabs"
        case .clearBuffer, .palette, .find, .searchHistory, .previousPrompt, .nextPrompt, .selectCommandOutput: return "Terminal"
        case .biggerFont, .smallerFont, .resetFont: return "View"
        }
    }

    var defaultKey: Key {
        let C = NSEvent.ModifierFlags.command
        let CS: NSEvent.ModifierFlags = [.command, .shift]
        let CO: NSEvent.ModifierFlags = [.command, .option]
        switch self {
        case .newTab: return Key(key: "t", mods: C)
        case .newWindow: return Key(key: "n", mods: C)
        case .closePane: return Key(key: "w", mods: C)
        case .closeWindow: return Key(key: "w", mods: CS)
        case .splitRight: return Key(key: "d", mods: C)
        case .splitDown: return Key(key: "d", mods: CS)
        case .nextTab: return Key(key: "]", mods: CS)
        case .previousTab: return Key(key: "[", mods: CS)
        case .nextPane: return Key(key: "]", mods: C)
        case .previousPane: return Key(key: "[", mods: C)
        case .clearBuffer: return Key(key: "k", mods: C)
        case .palette: return Key(key: "p", mods: C)
        case .find: return Key(key: "f", mods: C)
        case .searchHistory: return Key(key: "r", mods: CS)
        case .zoomPane: return Key(key: "\r", mods: CS)
        case .reopenTab: return Key(key: "t", mods: CS)
        case .previousPrompt: return Key(key: "\u{f700}", mods: CS)   // ↑
        case .nextPrompt: return Key(key: "\u{f701}", mods: CS)       // ↓
        case .selectCommandOutput: return Key(key: "a", mods: CS)
        case .movePaneToNewTab: return Key(key: "\r", mods: CO)
        case .movePaneToNewWindow: return Key(key: "n", mods: CO)
        case .resizePaneLeft: return Key(key: "\u{f702}", mods: [.control, .option, .command])
        case .resizePaneRight: return Key(key: "\u{f703}", mods: [.control, .option, .command])
        case .resizePaneUp: return Key(key: "\u{f700}", mods: [.control, .option, .command])
        case .resizePaneDown: return Key(key: "\u{f701}", mods: [.control, .option, .command])
        case .biggerFont: return Key(key: "=", mods: C)
        case .smallerFont: return Key(key: "-", mods: C)
        case .resetFont: return Key(key: "0", mods: C)
        }
    }

    /// The key as set in Preferences, or the default.
    var current: Key { Settings.shared.shortcut(self) ?? defaultKey }

    /// For menus and the palette, e.g. "⇧⌘D".
    var label: String { current.label }
}

extension Shortcut.Key {
    /// "⌃⌥⇧⌘" in that order, then the key's glyph (↩, ⇥, ↑…).
    var label: String {
        var s = ""
        if mods.contains(.control) { s += "⌃" }
        if mods.contains(.option) { s += "⌥" }
        if mods.contains(.shift) { s += "⇧" }
        if mods.contains(.command) { s += "⌘" }
        return s + Shortcut.Key.symbol(for: key)
    }

    /// Stored form in UserDefaults: the modifier mask and the key separated by a pipe.
    var encoded: String { "\(mods.rawValue)|\(key)" }

    init?(encoded: String) {
        let parts = encoded.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let mask = UInt(parts[0]) else { return nil }
        key = String(parts[1])
        mods = NSEvent.ModifierFlags(rawValue: mask)
    }

    /// What a menu item shows for a key equivalent.
    static func symbol(for key: String) -> String {
        switch key {
        case "\r": return "↩"
        case "\t": return "⇥"
        case "\u{8}": return "⌫"
        case "\u{f700}": return "↑"
        case "\u{f701}": return "↓"
        case "\u{f702}": return "←"
        case "\u{f703}": return "→"
        case "\u{f728}": return "⌦"
        case " ": return "Space"
        default: return key.uppercased()
        }
    }

    /// The key of a key event, as a menu key equivalent. Letters are lowercased; the modifier
    /// flags are the ones a shortcut can use.
    init?(event: NSEvent) {
        guard let chars = event.charactersIgnoringModifiers, let first = chars.first else { return nil }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .intersection([.command, .option, .control, .shift])
        let scalar = first.unicodeScalars.first?.value ?? 0
        // A shortcut needs ⌘ or ⌃, so it can't get in the way of typing, and must be a real key.
        guard mods.contains(.command) || mods.contains(.control),
              scalar == 0x0d || scalar == 0x09 || (scalar >= 0x20 && scalar != 0x7f) else { return nil }
        if mods.contains(.command), mods.contains(.option), first == "o" { return nil }   // SwiftTerm's own toggle
        self.mods = mods
        key = first.isLetter ? String(first).lowercased() : String(first)
    }

    /// No key at all: the action stays in its menu, just without a shortcut.
    static let none = Shortcut.Key(key: "", mods: [])

    var isNone: Bool { key.isEmpty }
}
