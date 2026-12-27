# Claude Session Monitor — macOS

> Looking for Linux? See [`linux/`](../linux/README.md). Overview: [main README](../README.md).

A menu bar app that lists the Claude Code sessions currently running on your Mac,
shows what each one is doing, and notifies you when a session finishes or needs your input.

> **Unofficial. Not affiliated with Anthropic.** This is a community tool.

<p>
  <img src="docs/demo.gif" alt="Screen recording of the menu bar: the walking robot shows Thinking, then Running command with the turn's time; a session finishes and a blue count appears; the menu opens with the highlight moving over the rows, the finished one shown in blue; a session asks for permission, the icon turns orange with an orange count and the row moves to the top; Clear finished removes the blue count" width="800">
</p>
<p>
  <img src="docs/menu.png" alt="The menu listing five sessions: api-server waiting and web-frontend running a command (both APP), infra editing, build finished in blue and dotfiles idle (all CLI), each with its time and tag at the right edge, then Clear finished (1)" width="386">
</p>
<p>
  <img src="docs/notification.png" alt="Notification: build: finished in 6m 13s" width="343">
</p>

## Requirements

- macOS 13 or later, Apple Silicon or Intel.
- Claude Code (the CLI, or the Code tab of the Claude desktop app).

So far the app has only been tried on macOS 27 on Apple Silicon. Intel Macs and older
macOS versions are untested.

## Install

### Download

