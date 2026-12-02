# Changelog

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
