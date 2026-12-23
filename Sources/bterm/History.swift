import Foundation

/// Gives every pane its own command history, so ↑ only brings back what was typed in that pane.
///
/// Each pane's shell keeps its history in a file named after the pane, which the saved session
/// remembers. Commands are still added to the shell's usual history file as well, so they reach
/// other terminals and outlive the pane. Shells other than zsh and bash are left alone.
enum PaneHistory {
    private static var directory: URL { Session.directory.appendingPathComponent("history", isDirectory: true) }
    private static var zshDirectory: URL { Session.directory.appendingPathComponent("zsh", isDirectory: true) }

    /// The history file belonging to pane `id`.
    static func fileURL(for id: String) -> URL { directory.appendingPathComponent(id) }

    /// What to add to the environment of `shell` (a name such as "zsh") for the pane `id`.
    static func environment(id: String, shell: String, base: [String: String]) -> [String: String] {
        guard shell == "zsh" || shell == "bash", prepared else { return [:] }
        let file = directory.appendingPathComponent(id).path
        if shell == "bash" {
            // bash reads HISTFILE after its startup files, and leaves an inherited one alone.
            // It saves the pane's file itself when it exits; this copies each new command to the
            // usual file (`history -a` is no help: macOS's bash 3.2 skips lines with it).
            let sync = #"""
            if [ "$HISTFILE" = "$BTERM_HISTFILE" ]; then
              _bterm_new=$(HISTTIMEFORMAT= history 1)
              [ -n "${_bterm_last+x}" ] && [ "$_bterm_new" != "$_bterm_last" ] &&
                printf '%s\n' "${_bterm_new#*[0-9][ *] }" >> ~/.bash_history
              _bterm_last=$_bterm_new
            fi
            """#
            let prompt = base["PROMPT_COMMAND"].flatMap { $0.isEmpty ? nil : $0 }
            return ["HISTFILE": file, "BTERM_HISTFILE": file,
                    "PROMPT_COMMAND": prompt.map { sync + "\n" + $0 } ?? sync]
        }
        // macOS's /etc/zshrc sets HISTFILE itself, so zsh starts from bterm's own .zshenv, which
        // hands over to the user's files and switches history once they have all run.
        var env = ["ZDOTDIR": zshDirectory.path, "BTERM_HISTFILE": file]
        if let own = base["ZDOTDIR"], !own.isEmpty { env["BTERM_ZDOTDIR"] = own }
        return env
    }

    /// Deletes the history of panes that no longer exist.
    static func prune(keeping ids: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where !ids.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Whether the folders and the zsh startup file are in place; written once per launch.
    private static let prepared: Bool = {
        do {
            for dir in [directory, zshDirectory] {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            }
            try zshenv.write(to: zshDirectory.appendingPathComponent(".zshenv"), atomically: true, encoding: .utf8)
            return true
        } catch {
            return false
        }
    }()

    private static let zshenv = #"""
    # Written by bterm at launch. Gives each pane its own history, then gets out of the way.
    if [[ -n "$BTERM_ZDOTDIR" ]]; then
      export ZDOTDIR="$BTERM_ZDOTDIR"
    else
      unset ZDOTDIR
    fi
    _bterm_histfile="$BTERM_HISTFILE"
    unset BTERM_ZDOTDIR BTERM_HISTFILE

    if [[ -o interactive && -n "$_bterm_histfile" ]]; then
      # At the first prompt, after every startup file has had its say about history.
      _bterm_history_start() {
        precmd_functions=(${precmd_functions:#_bterm_history_start})
        # Saving history is turned off: leave it off.
        [[ -n "$HISTFILE" && "${SAVEHIST:-0}" -gt 0 ]] || return 0
        _bterm_shared_histfile="$HISTFILE"
        # Sharing between shells is what this replaces; keep the timestamps it implies.
        [[ -o share_history ]] && setopt extended_history
        unsetopt share_history inc_append_history inc_append_history_time
        fc -p "$_bterm_histfile" "$HISTSIZE" "$SAVEHIST"
        precmd_functions+=(_bterm_history_save)
        preexec_functions+=(_bterm_history_save)
      }
      # Adds new commands to the usual history file, and keeps the pane's own up to date.
      _bterm_history_save() {
        [[ "$HISTFILE" == "$_bterm_histfile" ]] || return 0
        fc -AI "$_bterm_shared_histfile"
        fc -W "$_bterm_histfile"
      }
      typeset -ga precmd_functions preexec_functions
      precmd_functions+=(_bterm_history_start)
    fi

    [[ -r "${ZDOTDIR:-$HOME}/.zshenv" ]] && source "${ZDOTDIR:-$HOME}/.zshenv"
    true
    """#
}
