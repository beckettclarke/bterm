import AppKit
import Flint

extension Updater {
    static let app = Updater(
        source: GitHubSource("beckettclarke/bterm", assetPattern: "bterm.zip"),
        channels: [.nightly]
    )
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    /// Set while the quit prompt is up, between `.terminateLater` and the reply.
    private var quitPrompt: ConfirmPrompt?
    /// The shortcut assignments the menu bar was built with, so it is rebuilt only when they change.
    private var builtShortcuts: [String: String] = [:]
    private var appearanceObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Checked before the updater or the first window store anything in UserDefaults.
        let firstLaunch = Onboarding.isFirstLaunch
        GitSuggestions.register()
        TaskSuggestions.register()
        DirectoryFrecency.register()
        SystemSuggestions.register()
        FlagSuggestions.register()
        Updater.app.start()
        NSApp.mainMenu = buildMenu()
        // Windows that follow the system appearance re-theme when it changes.
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { _, _ in
            guard Settings.shared.followSystem else { return }
            NotificationCenter.default.post(name: .btermSettingsChanged, object: nil)
        }
        NotificationCenter.default.addObserver(forName: .btermSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.builtShortcuts != Settings.shared.shortcutOverrides else { return }
            NSApp.mainMenu = self.buildMenu()
        }
        NSApp.servicesProvider = self
        // Finder only lists the folder services once the system has rescanned apps for them,
        // which otherwise waits for a login. Ask for that rescan once per installed build.
        refreshServicesIfNeeded()
        // Folders named on the command line (`bterm ~/project`) open instead of a blank window.
        let paths = Self.foldersInArguments()
        let first = restoreSession() ?? paths.last.map { openWindow(cwd: $0) } ?? openWindow(cwd: nil)
        for path in paths.dropLast() { openWindow(cwd: path) }
        // `restoreSession` took the file off disk; write the restored state back straight away.
        Session.save()
        Session.startAutosave()
        PaneHistory.prune(keeping: Set(TerminalWindowController.all.flatMap(\.tabs).flatMap(\.panes).map(\.historyID)))
        Settings.scanFonts()
        // Ask about notifications once the first window is up, so the system's dialog doesn't
        // land on top of the onboarding card.
        if Settings.shared.notifyCommands || Settings.shared.notifyBell {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Notifier.requestPermission() }
        }
        NSApp.activate(ignoringOtherApps: true)
        if firstLaunch { Onboarding.present(in: first) }

        // Development hooks: BTERM_SLOWMO=10 slows every animation, BTERM_RUN types into the first pane.
        let env = ProcessInfo.processInfo.environment
        if let f = env["BTERM_SLOWMO"].flatMap(Float.init), f > 0 {
            first.root.layer?.speed = 1 / f
        }
        if let actions = env["BTERM_ACTIONS"]?.split(separator: ",") {
            for (i, a) in actions.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 + Double(i) * 0.8) {
                    // A leading "@" goes through the key window's responder chain, like a key press.
                    let viaChain = a.hasPrefix("@")
                    let sel = Selector(String(viaChain ? a.dropFirst() : a))
                    NSApp.sendAction(sel, to: !viaChain && first.responds(to: sel) ? first : nil, from: nil)
                }
            }
        }
        if let run = env["BTERM_RUN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                first.focusedPane?.term.send(txt: run.replacingOccurrences(of: "\\n", with: "\r"))
            }
        }
        // BTERM_SNAPSHOT=out.png renders the key window to a PNG after BTERM_SNAPSHOT_DELAY
        // seconds (default 4) and quits. Used for the README and site screenshots.
        if let out = env["BTERM_SNAPSHOT"] {
            let delay = env["BTERM_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 4
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                Self.snapshot(NSApp.keyWindow ?? first.window, to: out)
                exit(0)
            }
        }
    }

    /// Draws the window's layer tree, frame included, into a PNG at the backing scale.
    private static func snapshot(_ window: NSWindow?, to path: String) {
        guard let window, let view = window.contentView?.superview ?? window.contentView,
              let layer = view.layer else { return }
        let scale = window.backingScaleFactor
        let size = view.bounds.size
        func canvas() -> (NSBitmapImageRep, CGContext)? {
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext else { return nil }
            return (rep, ctx)
        }
        guard let (layers, ctx) = canvas(), let (out, outCtx) = canvas() else { return }
        ctx.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        // Backgrounds painted by the window server are missing from the layer tree, so lay the
        // render over the terminal background.
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(out.pixelsWide), height: CGFloat(out.pixelsHigh))
        outCtx.setFillColor(Settings.shared.theme.bgColor.cgColor)
        outCtx.fill(bounds)
        if let image = layers.cgImage { outCtx.draw(image, in: bounds) }
        try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// The Window menu names the front window's tabs; AppKit lists the open windows itself.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let key = NSApp.keyWindow?.windowController as? TerminalWindowController
        for item in menu.items where (1...9).contains(item.tag) {
            item.title = item.tag == 9 ? "Last Tab" : "Tab \(item.tag)"
            guard let key, !key.tabs.isEmpty else { continue }
            let index = item.tag == 9 ? key.tabs.count - 1 : item.tag - 1
            guard key.tabs.indices.contains(index) else { continue }
            item.title += " · \(key.tabs[index].title)"
        }
    }

    /// Reopens the windows open at last quit; returns the frontmost, or nil when there's nothing to restore.
    private func restoreSession() -> TerminalWindowController? {
        guard let session = Session.take(), !session.windows.isEmpty else { return nil }
        var front: TerminalWindowController?
        for saved in session.windows {
            let c = TerminalWindowController(cwd: nil, restoring: saved, marker: session.marker)
            TerminalWindowController.all.append(c)
            let frame = NSRectFromString(saved.frame)
            let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
            c.present(cascadeFrom: front?.window, frame: onScreen && frame.width > 0 ? frame : nil)
            front = c
        }
        return front
    }

    func applicationWillTerminate(_ notification: Notification) {
        Session.save()
        DirectoryFrecency.flush()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { openWindow(cwd: nil) }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Something quitting bterm may force it if the prompt below isn't answered in time.
        Session.save()
        let busy = TerminalWindowController.all.flatMap(\.tabs).flatMap(\.panes).filter { $0.term.isRunningCommand }
        // Quit chosen again (from the menu) while the prompt is up counts as a yes.
        guard !busy.isEmpty, quitPrompt == nil else { return .terminateNow }
        // Ask in the front terminal window, or the one with something running in it.
        let key = NSApp.keyWindow?.windowController as? TerminalWindowController
        let owner = TerminalWindowController.all.first { c in c.tabs.contains { $0.panes.contains(busy[0]) } }
        guard let host = (key?.window?.isVisible == true ? key : nil) ?? owner else { return .terminateNow }
        if host.window?.isMiniaturized == true { host.window?.deminiaturize(nil) }
        host.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let names = Array(Set(busy.compactMap { $0.term.foregroundName })).sorted().joined(separator: ", ")
        quitPrompt = ConfirmPrompt.present(in: host, title: "Quit bterm?",
                                           message: "Running processes will be terminated: \(names)",
                                           confirmTitle: "Quit", key: .returnKey(also: "q"), allowsQuit: true) { [weak self] ok in
            self?.quitPrompt = nil
            NSApp.reply(toApplicationShouldTerminate: ok)
        }
        return .terminateLater
    }

    /// Open folders dropped on the Dock icon (or `open -a bterm <dir>`) in a new window, and
    /// `bterm://` links wherever they ask.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "bterm" { open(link: url); continue }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            openWindow(cwd: isDir.boolValue ? url.path : url.deletingLastPathComponent().path)
        }
    }

    /// `bterm://window?path=/x` opens a folder in a new window, `bterm://tab?path=/x` in a tab of the
    /// front window; a bare `bterm:///x/y` is a folder in a new window.
    private func open(link: URL) {
        let path = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "path" }?.value ?? link.path
        guard !path.isEmpty else { return }
        if link.host == "tab" {
            let front = NSApp.keyWindow?.windowController as? TerminalWindowController
                ?? TerminalWindowController.all.last { $0.window?.isVisible == true }
            if let front {
                front.window?.makeKeyAndOrderFront(nil)
                front.addTab(cwd: path, animated: true)
            } else {
                openWindow(cwd: path)
            }
        } else {
            openWindow(cwd: path)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Folders among the command-line arguments. Arguments that aren't folders, and the values of
    /// `-setting value` overrides, don't count.
    static func foldersInArguments() -> [String] {
        var paths: [String] = []
        var skip = false
        for arg in CommandLine.arguments.dropFirst() {
            if skip { skip = false; continue }
            if arg.hasPrefix("-") { skip = true; continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: arg, isDirectory: &isDir), isDir.boolValue { paths.append(arg) }
        }
        return paths
    }

    private func refreshServicesIfNeeded() {
        let built = (try? Bundle.main.executableURL?.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate?.timeIntervalSince1970) ?? 0
        let key = "servicesRegisteredFor"
        let stamp = "\(Bundle.main.bundlePath)|\(AppInfo.version)|\(built)"
        guard UserDefaults.standard.string(forKey: key) != stamp else { return }
        UserDefaults.standard.set(stamp, forKey: key)
        NSUpdateDynamicServices()
    }

    /// Folders on a Services pasteboard (Finder's right-click ▸ Services), as paths.
    private func folders(on pasteboard: NSPasteboard) -> [String] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                          options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { url in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue ? url.path : url.deletingLastPathComponent().path
        }
    }

    /// Service "New bterm at Folder": a window per selected folder.
    @objc func openFolderInWindow(_ pasteboard: NSPasteboard, userData: String,
                                  error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let paths = folders(on: pasteboard)
        if paths.isEmpty { error.pointee = "No folder was selected." }
        for path in paths { openWindow(cwd: path) }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Service "New bterm Tab at Folder": a tab per selected folder in the front window,
    /// or a new window when none is open.
    @objc func openFolderInTab(_ pasteboard: NSPasteboard, userData: String,
                               error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let paths = folders(on: pasteboard)
        if paths.isEmpty { error.pointee = "No folder was selected." }
        for path in paths {
            let front = NSApp.keyWindow?.windowController as? TerminalWindowController
                ?? TerminalWindowController.all.last { $0.window?.isVisible == true }
            if let front {
                front.window?.makeKeyAndOrderFront(nil)
                front.addTab(cwd: path, animated: true)
            } else {
                openWindow(cwd: path)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    @discardableResult
    func openWindow(cwd: String?) -> TerminalWindowController {
        let previous = NSApp.keyWindow ?? TerminalWindowController.all.last?.window
        let c = TerminalWindowController(cwd: cwd)
        TerminalWindowController.all.append(c)
        c.present(cascadeFrom: previous)
        return c
    }

    @objc func newWindow(_ sender: Any?) {
        let key = NSApp.keyWindow?.windowController as? TerminalWindowController
        openWindow(cwd: key?.focusedPane?.directory)
    }

    /// ⌘W fallback: terminal windows handle `closePane:` themselves (earlier in the
    /// responder chain); any other window (Settings, About) just closes.
    @objc func closePane(_ sender: Any?) {
        NSApp.keyWindow?.performClose(sender)
    }

    @objc func showSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
    }

    /// Shows the welcome card again, over the front terminal window (opening one if needed).
    @objc func showOnboarding(_ sender: Any?) {
        let front = NSApp.keyWindow?.windowController as? TerminalWindowController
            ?? TerminalWindowController.all.last { $0.window?.isVisible == true }
            ?? openWindow(cwd: nil)
        front.window?.makeKeyAndOrderFront(nil)
        Onboarding.present(in: front)
    }

    @objc func showAbout(_ sender: Any?) {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "bterm",
            .credits: NSAttributedString(string: "A small, fast terminal.\nEmulation by SwiftTerm.",
                                         attributes: [.font: NSFont.systemFont(ofSize: 11),
                                                      .foregroundColor: NSColor.secondaryLabelColor]),
        ])
    }

    @MainActor
    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            let host = NSMenuItem()
            host.submenu = m
            main.addItem(host)
            return m
        }
        func item(_ title: String, _ action: Selector?, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.tag = tag
            return i
        }
        /// A menu item whose key comes from Settings → Shortcuts.
        func shortcutItem(_ title: String, _ action: Selector, _ shortcut: Shortcut, tag: Int = 0) -> NSMenuItem {
            let k = shortcut.current
            return item(title, action, k.isNone ? "" : k.key, k.isNone ? [] : k.mods, tag: tag)
        }

        let C: NSEvent.ModifierFlags = .command
        let CO: NSEvent.ModifierFlags = [.command, .option]

        _ = menu("bterm", [
            item("About bterm", #selector(showAbout(_:)), ""),
            Updater.app.makeMenuItem(),
            .separator(),
            item("Settings…", #selector(showSettings(_:)), ",", C),
            .separator(),
            item("Hide bterm", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit bterm", #selector(NSApplication.terminate(_:)), "q"),
        ])

        _ = menu("Shell", [
            shortcutItem("New Window", #selector(newWindow(_:)), .newWindow),
            shortcutItem("New Tab", #selector(TerminalWindowController.newTab(_:)), .newTab),
            shortcutItem("Reopen Closed Tab", #selector(TerminalWindowController.reopenClosedTab(_:)), .reopenTab),
            item("Rename Tab…", #selector(TerminalWindowController.renameTab(_:))),
            .separator(),
            shortcutItem("Split Right", #selector(TerminalWindowController.splitRight(_:)), .splitRight),
            shortcutItem("Split Down", #selector(TerminalWindowController.splitDown(_:)), .splitDown),
            shortcutItem("Zoom Pane", #selector(TerminalWindowController.toggleZoom(_:)), .zoomPane),
            shortcutItem("Move Pane to New Tab", #selector(TerminalWindowController.movePaneToNewTab(_:)), .movePaneToNewTab),
            shortcutItem("Move Pane to New Window", #selector(TerminalWindowController.movePaneToNewWindow(_:)), .movePaneToNewWindow),
            .separator(),
            shortcutItem("Close Pane", #selector(TerminalWindowController.closePane(_:)), .closePane),
            shortcutItem("Close Window", #selector(NSWindow.performClose(_:)), .closeWindow),
        ])

        let find = shortcutItem("Find…", #selector(NSResponder.performTextFinderAction(_:)), .find)
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        let findNext = item("Find Next", #selector(NSResponder.performTextFinderAction(_:)), "g")
        findNext.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrev = item("Find Previous", #selector(NSResponder.performTextFinderAction(_:)), "g", [.command, .shift])
        findPrev.tag = NSTextFinder.Action.previousMatch.rawValue
        _ = menu("Edit", [
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            shortcutItem("Clear Buffer", #selector(TerminalWindowController.clearBuffer(_:)), .clearBuffer),
            .separator(),
            find, findNext, findPrev,
            shortcutItem("Search History…", #selector(TerminalWindowController.showHistoryPicker(_:)), .searchHistory),
            .separator(),
            shortcutItem("Select Command Output", #selector(TerminalWindowController.selectCommandOutput(_:)), .selectCommandOutput),
        ])

        let palette = shortcutItem("Command Palette", #selector(TerminalWindowController.showPalette(_:)), .palette)
        // ⌘P and ⇧⌘P both open it, whichever the palette key is.
        let paletteShifted = item("Command Palette", #selector(TerminalWindowController.showPalette(_:)),
                                  palette.keyEquivalent, palette.keyEquivalentModifierMask.symmetricDifference(.shift))
        _ = menu("View", [
            palette, paletteShifted.hiddenAlternate(),
            .separator(),
            shortcutItem("Previous Prompt", #selector(TerminalWindowController.previousPrompt(_:)), .previousPrompt),
            shortcutItem("Next Prompt", #selector(TerminalWindowController.nextPrompt(_:)), .nextPrompt),
            .separator(),
            shortcutItem("Bigger", #selector(TerminalWindowController.biggerFont(_:)), .biggerFont),
            item("Bigger", #selector(TerminalWindowController.biggerFont(_:)), "+").hiddenAlternate(),
            shortcutItem("Smaller", #selector(TerminalWindowController.smallerFont(_:)), .smallerFont),
            shortcutItem("Actual Size", #selector(TerminalWindowController.resetFont(_:)), .resetFont),
            .separator(),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        var windowItems: [NSMenuItem] = [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            shortcutItem("Show Next Tab", #selector(TerminalWindowController.nextTab(_:)), .nextTab),
            shortcutItem("Show Previous Tab", #selector(TerminalWindowController.previousTab(_:)), .previousTab),
            shortcutItem("Next Pane", #selector(TerminalWindowController.nextPane(_:)), .nextPane),
            shortcutItem("Previous Pane", #selector(TerminalWindowController.previousPane(_:)), .previousPane),
            item("Pane Left", #selector(TerminalWindowController.paneLeft(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!), CO),
            item("Pane Right", #selector(TerminalWindowController.paneRight(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!), CO),
            item("Pane Up", #selector(TerminalWindowController.paneUp(_:)), String(UnicodeScalar(NSUpArrowFunctionKey)!), CO),
            item("Pane Down", #selector(TerminalWindowController.paneDown(_:)), String(UnicodeScalar(NSDownArrowFunctionKey)!), CO),
            .separator(),
            shortcutItem("Grow Pane Left", #selector(TerminalWindowController.resizePaneLeft(_:)), .resizePaneLeft),
            shortcutItem("Grow Pane Right", #selector(TerminalWindowController.resizePaneRight(_:)), .resizePaneRight),
            shortcutItem("Grow Pane Up", #selector(TerminalWindowController.resizePaneUp(_:)), .resizePaneUp),
            shortcutItem("Grow Pane Down", #selector(TerminalWindowController.resizePaneDown(_:)), .resizePaneDown),
            .separator(),
        ]
        for n in 1...9 {
            windowItems.append(item(n == 9 ? "Last Tab" : "Tab \(n)",
                                    #selector(TerminalWindowController.selectTabByTag(_:)), "\(n)", C, tag: n))
        }
        windowItems += [.separator(), item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)))]
        NSApp.windowsMenu = menu("Window", windowItems)
        NSApp.windowsMenu?.delegate = self

        NSApp.helpMenu = menu("Help", [
            item("Show Onboarding", #selector(showOnboarding(_:))),
        ])
        builtShortcuts = Settings.shared.shortcutOverrides
        return main
    }
}

private extension NSMenuItem {
    /// Extra key equivalent for the same action without cluttering the menu.
    func hiddenAlternate() -> NSMenuItem {
        isHidden = true
        allowsKeyEquivalentWhenHidden = true
        return self
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
