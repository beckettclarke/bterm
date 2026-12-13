import AppKit
import UserNotifications

/// Snippets that make a shell tell bterm where its prompts and commands are (OSC 133 and 7):
/// ⇧⌘↑/↓ then jump between commands, a command's exit code shows in the status bar, and
/// notifications time commands exactly.
enum ShellIntegration {
    static let zsh = """
    # bterm: prompt marks (\(Shortcut.previousPrompt.label) /\(Shortcut.nextPrompt.label) jump between commands),
    # exit codes in the status bar and exact timing for notifications. Add to ~/.zshrc.
    autoload -Uz add-zsh-hook
    _bterm_precmd() {
      local code=$?
      [ -n "$_bterm_cmd" ] && printf '\\e]133;D;%s\\e\\\\' "$code"
      _bterm_cmd=
      printf '\\e]133;A\\e\\\\'
      printf '\\e]7;file://%s%s\\e\\\\' "$HOST" "${PWD// /%20}"
    }
    _bterm_preexec() { _bterm_cmd=1; printf '\\e]133;C\\e\\\\' }
    add-zsh-hook precmd _bterm_precmd
    add-zsh-hook preexec _bterm_preexec
    """

    static let bash = """
    # bterm: prompt marks (\(Shortcut.previousPrompt.label) /\(Shortcut.nextPrompt.label) jump between commands)
    # and exit codes in the status bar. Add to ~/.bashrc.
    __bterm_prompt_command() {
      local code=$?
      [ -n "$_BTERM_CMD" ] && printf '\\e]133;D;%s\\e\\\\' "$code"
      _BTERM_CMD=
      printf '\\e]133;A\\e\\\\'
      printf '\\e]7;file://%s%s\\e\\\\' "$HOSTNAME" "${PWD// /%20}"
    }
    PROMPT_COMMAND="__bterm_prompt_command${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
    """

    /// Puts the snippet on the clipboard and shows where it goes.
    static func copy(_ snippet: String, shell: String, in window: TerminalWindowController?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snippet, forType: .string)
        window?.showToast("\(shell) snippet copied · add it to ~/\(shell == "zsh" ? ".zshrc" : ".bashrc")", symbol: "doc.on.doc")
    }
}

/// System notifications for things that happen while the user is looking elsewhere.
enum Notifier {
    /// Asks the system once, the first time bterm has something to report.
    static func requestPermission() {
        guard isBundled else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    /// Posts a notification unless the user has turned them off for bterm.
    static func post(title: String, body: String) {
        guard isBundled else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// The notification center needs a bundle identifier, which a bare development binary lacks.
    private static var isBundled: Bool { Bundle.main.bundleIdentifier != nil }
}