1. Download `ClaudeSessionMonitor-<version>.dmg` from
   [Releases](https://github.com/nazimaraz/claude-session-monitor/releases/latest), open it, and
   drag **Claude Session Monitor** into **Applications**.
2. Open it from Applications. The app is signed ad hoc, not notarized by Apple, so macOS
   blocks the first launch: open **System Settings › Privacy & Security**, scroll down and
   click **Open Anyway** next to "Claude Session Monitor", then confirm. This is needed once.
3. The app asks **Connect to Claude Code?** Click **Connect**. Leave **Open Claude Session
   Monitor at login** checked to have it start with your Mac.

Started from the disk image or from Downloads before moving it, the app offers to move
itself to Applications first (`/Applications`, or `~/Applications` if that isn't writable):
Claude Code runs it for every session, so it needs a permanent place.

### Build from source

Needs the Swift compiler: Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./install.sh
```

This does three things:

1. Builds the app with `swiftc` (signed ad hoc on your machine, so macOS doesn't block it)
   and installs it to `~/Applications/Claude Session Monitor.app`.
2. Connects it to Claude Code: adds the hook entries to `~/.claude/settings.json` (or
   `$CLAUDE_CONFIG_DIR/settings.json`), one per event in the [hook table](#how-it-works).
   Each entry runs the app itself (`"…/ClaudeSessionMonitor" --hook`, 5 s timeout).
   - It backs up the file first (`settings.json.csm-backup-<timestamp>`).
   - It never touches your other settings or hooks.
   - It is idempotent: running it twice adds nothing.
   - It replaces the `csm-hook.sh` entries of earlier versions and deletes that script.
3. Adds a LaunchAgent so the app starts at login, and starts it now.

Options:

- `--no-login-item`: install without the LaunchAgent (the app is started once instead).

The app can do step 2 by itself from the command line:
`ClaudeSessionMonitor --install-hooks` / `--uninstall-hooks`.

### Connecting from the app

If the app starts without its hooks in place, it asks **Connect to Claude Code?** first, and
the menu shows **Connect to Claude Code…** until it is connected. **Preferences › Claude
Code** shows the state, has **Connect** / **Disconnect**, and **Open at login**. If the app
moves, it updates the hook entries to its new location at its next launch. After **Not Now**
or **Disconnect** it no longer asks at launch; the menu item and Preferences still connect it.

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

Downloaded app: **Preferences › Claude Code › Disconnect**, then quit it and move it to the
Trash. Or run `./uninstall.sh` from a checkout, which does it all:

```bash
./uninstall.sh
```

This removes only what `install.sh` and the app added:

- Our hook handlers in `settings.json` (it backs the file up first; other hooks stay).
- The hook script of earlier versions, if still there.
- The app, from `~/Applications` and `/Applications`, with its LaunchAgent or login item.
- The session cache and the app's preferences.

The `settings.json.csm-backup-*` backups are kept.

## Usage

- **Menu bar icon:** the plain number next to it counts the sessions that are working.
  Colored counts follow it:
  - orange: sessions waiting for you (a permission prompt or a question). The icon turns
    orange too.
  - blue: sessions that finished since you last looked. In the menu they show as
    `finished` until then. A session stops counting when you look at it (for the Claude
    desktop app, open that session in the app; for a terminal, switch to the terminal app),
    click its row, or send it a new prompt. **Clear finished** in the menu clears them all.
    It doesn't count if it was on screen when it finished.

  Both colors can be changed in Preferences, and **Show counts in the menu bar** turns the
  colored counts off (the number then counts working and waiting sessions). Sessions that
  only run background work count as working here. The icon is dimmed when nothing is running
  (in the foreground or the background) or newly finished. **Menu bar icon** in Preferences
  picks the symbol.
  - While a session works, a small walking robot replaces the icon, followed by what the
    session is doing and how long the turn has run (`Running command  18m 43s`), `+N` for
    the other working sessions, and the blue finished count. The most recently started turn
    is shown. When no session works but one still runs work in the background, it shows that
    instead (`Background command  1m 21s`, `3 background tasks  6m 55s`: since the oldest
    task started), and `+N` counts those sessions too. While any session is waiting, the
    orange icon comes back instead. Turn this off with **Show activity in the menu bar** in Preferences, or hide only the time with
    **Show how long the turn has run**. **Animation** picks the style: Robot, Claude mascot, Bouncing dots,
    Equalizer, Spinner, Pulse or Sparkle; **Animation color** paints it (menu bar
    black/white by default, the accent color, Claude orange, a system color or a custom one).
- **Menu:** lists live sessions, waiting first, then working, then idle. Each row shows:
  - first line: the project folder name, then the time in the current state (ticks every
    second while the menu is open) and an **APP** or **CLI** tag at the right edge: the
    Claude desktop app, or a terminal/editor (VS Code and other editors count as CLI). A
    desktop app session shows the name of the environment it was started from instead of
    the folder (`This computer` if you picked neither), and its title,
  - second line: what it is doing (`waiting`, `running command`, `editing`, `finished`,
    `idle`…), then the last prompt, or the permission message while waiting. An idle
    session that still has work running in the background says `in background` (green),
  - then one line per background task: background commands (`run_in_background`),
    monitors and subagents, each with its description and how long it has run (up to five,
    then `+N more in background`).
- **Clicking a row** (or a notification) opens that session:
  - **Sessions in the Claude desktop app (Code tab):** opens that exact session through the
    app's `claude://code/continue?session=local_…` link. The row also shows the desktop
    session title. If that fails, it falls back to the terminal behaviour below.
  - **Sessions in a terminal:** brings the terminal app that owns the Claude process to the
    front.

  See [Known limitations](#known-limitations) for how far both of these go.
- **Footer:** Clear finished (while any session counts as finished), Mute notifications,
  Preferences…, Quit.

### Remote Control sessions

Sessions with [Remote Control](https://code.claude.com/docs/en/remote-control) on, running on
your other computers, are listed under **Remote Control** with the tag **RC**. The Claude
desktop app must be open on this Mac and signed in to the same account; nothing has to be
installed on the other computers.

- A row shows the session's title and whether it is working, idle, finished or waiting. What
  the session is running and your last prompt aren't known here. The tooltip has the model.
- A session waits when it asks for permission, or when Claude ended its turn with something
  only you can settle. The latter stops counting as waiting once you open the session, on
  any device, and then says `needs your input` until you answer.
- A finished session stops counting once you open it, on any device.
- Clicking a row opens the session on claude.ai.
- Disconnected sessions and cloud sessions are not listed. A session on this Mac with Remote
  Control on is listed once, with this Mac's sessions.

The Claude app refreshes the list every few seconds while you use it, but sometimes only
after some minutes, so remote rows can be late. The heading says how old the list is
(`updated 3m ago`), and after 15 minutes the rows are hidden until the Claude app is open
again.

### Notifications

- `<name>: finished in 6m 12s` when a session goes working → idle, if the turn took at
  least `minWorkingSeconds`. The body is the last prompt.
- `<name>: needs your input` when a session goes to waiting. The body is the permission
  message. The name is the same as in the menu.

For a Remote Control session the body only says that it is one, and neither is sent when you
already have the session open.

Neither is sent while the session's terminal (or the Claude app) is the frontmost app,
unless `notifyOnlyWhenUnfocused` is off. A newer notification for a session replaces the
older one. Clicking a notification opens that session, the same way as clicking its row.
**Send test notification** in Preferences shows a sample.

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
| `showActivity` | true | Show the animation and what the session is doing in the menu bar while a session works |
| `showActivityTime` | true | Show how long the turn has run after the activity label |
| `activityAnimation` | `robot` | Menu bar animation: `robot`, `mascot`, `dots`, `bars`, `spinner`, `pulse`, `sparkle` |
| `activityColor` | `system` | Animation color: `system` (menu bar black/white), `accent`, `claude`, `orange`, `red`, `pink`, `purple`, `blue`, `teal`, `green`, `yellow`, `custom` |
| `activityCustomColor` | `#D97757` | The color used when `activityColor` is `custom`, as `#RRGGBB` |
| `showBadges` | true | Show colored counts in the menu bar for waiting sessions and for sessions that finished since you last looked |
| `waitingBadgeColor` | `orange` | Color of the waiting count, the icon while a session waits, and waiting rows: `accent`, `claude`, `orange`, `red`, `pink`, `purple`, `blue`, `teal`, `green`, `yellow` |
| `finishedBadgeColor` | `blue` | Color of the finished count and of finished rows; same values as `waitingBadgeColor` |
| `hooksDeclined` | false | Set by **Not Now** or **Disconnect**: don't ask to connect at launch. **Connect** clears it. |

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
| every event | `entrypoint` from `CLAUDE_CODE_ENTRYPOINT` (`cli`, `claude-desktop`, `vscode`…), when Claude Code sets it; `transcript_path` |
| `SessionStart` | create the record (`state: idle`), or refresh `pid`/`cwd` on resume/compact |
| `UserPromptSubmit` | `state: working`, `last_prompt` (80 chars), `turn_started_at`; clears `message` and `tool` |
| `Stop` | `state: idle`; clears `tool` |
| `StopFailure` | sent instead of `Stop` when an API error (usage limit, auth, server error…) ended the turn: `state: idle`, like `Stop`. From a subagent: removes it from `tasks` |
| `Notification` | `state: waiting` and `message`. Ignores `idle_prompt`, the ~60 s "waiting for your input" nudge, so idle sessions don't all turn "waiting", and `auth_success`. |
| `PreToolUse` | `tool`: the tool about to run (shown as "Running command", "Editing"…). Also `waiting → working`, and creates a `working` record if there is none. An idle session stays idle. |
| `PostToolUse` | clears `tool`. Also `waiting → working`: a tool ran, so the permission prompt was answered. If there is no record yet, it creates one as `working`. A background command, monitor or subagent the tool started goes into `tasks` with its description; `TaskStop` removes one. |
| `SubagentStart` / `SubagentStop` | add / remove the subagent in `tasks` |
| `SessionEnd` | delete the record |

The hook is the app's own executable run with `--hook`: it handles the event and exits
without starting the menu bar app (about 15 ms). It always exits 0 and prints nothing. That
matters because `UserPromptSubmit` stdout would otherwise be added to Claude's context. It
finds the Claude process by walking up the parent-process chain. Hooks that run at the same
time (subagents started together) take turns through a lock on the sessions folder.

Every 30 s the app deletes records whose `pid` no longer exists. This catches sessions in a
terminal that was closed without `SessionEnd` firing. Records with a dead pid are hidden
right away.

A background command ends without any hook event (its notification often reaches Claude in
the middle of a turn), so every 3 s the app looks at the Claude process's children instead:
Claude Code runs each background command and monitor as a child process whose stdout is
`/private/tmp/claude-<uid>/<project>/<session_id>/tasks/<task_id>.output`. Those still
running are listed, named from `tasks`; subagents are listed from `SubagentStart` until
`SubagentStop`.

Interrupting a turn (Esc, or the stop button in the Claude app) sends no hook event either,
so every 3 s the app also reads the end of each working session's transcript (the hook stores
its `transcript_path`). When the last message is Claude Code's `[Request interrupted by
user]`, the session shows as idle, without a "finished" notification.

### Platform details

| | |
|---|---|
| App | `/Applications/Claude Session Monitor.app` (download) or `~/Applications/…` (`install.sh`), bundle id `local.claude-session-monitor.menubar` |
| Watching | kqueue (`DispatchSource` vnode) on the sessions directory |
| Settings | UserDefaults domain `local.claude-session-monitor.menubar` |
| Notifications | `UNUserNotificationCenter` (falls back to `osascript`) |
| Autostart | Login item (`SMAppService`, from the app) or LaunchAgent `~/Library/LaunchAgents/local.claude-session-monitor.menubar.plist` (`install.sh`) |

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
  "tool": "Bash",
  "term_program": "iTerm.app",
  "entrypoint": "cli",
  "transcript_path": "/Users/me/.claude/projects/-Users-me-Projects-api/6f1c….jsonl",
  "bridge_session_id": "session_01AbC…",
  "tasks": {
    "b6bi7xa8s": {"kind": "command", "label": "Run the e2e suite", "started_at": "2026-12-02T09:52:01Z"}
  }
}
```

`state` is one of `idle`, `working` or `waiting`. `tool` is the Claude Code tool name while
one runs, otherwise empty. `entrypoint` is empty when Claude Code doesn't set
`CLAUDE_CODE_ENTRYPOINT`. `turn_started_at` is `null` until the first prompt.
`bridge_session_id` is there only while Remote Control is on for the session. `tasks` (absent
when empty) keeps the 20 newest background tasks the hook saw start. All timestamps are
ISO-8601 UTC. The hook keeps fields it doesn't know.

## Privacy

- **Nothing is sent over the network.** Neither the hook nor the app makes network
  requests. Everything stays in files on your Mac.
- **What the hook stores:** one plain-text JSON file per session in
  `~/.cache/claude-session-monitor/sessions/` (the [record schema](#record-schema) above).
  It holds:
  - the first 80 characters of your latest prompt,
  - the session's working directory and the Claude process id,
  - the session id, state and timestamps, the running tool's name, the terminal program
    name, where the session runs (`entrypoint`), the path of its transcript, the descriptions
    of up to 20 recent background tasks (or the first 60 characters of the command when it
    has none), and the text of the last Claude Code notification (for example a permission
    request).

  The files are not encrypted. Records are deleted when a session ends, or within 30 s once
  its process is gone.
- **Logs:** the app logs project folder names and notification titles (not prompts) to the
  macOS unified log. When started by the login item, the same lines go to
  `~/.cache/claude-session-monitor/app.log`. The hook logs only when `CSM_DEBUG` is set or
  `~/.cache/claude-session-monitor/csm-hook.log` exists (see [Debugging](#debugging)); it
  logs event names and session ids, not prompts.
- **Reads:** to show titles and environment names and open Claude desktop sessions, the app
  reads (never writes) the desktop app's session index in
  `~/Library/Application Support/Claude/claude-code-sessions/` and its environments in
  `~/Library/Application Support/Claude/ccd-session-presets.json`. To notice an interrupted
  turn, it reads the last 64 KB of a working or waiting session's transcript; nothing from it
  is stored.
- **Remote Control sessions:** the app reads (never writes) the page data the Claude app saves
  in `~/Library/Application Support/Claude/IndexedDB/`. It holds more about your claude.ai
  account than the session list; only the list is used, it is kept in memory, and nothing of
  it is stored or sent. The app doesn't read or use your login. Turn **Show Remote Control
  sessions** off in Preferences and the data isn't read at all.
- **Removal:** `uninstall.sh` deletes `~/.cache/claude-session-monitor/`, including all
  session records and logs.

## Known limitations

- **Terminal sessions:** clicking a row or a notification brings the terminal *app* to the
  front, not the tab or window running the session. Sessions inside tmux, screen or ssh may
  not find a terminal at all. See the TODO in `macos/Sources/TerminalFocus.swift`.
- **Finished count:** which session the Claude desktop app shows is read from the same
  internal files (`lastFocusedAt`); if that field goes away, a finished desktop session only
  stops counting when you click its row, use **Clear finished** or send it a prompt. For terminal sessions, any
  window or tab of the terminal app counts as looking at it.
- **Claude desktop app sessions:** mapping a CLI session to its desktop session relies on
  the desktop app's internal, undocumented files in
  `~/Library/Application Support/Claude/claude-code-sessions/`. If their format changes, the
  desktop title disappears, the row shows the project folder's name instead of the
  environment's, and the click falls back to focusing the app that owns the process.
- **Remote Control sessions** come from Chromium's storage of the Claude app, an internal,
  undocumented format that is harder to read than the files above. If it changes, remote
  sessions disappear from the menu; sessions on this Mac are not affected.
- **Background tasks** started before the hook was updated show as `Background command`
  without a time; subagents started then are not listed.
- **Sessions started before installing** appear after their next prompt. Claude Code reads
  the hook list when a turn starts, so a session in the middle of a long turn keeps running
  without the hooks until that turn ends.
- **Notifications before permission:** until macOS allows notifications for the app, the
  `osascript` fallback is used. Those notifications appear as coming from Script Editor,
  and clicking one opens Script Editor.
- **Tested setup:** only macOS 27 on Apple Silicon (see [Requirements](#requirements)).

## Testing without Claude Code

`scripts/csm-simulate.sh` (shared with Linux) writes fake records. It needs [`jq`](https://jqlang.org/)
(`brew install jq`). The records use the pid of your shell, so they stay
"live" while that terminal is open:

```bash
scripts/csm-simulate.sh demo                # 4 sessions in mixed states
scripts/csm-simulate.sh add web working "Fix the build" 90   # name state [prompt] [seconds-ago]
scripts/csm-simulate.sh set dotfiles waiting  # → "dotfiles: needs your input"
scripts/csm-simulate.sh finish build 372    # → "build: finished in 6m 12s"
scripts/csm-simulate.sh dead ghost          # dead pid: hidden now, deleted within 30 s
scripts/csm-simulate.sh list
scripts/csm-simulate.sh clear
```

Fake sessions get the id `sim-<name>`. For `add`, `SIM_TOOL=Bash` sets the running tool and
`SIM_ENTRYPOINT=claude-desktop` makes it an APP session (default `cli`).

To test against a scratch directory instead of the real one:

```bash
macos/build.sh
pkill -x ClaudeSessionMonitor
open --env CSM_DATA_DIR=/tmp/csm-test --env CSM_DEBUG=1 --stderr /tmp/csm.log "macos/build/Claude Session Monitor.app"
CSM_DATA_DIR=/tmp/csm-test scripts/csm-simulate.sh demo
```

Remote Control sessions can be faked too (running it again changes them), and
`--remote-sessions` prints what the app reads from the Claude app's real list:

```bash
macos/tests/remote-sessions.py write /tmp/csm-remote "Build=running" "Review=idle,unread" "Plan=idle,blocked,unread"
open --env CSM_CLAUDE_CACHE_DIR=/tmp/csm-remote "macos/build/Claude Session Monitor.app"
"macos/build/Claude Session Monitor.app/Contents/MacOS/ClaudeSessionMonitor" --remote-sessions
```

To try the hook by hand:

```bash
printf '%s' '{"hook_event_name":"UserPromptSubmit","session_id":"t1","cwd":"/tmp/x","prompt":"hello"}' \
  | CSM_DATA_DIR=/tmp/csm-test "macos/build/Claude Session Monitor.app/Contents/MacOS/ClaudeSessionMonitor" --hook \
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

- Rebuild and reinstall after editing the Swift sources (`install.sh` runs `macos/build.sh`):

  ```bash
  ./install.sh
  ```

## Releasing

1. Set `CFBundleShortVersionString` (and bump `CFBundleVersion`) in `macos/Info.plist`.
2. Rename `## Unreleased` in `macos/CHANGELOG.md` to `## <version> — <date>`.
3. Commit, then tag and push:

   ```bash
   git tag v1.4.0 && git push origin v1.4.0   # your new version
   ```

The **Release** workflow checks that the tag matches the version, builds a universal
(Apple Silicon + Intel) app with `macos/scripts/package.sh`, and publishes a GitHub Release with the
`.dmg`, `.zip` and `SHA256SUMS`, using that CHANGELOG section as the notes. Running the
workflow by hand only builds the packages (kept as a workflow artifact). To package locally:

```bash
macos/scripts/package.sh   # -> dist/
```

The app is signed ad hoc, not with a Developer ID, and not notarized, so macOS asks users to
confirm the first launch (see [Install](#download)).

## Layout

Paths are relative to the repository root. The Linux version lives in [`linux/`](../linux/),
and [`shared/PROTOCOL.md`](../shared/PROTOCOL.md) describes the hook and record format both use.

```
.github/workflows/
  ci.yml                         build, hook and installer smoke tests, shellcheck
  release.yml                    v* tag → universal build → GitHub Release
install.sh / uninstall.sh        pick the macOS or Linux installer
scripts/csm-simulate.sh          fake session records for UI testing (shared with Linux)
macos/
  docs/                          README screenshots and demo GIF
  CHANGELOG.md
  scripts/package.sh             universal build → dist/*.dmg, *.zip, SHA256SUMS (Release workflow)
  install.sh / uninstall.sh
  build.sh                       swiftc → macos/build/Claude Session Monitor.app (ad-hoc signed)
  make-icon.swift                renders the app icon (AppIcon.icns) at build time
  Info.plist                     LSUIElement menu bar app, bundle id local.claude-session-monitor.menubar
  Sources/
    main.swift                   NSApplication bootstrap (accessory, no Dock icon); --hook,
                                 --install-hooks, --uninstall-hooks command-line modes
    HookHandler.swift            the hook: stdin JSON → session record
    HookInstaller.swift          adds/removes our entries in settings.json; first-launch prompt
    AppPlacement.swift           move-to-Applications on first launch; open at login
    AppDelegate.swift            wiring, state-transition → notification logic, teardown
    SessionStore.swift           kqueue directory watch, decoding, 30 s pruning, 3 s re-check
    BackgroundTasks.swift        which background commands, monitors and subagents still run
    Transcript.swift             turns the user interrupted, from the end of the transcript
    StatusController.swift       NSStatusItem, badge, menu, menu bar activity, 1 s ticker while open
    SessionRowView.swift         one menu row (custom view: time, APP/CLI tag, background tasks)
    ActivitySprite.swift         menu bar animations and their colors
    MenuBarBadge.swift           colored waiting / finished counts in the menu bar
    RemoteSessions.swift         Remote Control sessions on other computers
    ClaudeAppCache.swift         reads the Claude app's saved page data, where their list is
    DesktopSessions.swift        maps sessions to the Claude desktop app's own session files
    Notifier.swift               UNUserNotificationCenter + osascript fallback
    Preferences.swift            UserDefaults keys + SwiftUI preferences window
    TerminalFocus.swift          find/focus the terminal owning a pid (best effort, TODO)
    Session.swift                record model, date/duration helpers, logging
```

## License

[MIT](../LICENSE) © 2026 nazimaraz
