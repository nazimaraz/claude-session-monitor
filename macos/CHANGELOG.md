# Changelog

## Unreleased

### Added

- Remote Control sessions on your other computers, in a group of their own in the menu
  (tag **RC**). They count in the menu bar and notify like the others, and a click opens the
  session on claude.ai. The app finds them in the list the Claude desktop app saves on this
  Mac, so they update only while the Claude app is open. Nothing is sent over the network.
  **Show Remote Control sessions** in Preferences turns them off.
- Background work in the menu, as in the Linux version: under each session, its running
  background commands, monitors and subagents, with their descriptions and how long they
  have run. An idle session with background work says `in background`. In the menu bar such a
  session counts as working, and with nothing else working the activity shows it
  (`Background command  1m 21s`, `3 background tasks  6m 55s`). The hook now also handles
  `SubagentStart` and `SubagentStop`; the app updates its hook entries at the next launch.

### Fixed

- A Claude desktop session started from an environment is now called after the environment
  in the menu and in notifications, not after the folder it runs in. A session started with
  neither an environment nor a folder is called `This computer`, as in the app, not
  `scratch-<date>-<id>`.
- A session whose turn ended on an API error, such as reaching the 5-hour usage limit, no
  longer stays `working`. Claude Code sends `StopFailure` instead of `Stop` then; the hook
  now handles it, and a subagent that failed this way is removed from the background work.
- A turn you interrupt (Esc, or the stop button in the Claude app) no longer stays
  `working`. Claude Code sends no hook event for that, so the app reads the end of the
  session's transcript, whose path the hook now records. An interrupted turn shows as idle
  and doesn't notify as finished.
- Hooks that run at the same time no longer overwrite each other's changes to a session.

## 1.3.1 — 2026-12-06

### Fixed

- A finished background task no longer shows as the last prompt. Claude Code submits its
  `<task-notification>` as a prompt, which turned the "finished in …" notification and the
  menu subtitle into that markup; the hook now keeps the last prompt you wrote.
- An `auth_success` notification (Claude Code reporting a login) no longer marks the session
  as waiting.

### Changed

- `csm-simulate.sh` moved to `scripts/` at the repository root and is shared with the Linux
  version.

## 1.3.0 — 2026-12-04

### Added

- Colored counts in the menu bar: blue for sessions that finished since you last looked
  (cleared by opening that session in the Claude app or switching to its terminal, clicking
  its row, a new prompt, or **Clear finished** in the menu), orange for
  sessions waiting for you. Finished sessions show as `finished` in the menu. Colors and
  an on/off switch are in Preferences.

### Changed

- New README media: a screen recording of the menu bar and menu at work (`docs/demo.gif`)
  and a screenshot of the menu with every session state, including a finished one.
- README brought in line with the app: install and uninstall details, the connect prompt,
  menu bar activity, notification rules, the hook fields and the simulate script.
- `scripts/csm-simulate.sh` sets a tool and an APP/CLI source for its demo sessions.

## 1.2.0 — 2026-12-02

### Added

- Ready-made downloads: the **Release** workflow builds a universal (Apple Silicon + Intel)
  app for every `v*` tag and publishes it as a GitHub Release (`.dmg`, `.zip`, `SHA256SUMS`).
  The app is signed ad hoc and not notarized, so the first launch needs **Open Anyway**.
  `scripts/package.sh` does the same locally.
- Run from the disk image or a temporary location, the app offers to move itself to
  Applications before connecting, since the hooks point at it.
- **Open at login** in Preferences (and as a checkbox when connecting), for the downloaded
  app; the LaunchAgent from `install.sh` counts as on.
- The app is its own Claude Code hook handler (`ClaudeSessionMonitor --hook`), replacing
  `hooks/csm-hook.sh`: no `jq` or bash script needed, and each event takes about half the
  time. The record format is unchanged.
- The app connects itself to Claude Code: at launch it asks before adding its hooks to
  `settings.json` (backed up first; only our entries are touched), the menu shows
  **Connect to Claude Code…** until it is connected, and **Preferences › Claude Code** has
  Connect / Disconnect. Hooks of earlier versions, or for an older app location, are
  replaced at launch. `--install-hooks` / `--uninstall-hooks` do the same from the command
  line.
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

- `install.sh` no longer needs `jq`; it lets the app write the hooks and deletes the old hook
  script. `--hooks-only` is gone (the hooks are the app). `uninstall.sh` asks the app to
  remove its hooks.
- The hook log is on while `~/.cache/claude-session-monitor/csm-hook.log` exists, since the
  app now owns the hook command in `settings.json`.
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
