# Claude Session Monitor (macOS)

A menu bar app that lists the Claude Code sessions currently running on your Mac,
shows their state (working / waiting / idle), and notifies you when a session finishes
or needs your input.

> **Unofficial. Not affiliated with Anthropic.** This is a community tool.

<p>
  <img src="docs/menu.png" alt="The menu listing four sessions: one waiting, two working, one idle" width="304">
</p>
<p>
  <img src="docs/notification.png" alt="Notification: build: finished in 6m 13s" width="343">
</p>

<sub>Screenshots show fake sessions from `scripts/csm-simulate.sh demo`.</sub>

## Requirements

- macOS with Apple Silicon. It has only been tried on **macOS 27 on Apple Silicon**. The
  build targets macOS 13 and later, and the build script uses the host's architecture, but
  Intel Macs and macOS versions before 27 have not been tried.
- Swift compiler to build the app: Xcode or the Command Line Tools (`xcode-select --install`)

Nothing else: the app is its own Claude Code hook handler, so no `jq`, Node or scripts.

There is no prebuilt or notarized download yet. `install.sh` compiles the app from source
with `swiftc` and signs it ad hoc (`codesign --sign -`) on your machine.

## Install

```bash
./install.sh
```

This does three things:

1. Builds the app with `swiftc` and installs it to `~/Applications/Claude Session Monitor.app`.
2. Connects it to Claude Code: adds the hook entries to `~/.claude/settings.json` (or
   `$CLAUDE_CONFIG_DIR/settings.json`). Each entry runs the app itself
   (`"…/ClaudeSessionMonitor" --hook`).
   - It backs up the file first (`settings.json.csm-backup-<timestamp>`).
   - It never touches your other settings or hooks.
   - It is idempotent: running it twice adds nothing.
   - It replaces the `csm-hook.sh` entries of earlier versions and deletes that script.
3. Adds a LaunchAgent so the app starts at login, and starts it now.

Options:

- `--no-login-item`: install without the LaunchAgent.

### Connecting from the app

The app can do step 2 on its own. If it starts without its hooks in place, it asks
**Connect to Claude Code?** first, and the menu shows **Connect to Claude Code…** until it is
connected. **Preferences › Claude Code** shows the state and has **Connect** / **Disconnect**.
If the app moves, it updates the hook entries to its new location at its next launch.

Delete the app only after **Disconnect** (or `./uninstall.sh`); otherwise Claude Code keeps
calling a hook that no longer exists.

The first time the app starts, macOS asks whether "Claude Session Monitor" may send
notifications. If you missed or declined the prompt, macOS won't ask again. Turn on
**System Settings › Notifications › Claude Session Monitor › Allow notifications** instead;
Preferences shows a warning and a button for this while it is off.

Until notifications are allowed, the app falls back to `osascript` notifications. These
appear as coming from Script Editor, and clicking one opens Script Editor instead of the
session.

## Uninstall

```bash
./uninstall.sh
```

This removes only what `install.sh` and the app added:

- Our hook handlers in `settings.json` (it backs the file up first; other hooks stay).
- The hook script of earlier versions, if still there.
- The app and the LaunchAgent.
- The session cache and the app's preferences.

## Usage

- **Menu bar icon:** the number next to it counts the sessions that are working or waiting.
  - The icon is dimmed when nothing is running.
  - It turns orange when a session is waiting for you.
  - While a session works, a small walking robot replaces the icon, followed by what the
    session is doing and how long the turn has run (`Running command  18m 43s`). Turn this
    off with **Show activity in the menu bar** in Preferences, or hide only the time with
    **Show how long the turn has run**. **Animation** picks the style: Robot, Claude mascot, Bouncing dots,
    Equalizer, Spinner, Pulse or Sparkle; **Animation color** paints it (menu bar
    black/white by default, the accent color, Claude orange, a system color or a custom one).
- **Menu:** lists live sessions, waiting first, then working, then idle. Each row shows:
  - the project folder name,
  - the state and time spent in it (ticks every second while the menu is open),
  - a dim subtitle with the last prompt, or the permission message while waiting,
  - an **APP** or **CLI** tag: the Claude desktop app, or a terminal/editor (VS Code and
    other editors count as CLI).
