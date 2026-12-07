# Changelog — Linux (GNOME Shell extension)

The macOS app has its own [CHANGELOG](../macos/CHANGELOG.md). Linux releases are tagged
`linux-v<version>`, matching `version-name` in `extension/metadata.json`.

## 1.0.0 — 2026-12-07

First Linux release: a GNOME Shell 46–50 extension with the same features and settings as
the macOS app 1.3.1.

### Added

- Top bar item: the number of working sessions, orange (waiting) and blue (finished since
  you last looked) counts, and a choice of nine icons with filled variants while something
  runs.
- Top bar activity while a session works: one of seven animations (robot, Claude mascot,
  bouncing dots, equalizer, spinner, pulse, sparkle) in a color of your choice, what the
  session is doing and how long the turn has run.
- Menu of live sessions (waiting, working, idle), with the project, the Claude desktop app
  session title, time in the current state, the last prompt or permission message, and an
  APP/CLI tag. Clicking a row opens that session in the Claude desktop app
  (`claude://` link) or focuses the terminal window that runs it.
- Notifications when a session finishes (after a minimum turn length) or needs your input,
  skipped while its window is focused; mute from the menu.
- Preferences (Adw) for all of the above, and the same keys through `gsettings`.
- Connect / Disconnect: the extension installs and repairs its Claude Code hooks itself, or
  `install.sh` does it. The hook is a bash script using `jq`.
- Ready-made downloads: the **Release Linux** workflow publishes a `.tar.gz` (installer,
  hook and extension) and a `.shell-extension.zip` for `gnome-extensions install` for every
  `linux-v*` tag. `linux/scripts/package.sh` does the same locally.
