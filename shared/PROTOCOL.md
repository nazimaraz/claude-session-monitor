# Hook, record and behaviour contract

Both versions follow the same design: Claude Code runs a hook on each event, the hook writes
one JSON record per session, and the UI watches that directory. This file is the shared
contract. When Claude Code changes a hook, or one version gains a feature, update this file
and both implementations in the same change.

| | macOS | Linux |
|---|---|---|
| Hook | the app itself: `ClaudeSessionMonitor --hook` ([HookHandler.swift](../macos/Sources/HookHandler.swift)) | `csm-hook.sh`, bash + jq ([csm-hook.sh](../linux/hooks/csm-hook.sh)) |
| Records | `~/.cache/claude-session-monitor/sessions/<session_id>.json` | `${XDG_CACHE_HOME:-~/.cache}/claude-session-monitor/sessions/<session_id>.json` |
| UI | menu bar app (kqueue watch) | GNOME Shell extension (`Gio.FileMonitor`) |
| Hook installer | [HookInstaller.swift](../macos/Sources/HookInstaller.swift) | [hookInstaller.js](../linux/extension/hookInstaller.js), [install.sh](../linux/install.sh) |
| Test helpers | `CSM_DATA_DIR`, `CSM_DEBUG`, [`scripts/csm-simulate.sh`](../scripts/csm-simulate.sh) | the same |

## Rules for any hook

- Read the event JSON from stdin. Print nothing on stdout: `SessionStart` and
  `UserPromptSubmit` stdout is added to Claude's context. Always exit 0, quickly (5 s timeout).
- Accept only `session_id` matching `^[A-Za-z0-9_-]+$` (it becomes a file name).
- Write records atomically (temp file in the same directory, then rename). Keep fields you
  don't know.
- Find the Claude Code process by walking up the parent-process chain; store it as `pid`.
- Log only when `CSM_DEBUG` is set or `csm-hook.log` exists next to the sessions folder.
- Install by merging entries into `settings.json` (`$CLAUDE_CONFIG_DIR` or `~/.claude`):
  `{"matcher": "", "hooks": [{"type": "command", "command": …, "timeout": 5}]}` per event.
  Back the file up, touch only our own entries, and be idempotent.

## Events

