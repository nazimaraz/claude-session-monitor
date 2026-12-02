# Changelog

## Unreleased

### Added

- Menu bar activity: while a session works, the menu bar shows a small walking pixel robot,
  what the session is doing ("Running command", "Editing", "Thinking"…) and how long the
  turn has run, e.g. "Running command  18m 43s". "+N" counts other working sessions. A
  waiting session still switches to the orange icon. Turn it off with "Show activity in
  the menu bar" in Preferences, or hide just the clock with "Show how long the turn has
  run". With Reduce Motion on, the animation stands still.
- Choice of menu bar animation in Preferences, with a live preview: Robot (default),
  Claude mascot, Bouncing dots, Equalizer, Spinner, Pulse and Sparkle.
- Animation color: black/white like the menu bar (default), the system accent color, Claude
  orange, one of eight system colors, or a custom color.
- `PreToolUse` hook: records the running tool (`tool`), which `PostToolUse` clears.
  Re-run `./install.sh` to add it to `settings.json`.

- Menu rows end with an **APP** or **CLI** tag: whether the session runs in the Claude
  desktop app or in a terminal/editor. The hook records `CLAUDE_CODE_ENTRYPOINT` as
  `entrypoint`; older records fall back to the desktop app's session files.

### Changed

- Working rows in the menu show the activity ("running command") instead of "working".
- Menu rows are redrawn as two-line rows: project and title on the first line with the time
  and the APP/CLI tag pinned to the menu's right edge, the state and last prompt below. The
  state dot shows again on recent macOS.
- Prompts in the menu and notifications drop the desktop app's markup around pasted text
  (`<pasted_content …>`).

## 1.1.0 — 2026-12-02

### Added

- Preference to limit how many sessions the menu shows. "Show all sessions in the menu" is
  on by default; turn it off to show a fixed number (1–999, default 10). Waiting and working
  sessions come first, then the most recently active idle ones; the rest are summarised as
  "+N more". The badge still counts every active session.
- App icon, used by Finder and notifications. `app/make-icon.swift` renders it, and
  `app/build.sh` rebuilds it when that file changes.

### Changed

- Bundle id is now `local.claude-session-monitor.menubar` (was `local.claude-session-monitor`).
  The UserDefaults domain and the LaunchAgent label/path follow the new id.
- `install.sh` migrates from the old id: it removes the old LaunchAgent, copies the old
  preferences into the new domain (and deletes the old domain only after the copy is
  verified), and registers the installed app with LaunchServices.
- `uninstall.sh` removes the login item and preferences under both the old and the new id.

## 1.0.0 — 2026-12-02

- First release: menu bar app, Claude Code hooks, install/uninstall scripts and a
  session simulator for UI testing.
