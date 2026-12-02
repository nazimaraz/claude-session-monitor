# Claude Session Monitor (macOS)

A menu bar app that lists the Claude Code sessions currently running on your Mac,
shows their state (working / waiting / idle), and notifies you when a session finishes
or needs your input.

> **Unofficial. Not affiliated with Anthropic.** This is a community tool.

This is the macOS version of the GNOME Shell extension of the same name. The hooks, data
directory and JSON format are identical. The GNOME panel indicator is replaced by a native
Swift menu bar app.

| | GNOME version | macOS version |
|---|---|---|
| UI | Shell extension (`claude-session-monitor@local`) | Menu bar app `~/Applications/Claude Session Monitor.app` |
| Watching | `Gio.FileMonitor` | kqueue (`DispatchSource` vnode) |
| Settings | GSettings `org.gnome.shell.extensions.claude-session-monitor` | UserDefaults domain `local.claude-session-monitor.menubar` |
| Notifications | `MessageTray` | `UNUserNotificationCenter` (falls back to `osascript`) |
| Autostart | — | LaunchAgent `~/Library/LaunchAgents/local.claude-session-monitor.menubar.plist` |

## Requirements

- macOS 13 or later (tested on macOS 27, Apple Silicon)
- `jq` (`brew install jq`)
- Swift compiler to build the app: Xcode or the Command Line Tools (`xcode-select --install`)

## Install

```bash
./install.sh
```

This does four things:

1. Copies `hooks/csm-hook.sh` to `~/.local/share/claude-session-monitor/`.
2. Merges the hook entries into `~/.claude/settings.json` (or `$CLAUDE_CONFIG_DIR/settings.json`).
   - It backs up the file first (`settings.json.csm-backup-<timestamp>`).
   - It never touches your other settings or hooks.
   - It is idempotent: running it twice adds nothing.
3. Builds the app with `swiftc` and installs it to `~/Applications/Claude Session Monitor.app`.
4. Adds a LaunchAgent so the app starts at login, and starts it now.

Options:

- `--no-login-item`: install without the LaunchAgent.
- `--hooks-only`: install only the hook script and the settings entries.

The first time the app starts, macOS asks whether "Claude Session Monitor" may send
notifications. If you missed or declined the prompt, macOS won't ask again. Turn on
**System Settings › Notifications › Claude Session Monitor › Allow notifications** instead;
Preferences shows a warning and a button for this while it is off.

Until notifications are allowed, the app falls back to `osascript` notifications. These
appear as coming from Script Editor, and clicking one opens Script Editor instead of the
session.

Sessions that were already running before you installed appear after their next prompt.
Claude Code reads the hook list when a turn starts, so a session in the middle of a long
turn keeps running without our hooks until that turn ends.

## Uninstall

```bash
./uninstall.sh
```

This removes only what `install.sh` added:

- Our hook handlers in `settings.json` (it backs the file up first; other hooks stay).
- The hook script directory.
- The app and the LaunchAgent.
- The session cache and the app's preferences.

## Usage

- **Menu bar icon:** the number next to it counts the sessions that are working or waiting.
  - The icon is dimmed when nothing is running.
  - It turns orange when a session is waiting for you.
- **Menu:** lists live sessions, waiting first, then working, then idle. Each row shows:
  - the project folder name,
  - the state and time spent in it (ticks every second while the menu is open),
  - a dim subtitle with the last prompt, or the permission message while waiting.
- **Clicking a row** (or a notification) opens that session:
  - **Sessions in the Claude desktop app (Code tab):** opens that exact session through the
    app's `claude://code/continue?session=local_…` link. The row also shows the desktop
    session title.
    - The CLI session id is mapped to the desktop id by reading the app's internal files in
      `~/Library/Application Support/Claude/claude-code-sessions/`.
    - These files are undocumented. If their format changes, the click falls back to the
      next behaviour.
  - **Sessions in a terminal:** brings the terminal app that owns the Claude process to the
    front. This is best effort: it activates the app, not the specific tab. See the TODO in
    `app/Sources/TerminalFocus.swift`.
- **Footer:** Mute notifications, Preferences…, Quit.

### Notifications

- `<project>: finished in 6m 12s` when a session goes working → idle.
- `<project>: needs your input` when a session goes to waiting.

Clicking a notification focuses that session's terminal.

### Preferences

| Key | Default | Meaning |
|---|---|---|
| `minWorkingSeconds` | 10 | Only send "finished" if the turn took at least this long |
| `notifyOnlyWhenUnfocused` | true | Skip the notification while the session's terminal is the frontmost app |
| `playSound` | true | Play the default notification sound |
| `muteNotifications` | false | Mute all notifications (also in the menu) |
| `showAllSessions` | true | Show every session in the menu. Turn off to use `maxSessions`. |
| `maxSessions` | 10 | When `showAllSessions` is off, show at most this many sessions (1–999). Waiting and working sessions come first, then the most recently active idle ones; the rest are summarised as "+N more". The badge still counts every active session. |
| `menuBarIcon` | `code` | Menu bar icon: `code`, `sparkle`, `sparkles`, `textBubble`, `bubbles`, `brain`, `stack`, `wand`, `terminal` |