| Event | Effect |
|---|---|
| every event | `entrypoint` from `CLAUDE_CODE_ENTRYPOINT` (`cli`, `claude-desktop`, `vscode`…), when set. `transcript_path` from the event |
| `SessionStart` | new record: `state: idle`. Existing record (resume / compact / clear): refresh `pid` and `cwd`, keep the state |
| `UserPromptSubmit` | `state: working`, `last_prompt` (whitespace collapsed, 80 chars), `turn_started_at`; clears `message` and `tool`. A prompt Claude Code submits itself (it opens with a kebab-case tag such as `<task-notification>`) leaves `last_prompt` unchanged. Such a `<task-notification>` with `<status>completed|failed|killed|stopped</status>` removes its `<task-id>` from `tasks` |
| `Notification` | `state: waiting` and `message`; ignores `idle_prompt`, `auth_success` and an untyped "waiting for your input" |
| `PreToolUse` | `tool` = `tool_name` while working; `waiting → working`; creates a `working` record if there is none; idle stays idle |
| `PostToolUse` | clears `tool`; `waiting → working`; creates a `working` record if there is none. Background work: `tool_response.backgroundTaskId` → `tasks[id]` `kind: command`; `Monitor` with `tool_response.taskId` → `kind: monitor`; `tool_response.agentId` relabels a known subagent; `tool_response.task_id` (TaskStop) removes it. Label: `tool_input.description`, else the command, 60 chars |
| `Stop` | `state: idle`; clears `tool` and `message` |
| `StopFailure` | sent instead of `Stop` when an API error (`rate_limit`, `authentication_failed`, `server_error`…) ended the turn: the same as `Stop`. With `agent_id` (a subagent's turn failed): no state change, removes `tasks[agent_id]` |
| `SubagentStart` / `SubagentStop` | add / remove `tasks[agent_id]` (`kind: agent`, label `agent_type` until the Agent tool's response names it). No state change |
| `SessionEnd` | delete the record |

## Record

```json
{
  "session_id": "6f1c…",
  "cwd": "/home/me/Projects/api",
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
  "transcript_path": "/home/me/.claude/projects/-home-me-Projects-api/6f1c….jsonl",
  "tasks": {
    "b6bi7xa8s": {"kind": "command", "label": "Run the e2e suite", "started_at": "2026-12-02T09:52:01Z"},
    "a26f4fca64ed4d8de": {"kind": "agent", "label": "Review the parser", "started_at": "2026-12-02T09:53:40Z"}
  }
}
```

`state` is `idle`, `working` or `waiting`. `tool` is the running tool's name, otherwise
empty. `entrypoint` is empty when Claude Code doesn't set `CLAUDE_CODE_ENTRYPOINT`.
`turn_started_at` is `null` until the first prompt. `bridge_session_id` (macOS only) is `CLAUDE_CODE_BRIDGE_SESSION_ID`, absent
while Remote Control is off. `tasks` (absent when
empty) keeps the 20 newest background tasks the hook saw start: a command's end has no hook
event, so the UI decides which commands and monitors still run. Timestamps are ISO-8601 UTC. (Linux
versions before the formats were shared wrote epoch seconds; the extension still reads them.)

## Behaviour both follow

- **Order:** waiting, then working, then idle. Waiting and working: longest-running first;
  idle: most recent first. Ties by name.
- **Name:** the project folder's name. A Claude desktop session started
  from an environment is called after the environment instead, in the menu and in
  notifications: the session file's `startedFromEnvironmentId`, looked up in the desktop app's
  `ccd-session-presets.json` (`byAccount.<account>.presets[]`, `id` and `name`). One
  started with neither an environment nor a folder (`envScopeId` is `builtin_local` and `cwd`
  is under `…/scratch-workspaces/`) is called `This computer`, as in the app. Only a folder
  picked, or an environment deleted since: the folder's name.
- **Liveness:** records whose `pid` is gone (or ≤ 1) are hidden at once; every 30 s they are
  deleted, and so are unreadable records older than a day.
- **Activity:** while a session works and none waits, show an animation and the newest
  turn's activity (`Running command`, `Editing`, `Thinking`…: the same tool → label table in
  `macos/Sources/Session.swift` and `linux/extension/activity.js`), its time, and `+N` for
  the other active sessions. Seven animations (robot, mascot, dots, bars, spinner, pulse,
  sparkle) with the same frames and speeds; one frame only when the system asks for reduced
  motion.
- **Icon:** nine choices (code, sparkle, sparkles, text bubble, chat bubbles, brain, stack,
  wand, terminal), filled while anything works or waits for those that have a filled form;
  dimmed when nothing works, waits or newly finished; tinted in the waiting color while a
  session waits.
- **Counts:** plain working count; waiting count; count of sessions that went working → idle
  while not on screen, until the user looks at them (the session's window/app in front,
  and for Claude desktop sessions, that session shown in the app), clicks the row, uses
  **Clear finished**, or the session starts another turn or ends. Without colored counts,
  one plain count of working + waiting sessions.
- **Colors:** animation color (system, accent, Claude orange, orange, red, pink, purple,
  blue, teal, green, yellow, custom `#RRGGBB`); waiting and finished colors (the same
  without system and custom). Working rows are green.
- **Menu:** "Connect to Claude Code…" while not connected; "Claude Code sessions"; one row
  per session (dot, name — desktop title, time in state, APP/CLI tag; state text · last
  prompt or permission message, 70 chars, with the desktop app's `<snake_case>` tags
  removed); an optional limit with "+N more (change in Preferences)"; Clear finished (N);
  Mute notifications; Preferences.
- **Opening a session:** a Claude desktop session opens with
  `claude://code/continue?session=local_…` (from the desktop app's
  `claude-code-sessions/<account>/<org>/local_*.json` files); otherwise the terminal is
  brought to the front.
- **Notifications:** "finished in …" after at least the minimum time (default 10 s),
  "needs your input" on entering `waiting`; only for transitions of a session that was
  already known; skipped while the session's terminal is in front (option); a newer one
  replaces the older one for the same session; clicking opens the session; a test
  notification from Preferences.
- **Connection:** status connected / not connected / needs updating / can't read; Connect
  and Disconnect in Preferences; repair at startup when outdated; ask at startup when not
  connected, unless the user said Not Now or disconnected.
- **Durations:** `12s`, `6m 12s`, `1h 05m`.
- **Interrupted turns**: interrupting a turn (Esc, the stop button)
  sends no hook event, so every 3 s the UI reads the last 64 KB of a working or waiting
  session's `transcript_path`. If its last user/assistant entry (not sidechain or meta) is
  Claude Code's `[Request interrupted by user]` (or `… for tool use]`) text, dated at least
  1 s after `turn_started_at`, the session shows as idle since then. That is not a
  "finished" turn: no notification, no finished count. The record itself is not changed.
- **Background tasks**: under each row, one line per running
  background task (kind, label, time), up to five then `+N more in background`. Running
  commands and monitors are the Claude process's children whose stdout is
  `…/<session_id>/tasks/<task_id>.output` (checked every 3 s); subagents are those in
  `tasks`. An idle session with any says `in background` in the working color. In the top
  bar it counts as working (the plain count, `+N`, the filled icon); with no session working
  or waiting, the activity shows the newest such session: `Background command` /
  `Background agent` / `Background monitor` or `N background tasks`, and the time since its
  oldest task started. Waiting/finished counts and notifications are unchanged.

- **Remote Control sessions** (macOS only so far): connected Remote Control sessions on other
  computers, from the list the Claude desktop app keeps in its IndexedDB
  (`https_claude.ai_0.indexeddb.leveldb`, key `react-query-cache`, query
  `sessions_api_list_sessions`), looked at every 5 s. State from `worker_status`: `running` →
  working, `requires_action` → waiting, else idle; an idle one with `status_bucket: blocked`
  is waiting while `unread`. Time in state from `updated_at`. A finished one is seen once
  `unread` is false. Hidden when the list is older than 15 min or the Claude app isn't
  running. In a group of their own after the others, tag `RC`; a click opens
  `https://claude.ai/code/<id>`. One that also has a record here (`bridge_session_id`, or the
  desktop app's `bridgeSessionIds`) is left out.

## Platform differences

| | macOS | Linux |
|---|---|---|
| Opening a terminal session | brings the terminal *app* to the front | focuses the terminal *window* |
| "On screen" / "focused" | the owning app is frontmost | the owning window is focused |
| Asking to connect at startup | an alert | a notification with Connect / Not Now |
| Quit, Open at login | menu item; login item / LaunchAgent | none: an extension loads with GNOME Shell |
| Tooltip on the item | summary of the counts | the same text as the accessible name (GNOME shows no tooltips in the top bar) |
| Named colors | macOS system colors | the same colors' dark-appearance values (the top bar is dark) |
| Notification without permission | `osascript` fallback | not needed |
| Installing | `.dmg` download or `install.sh` | `install.sh` |
| Remote Control sessions on other computers | listed | not yet |
| Desktop app files | `~/Library/Application Support/Claude/` | `~/.config/Claude/` |