- **Clicking a row** (or a notification) opens that session:
  - **Sessions in the Claude desktop app (Code tab):** opens that exact session through the
    app's `claude://code/continue?session=local_…` link. The row also shows the desktop
    session title. If that fails, it falls back to the terminal behaviour below.
  - **Sessions in a terminal:** brings the terminal app that owns the Claude process to the
    front.

  See [Known limitations](#known-limitations) for how far both of these go.
- **Footer:** Mute notifications, Preferences…, Quit.

### Notifications

- `<project>: finished in 6m 12s` when a session goes working → idle.
- `<project>: needs your input` when a session goes to waiting.

Clicking a notification opens that session, the same way as clicking its row.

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
Claude Code ──hook (stdin JSON)──▶ ClaudeSessionMonitor --hook ──atomic write──▶ ~/.cache/claude-session-monitor/sessions/<id>.json
                                                                                        │ kqueue
                                                                                        ▼
                                                                        Claude Session Monitor.app (menu bar)
```

| Hook | Effect |
|---|---|
| every event | `entrypoint` from `CLAUDE_CODE_ENTRYPOINT` (`cli`, `claude-desktop`, `vscode`…), when Claude Code sets it |
| `SessionStart` | create the record (`state: idle`), or refresh `pid`/`cwd` on resume/compact |
| `UserPromptSubmit` | `state: working`, `last_prompt` (80 chars), `turn_started_at` |
| `Stop` | `state: idle` |
| `Notification` | `state: waiting` and `message`. Ignores `idle_prompt`, the ~60 s "waiting for your input" nudge, so idle sessions don't all turn "waiting". |
| `PreToolUse` | `tool`: the tool about to run (shown as "Running command", "Editing"…). Also `waiting → working`, and creates a `working` record if there is none. An idle session stays idle. |
| `PostToolUse` | clears `tool`. Also `waiting → working`: a tool ran, so the permission prompt was answered. If there is no record yet, it creates one as `working`. |
| `SessionEnd` | delete the record |

The hook is the app's own executable run with `--hook`: it handles the event and exits
without starting the menu bar app (about 15 ms). It always exits 0 and prints nothing. That
matters because `UserPromptSubmit` stdout would otherwise be added to Claude's context. It
finds the Claude process by walking up the parent-process chain.

Every 30 s the app deletes records whose `pid` no longer exists. This catches sessions in a
terminal that was closed without `SessionEnd` firing. Records with a dead pid are hidden
right away.

### Platform details

| | |
|---|---|
| App | `~/Applications/Claude Session Monitor.app`, bundle id `local.claude-session-monitor.menubar` |
| Watching | kqueue (`DispatchSource` vnode) on the sessions directory |
| Settings | UserDefaults domain `local.claude-session-monitor.menubar` |
| Notifications | `UNUserNotificationCenter` (falls back to `osascript`) |
| Autostart | LaunchAgent `~/Library/LaunchAgents/local.claude-session-monitor.menubar.plist` |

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

## Privacy

- **Nothing is sent over the network.** Neither the hook nor the app makes network
  requests. Everything stays in files on your Mac.
- **What the hook stores:** one plain-text JSON file per session in
  `~/.cache/claude-session-monitor/sessions/` (the [record schema](#record-schema) above).
  It holds:
  - the first 80 characters of your latest prompt,
  - the session's working directory and the Claude process id,
  - the session id, state and timestamps, the terminal program name, and the text of the
    last Claude Code notification (for example a permission request).

  The files are not encrypted. Records are deleted when a session ends, or within 30 s once
  its process is gone.
- **Logs:** the app logs project folder names and notification titles (not prompts) to the
  macOS unified log. When started by the login item, the same lines go to
  `~/.cache/claude-session-monitor/app.log`. The hook only logs when you set `CSM_DEBUG=1`.
- **Reads:** to open Claude desktop sessions, the app reads (never writes) the desktop app's
  session index in `~/Library/Application Support/Claude/claude-code-sessions/`.
- **Removal:** `uninstall.sh` deletes `~/.cache/claude-session-monitor/`, including all
  session records and logs.

## Known limitations

- **Terminal sessions:** clicking a row or a notification brings the terminal *app* to the
  front, not the tab or window running the session. Sessions inside tmux, screen or ssh may
  not find a terminal at all. See the TODO in `app/Sources/TerminalFocus.swift`.
- **Claude desktop app sessions:** mapping a CLI session to its desktop session relies on
  the desktop app's internal, undocumented files in
  `~/Library/Application Support/Claude/claude-code-sessions/`. If their format changes, the
  desktop title disappears and the click falls back to focusing the app that owns the
  process.
- **Sessions started before installing** appear after their next prompt. Claude Code reads
  the hook list when a turn starts, so a session in the middle of a long turn keeps running
  without the hooks until that turn ends.
- **Notifications before permission:** until macOS allows notifications for the app, the
  `osascript` fallback is used. Those notifications appear as coming from Script Editor,
  and clicking one opens Script Editor.
- **Tested setup:** only macOS 27 on Apple Silicon (see [Requirements](#requirements)).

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
  | CSM_DATA_DIR=/tmp/csm-test "app/build/Claude Session Monitor.app/Contents/MacOS/ClaudeSessionMonitor" --hook \
  && cat /tmp/csm-test/t1.json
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
- Hook log: the hook writes to `csm-hook.log` whenever that file exists. Create it to turn
  logging on, delete it to turn it off:

  ```bash
  touch ~/.cache/claude-session-monitor/csm-hook.log
  tail -f ~/.cache/claude-session-monitor/csm-hook.log
  ```

- Rebuild after editing the Swift sources:

  ```bash
  app/build.sh && ./install.sh
  ```

## Layout

```
scripts/csm-simulate.sh    fake session records for UI testing
install.sh / uninstall.sh
app/build.sh               swiftc → app/build/Claude Session Monitor.app (ad-hoc signed)
app/make-icon.swift        renders the app icon (AppIcon.icns) at build time
app/Info.plist             LSUIElement menu bar app, bundle id local.claude-session-monitor.menubar
app/Sources/
  main.swift               NSApplication bootstrap (accessory, no Dock icon); --hook,
                           --install-hooks, --uninstall-hooks command-line modes
  HookHandler.swift        the hook: stdin JSON → session record
  HookInstaller.swift      adds/removes our entries in settings.json; first-launch prompt
  AppDelegate.swift        wiring, state-transition → notification logic, teardown
  SessionStore.swift       kqueue directory watch, decoding, 30 s pruning
  StatusController.swift   NSStatusItem, badge, menu, menu bar activity, 1 s ticker while open
  SessionRowView.swift     one menu row (custom view: time and APP/CLI tag at the right edge)
  ActivitySprite.swift     menu bar animations and their colors
  DesktopSessions.swift    maps sessions to the Claude desktop app's own session files
  Notifier.swift           UNUserNotificationCenter + osascript fallback
  Preferences.swift        UserDefaults keys + SwiftUI preferences window
  TerminalFocus.swift      find/focus the terminal owning a pid (best effort, TODO)
  Session.swift            record model, date/duration helpers, logging
```

## License

[MIT](LICENSE) © 2026 nazimaraz