You can also set these from the command line, e.g.:

```bash
defaults write local.claude-session-monitor.menubar minWorkingSeconds -int 30
```

## How it works

```
Claude Code ──hook (stdin JSON)──▶ csm-hook.sh ──atomic write──▶ ~/.cache/claude-session-monitor/sessions/<id>.json
                                                                        │ kqueue
                                                                        ▼
                                                        Claude Session Monitor.app (menu bar)
```

| Hook | Effect |
|---|---|
| `SessionStart` | create the record (`state: idle`), or refresh `pid`/`cwd` on resume/compact |
| `UserPromptSubmit` | `state: working`, `last_prompt` (80 chars), `turn_started_at` |
| `Stop` | `state: idle` |
| `Notification` | `state: waiting` and `message`. Ignores `idle_prompt`, the ~60 s "waiting for your input" nudge, so idle sessions don't all turn "waiting". |
| `PostToolUse` | `waiting → working`: a tool ran, so the permission prompt was answered. If there is no record yet, it creates one as `working`. Does nothing in other states. |
| `SessionEnd` | delete the record |

The hook always exits 0 and prints nothing. That matters because `UserPromptSubmit` stdout
would otherwise be added to Claude's context. It finds the Claude process by walking the
`$PPID` chain.

Every 30 s the app deletes records whose `pid` no longer exists. This catches sessions in a
terminal that was closed without `SessionEnd` firing. Records with a dead pid are hidden
right away.

### Record schema

```json
{
  "session_id": "6f1c…",
  "cwd": "/Users/me/Projects/api",
  "pid": 73501,
  "started_at": "2026-12-02T09:50:52Z",
  "state": "working",
  "state_since": "2026-12-02T09:55:10Z",
  "turn_started_at": "2026-12-02T09:55:10Z",
  "last_prompt": "Fix the flaky checkout e2e test",
  "message": "",
  "term_program": "iTerm.app"
}
```

`state` is one of `idle`, `working` or `waiting`. All timestamps are ISO-8601 UTC.

## Testing without Claude Code

`scripts/csm-simulate.sh` writes fake records. They use the pid of your shell, so they stay
"live" while that terminal is open:

```bash
scripts/csm-simulate.sh demo                # 4 sessions in mixed states
scripts/csm-simulate.sh set dotfiles waiting  # → "dotfiles: needs your input"
scripts/csm-simulate.sh finish build 372    # → "build: finished in 6m 12s"
scripts/csm-simulate.sh dead ghost          # dead pid: hidden now, deleted within 30 s
scripts/csm-simulate.sh list
scripts/csm-simulate.sh clear
```

To test against a scratch directory instead of the real one:

```bash
pkill -x ClaudeSessionMonitor
open --env CSM_DATA_DIR=/tmp/csm-test --env CSM_DEBUG=1 --stderr /tmp/csm.log "app/build/Claude Session Monitor.app"
CSM_DATA_DIR=/tmp/csm-test scripts/csm-simulate.sh demo
```

To try the hook by hand:

```bash
printf '%s' '{"hook_event_name":"UserPromptSubmit","session_id":"t1","cwd":"/tmp/x","prompt":"hello"}' \
  | CSM_DATA_DIR=/tmp/csm-test hooks/csm-hook.sh && cat /tmp/csm-test/t1.json
```

## Debugging

- App log, live:

  ```bash
  log stream --predicate 'process == "ClaudeSessionMonitor"'
  ```

  You can also filter on `csm:` in Console.app.
- When the app is started by the login item, its log (startup, notification permission
  status, errors) goes to `~/.cache/claude-session-monitor/app.log`.
- Verbose app log to a file: launch the app with `CSM_DEBUG=1` as shown above. It logs every
  reload, notify/skip decision and prune.
- Hook log: add `CSM_DEBUG=1` to the hook command in `settings.json`, then:

  ```bash
  tail -f ~/.cache/claude-session-monitor/csm-hook.log
  ```

- Rebuild after editing the Swift sources:

  ```bash
  app/build.sh && ./install.sh
  ```

## Layout

```
hooks/csm-hook.sh          hook script (bash + jq)
scripts/csm-simulate.sh    fake session records for UI testing
install.sh / uninstall.sh
app/build.sh               swiftc → app/build/Claude Session Monitor.app (ad-hoc signed)
app/Info.plist             LSUIElement menu bar app, bundle id local.claude-session-monitor.menubar
app/Sources/
  main.swift               NSApplication bootstrap (accessory, no Dock icon)
  AppDelegate.swift        wiring, state-transition → notification logic, teardown
  SessionStore.swift       kqueue directory watch, decoding, 30 s pruning
  StatusController.swift   NSStatusItem, badge, menu, 1 s ticker while open
  Notifier.swift           UNUserNotificationCenter + osascript fallback
  Preferences.swift        UserDefaults keys + SwiftUI preferences window
  TerminalFocus.swift      find/focus the terminal owning a pid (best effort, TODO)
  Session.swift            record model, date/duration helpers, logging
```
