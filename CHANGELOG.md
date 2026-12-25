# Changelog

## 1.7.0

- Smarter inline suggestions as you type: fuzzy file matching, git branches and changed files, project tasks (npm, make, just, cargo and swift), frequent `cd` folders, SSH hosts, running processes, environment variables and CLI flags
- Inline history completions appear as ghost text while you type (→ to accept, ⌥→ for the next word), plus a fuzzy history search picker with ⇧⌘R
- Hold ⌘ and hover over file paths, hex colors or timestamps to preview them, and ⌘-click `file:line` paths to open them
- Click status bar items to copy or interrupt the running command, jump to parent folders, switch git branches or open remotes, and see how long a command has been running
- Ctrl-C now stops high-output commands like `yes` right away instead of lagging behind buffered output
- Press Backspace in Settings → Shortcuts to clear a shortcut instead of resetting it to the default
- Bash shell integration now reports command start and exit codes
- Fixed keyboard pane resizing in nested splits, git branch flickering in the status bar, iTerm2 light theme imports, onboarding theme selection and other bugs

## 1.6.0

- Each pane now has its own command history, so ↑ only shows what you typed in that pane, even after reopening bterm
- Get a notification when a long command finishes or a pane you're not looking at rings the bell
- New profiles: open a tab in a folder you choose, and run a command in it if you like
- New Shortcuts page in Settings to change the keys for menu actions
- Reopen the last tab you closed, with its output, using ⇧⌘T
- Zoom a pane to fill the tab with ⇧⌘↩, move it to its own tab or window, or resize it from the keyboard
- Import iTerm2 color schemes, and use separate light and dark themes that follow your Mac's appearance
- Jump between prompts with ⇧⌘↑ and ⇧⌘↓, select a command's output and see its exit code. Copy the shell integration snippet from Settings to turn this on
- Right-click a pane for a menu of common actions
- bterm asks before pasting several lines that would run as commands
- Save everything in a pane to a text file from the command palette
- Open folders from bterm:// links or the command line
- New settings for scrollback, padding, the bell sound, copy on select, middle-click paste and the status bar
- The status bar marks a git branch that has uncommitted changes
- Choose from every monospaced font on your Mac
- ⌘⌫ clears the line you're typing, and ⌘↑ and ⌘↓ scroll
- A pane now stays open with its exit status when its shell stops with an error
- Tabs that don't fit now go into a menu instead of under the buttons
- Better support for VoiceOver and Reduce Motion
- Restored windows come back at the right size, with long lines wrapped correctly

## 1.5.0

- Files and folders are suggested as you type a path, with icons for each file type. Press Tab to complete
- Your windows and tabs are now saved as you go, so they come back even if bterm is force quit

## 1.4.2

- Redesigned the installer
- bterm is now notarized by Apple, so it opens without a security warning

## 1.4.1

- New Finder services: right-click a folder, then Services, to open it in a new bterm window or tab

## 1.4.0

- New setting to choose how much inactive split panes are dimmed, or turn dimming off
- Added a welcome screen on first launch to pick a theme, font and cursor
- Option to hide the "Restored session" line above restored output
- Redesigned the quit and close confirmations

## 1.3.1

- Restored full-screen commands no longer show up in other tabs' history

## 1.3.0

- Restore windows, tabs, splits, folders and scrollback at launch
- Optionally rerun full-screen commands like Claude and other TUIs when restoring a session
- Double-click a tab to rename it, or use the new right-click menu

## 1.2.1

- Windows, tabs and scrollback reopen where you left off
- Double-click a tab to rename it
- New right-click menu on tabs
- Fixed window controls jumping when switching tabs

## 1.2.0

- Automatic updates

## 1.1.0

- Drag a tab out into its own window, or onto another window

## 1.0.0

- First release
