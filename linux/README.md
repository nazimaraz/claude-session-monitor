# Claude Session Monitor — Linux (GNOME Shell)

> Looking for macOS? See [`macos/`](../macos/README.md). Overview: [main README](../README.md).

A GNOME Shell extension that lists the Claude Code sessions currently running on your
computer, shows what each one is doing, and notifies you when a session finishes or needs
your input. It works like the macOS menu bar app: the same top bar item, menu, notifications
and preferences, reading the same session records ([`shared/PROTOCOL.md`](../shared/PROTOCOL.md)).

> **Unofficial. Not affiliated with Anthropic.** This is a community tool that uses
> Claude Code's documented [hooks](https://docs.claude.com/en/docs/claude-code/hooks).

## Requirements

- GNOME Shell 46–50 (Ubuntu 24.04 and later), Wayland or X11.
- `bash` and [`jq`](https://jqlang.org/) for the hook (`sudo apt install jq`).
- Claude Code (the CLI, or the Code tab of the Claude desktop app).

So far it has only been tried on GNOME Shell 50 (Ubuntu). Other versions in the range are
untested.

## Install

**From a release:** download `claude-session-monitor-linux-<version>.tar.gz` from the
[Releases](https://github.com/nazimaraz/claude-session-monitor/releases) page (tags
`linux-v*`; the macOS releases are the `v*` ones), extract it and run `./install.sh` in the
extracted folder. **From a clone:** run `./install.sh` at the repository root.

```bash
sudo apt install jq            # if missing
tar -xzf claude-session-monitor-linux-*.tar.gz
cd claude-session-monitor-linux-*/
./install.sh
```

The release also has `claude-session-monitor-linux-<version>.shell-extension.zip`, the
extension alone: `gnome-extensions install <zip>`, log out and back in, enable it in the
Extensions app and click **Connect** when it asks (see
[Connecting from the extension](#connecting-from-the-extension)).

`install.sh` (at the repository root, or `linux/install.sh`):
1. copies `hooks/csm-hook.sh` to `~/.local/share/claude-session-monitor/`
2. connects it to Claude Code: merges hook entries into `~/.claude/settings.json` (or
   `$CLAUDE_CONFIG_DIR/settings.json`), one per event in the [hook table](#how-it-works).
   It writes a timestamped backup first, keeps all other settings and hooks, and is
   idempotent: running it again replaces its own entries and never duplicates them.
3. installs the extension to `~/.local/share/gnome-shell/extensions/claude-session-monitor@local/`,
   compiles its schema and enables it.

Then:
- **Log out and back in.** On Wayland, GNOME Shell only loads a new or updated extension at
  login.
- **Restart running Claude Code sessions.** Hooks are read when a session starts.
  Sessions that were already running show up after their next prompt.

Partial installs: `./install.sh --hooks-only` or `./install.sh --extension-only`.

**Upgrading:** run `./install.sh` again and log out and back in.

### Connecting from the extension

Like the macOS app, the extension can connect itself. If its hooks are missing at startup,
it asks **Connect to Claude Code?** in a notification (**Connect** / **Not Now**). Until it is
connected, the menu starts with **Connect to Claude Code…**. **Preferences › Claude Code**
shows the status and has **Connect** / **Disconnect**. If the hooks are there but out of date
(an older script, or not every event), the extension repairs them at startup.

## Uninstall

```bash
./uninstall.sh
```

This removes only this tool's hook entries (with a backup of `settings.json`), the hook
script directory, the extension and the session cache.

## Usage

- **Top bar icon:** the plain number next to it counts the sessions that are working.
  Colored counts follow it:
  - orange: sessions waiting for you (a permission prompt or a question). The icon turns
    orange too.
  - blue: sessions that finished since you last looked. In the menu they show as `finished`
    until then. A session stops counting when you look at it (for the Claude desktop app,
    open that session in the app; for a terminal, focus its window), click its row, or send
    it a new prompt. **Clear finished** in the menu clears them all. It doesn't count if it
    was on screen when it finished.

  Both colors can be changed in Preferences, and **Show counts in the top bar** turns the
  colored counts off (the number then counts working and waiting sessions). Sessions that
  only run background work count as working here. The icon is
  dimmed when nothing is running (in the foreground or the background) or newly finished, and switches to its filled variant
  while something is. **Top bar icon** in Preferences picks the symbol.
  - While a session works, a small walking robot replaces the icon, followed by what the
    session is doing and how long the turn has run (`Running command  18m 43s`), `+N` for
    the other working sessions, and the blue finished count. The most recently started turn
    is shown. When no session works but one still runs work in the background, it shows that
    instead (`Background command  1m 21s`, `3 background tasks  6m 55s`: since the oldest
    task started), and `+N` counts those sessions too. While any session is waiting, the
    orange icon comes back instead. Turn this
    off with **Show activity in the top bar** in Preferences, or hide only the time with
    **Show how long the turn has run**. **Animation** picks the style: Robot, Claude mascot,
    Bouncing dots, Equalizer, Spinner, Pulse or Sparkle; **Animation color** paints it (top
    bar black/white by default, GNOME's accent color, Claude orange, a named color or a
    custom one). With animations turned off in GNOME's accessibility settings, it holds one
    frame and only the clock ticks.
- **Menu:** lists live sessions, waiting first, then working, then idle. Each row shows:
  - first line: the project folder name, then
    the time in the current state (ticks every second while the menu is open) and an **APP**
    or **CLI** tag at the right edge: the Claude desktop app, or a terminal/editor. A
    desktop app session shows the name of the environment it was started from, or else of
    the one with its folder, instead of the folder (`This computer` if you picked neither),
    and its title. In a git worktree it keeps the name of its project,
  - second line: what it is doing (`waiting`, `running command`, `editing`, `finished`,
    `idle`…), then the last prompt, or the permission message while waiting. An idle
    session that still has work running in the background says `in background` (green),
  - then one line per background task: background commands (`run_in_background`),
    monitors and subagents, each with its description and how long it has run (up to five,
    then `+N more in background`).
- **Clicking a row** (or a notification) opens that session:
  - **Sessions in the Claude desktop app (Code tab):** opens that exact session through the
    app's `claude://code/continue?session=local_…` link. If that fails, it falls back to the
    terminal behaviour below.
  - **Sessions in a terminal:** focuses the terminal window that runs the Claude process.

  See [Known limitations](#known-limitations) for how far both of these go.
- **Footer:** Clear finished (while any session counts as finished), Mute notifications,
  Preferences….

### Notifications

- `<name>: finished in 6m 12s` when a session goes working → idle, if the turn took at
  least the minimum time. The body is the last prompt.
- `<name>: needs your input` when a session goes to waiting. The body is the permission
  message. The name is the same as in the menu.

Neither is sent while the session's terminal window (or the Claude app) is focused, unless
**Only when the session's terminal is not focused** is off. A newer notification for a
session replaces the older one. Clicking a notification opens that session, the same way as
clicking its row. **Send test notification** in Preferences shows a sample.

### Preferences

Open them from the menu (**Preferences…**) or with
`gnome-extensions prefs claude-session-monitor@local`. The keys can also be set with
`gsettings` (schema `org.gnome.shell.extensions.claude-session-monitor`, installed in the
extension's `schemas/` folder):

| Key | Default | Meaning |
|---|---|---|
| `min-notify-duration` | 10 | Only send "finished" if the turn took at least this many seconds (0–3600) |
| `notify-only-unfocused` | true | Skip the notification while the session's terminal window is focused |
| `play-sound` | true | Play a sound with notifications |
| `muted` | false | Mute all notifications (also in the menu) |
| `show-all-sessions` | true | Show every session in the menu. Turn off to use `max-sessions`. |
| `max-sessions` | 10 | When `show-all-sessions` is off, show at most this many sessions (1–999). Waiting and working sessions come first, then the most recently active idle ones; the rest are summarised as "+N more". The counts still include every session. |
| `panel-icon` | `code` | Top bar icon: `code`, `sparkle`, `sparkles`, `text-bubble`, `bubbles`, `brain`, `stack`, `wand`, `terminal` |
| `show-activity` | true | Show the animation and what the session is doing in the top bar while a session works |
| `show-activity-time` | true | Show how long the turn has run after the activity label |
| `activity-animation` | `robot` | Top bar animation: `robot`, `mascot`, `dots`, `bars`, `spinner`, `pulse`, `sparkle` |
| `activity-color` | `system` | Animation color: `system` (top bar black/white), `accent`, `claude`, `orange`, `red`, `pink`, `purple`, `blue`, `teal`, `green`, `yellow`, `custom` |
| `activity-custom-color` | `#D97757` | The color used when `activity-color` is `custom`, as `#RRGGBB` |
| `show-badges` | true | Show colored counts in the top bar for waiting sessions and for sessions that finished since you last looked |
| `waiting-badge-color` | `orange` | Color of the waiting count, the icon while a session waits, and waiting rows: `accent`, `claude`, `orange`, `red`, `pink`, `purple`, `blue`, `teal`, `green`, `yellow` |
| `finished-badge-color` | `blue` | Color of the finished count and of finished rows; same values as `waiting-badge-color` |
| `hooks-declined` | false | Set by **Not Now** or **Disconnect**: don't offer to connect at startup. **Connect** clears it. |

For example:

```bash
gsettings --schemadir ~/.local/share/gnome-shell/extensions/claude-session-monitor@local/schemas \
  set org.gnome.shell.extensions.claude-session-monitor min-notify-duration 30
```

## How it works

```
Claude Code ──hook (stdin JSON)──▶ csm-hook.sh ──atomic write──▶ ~/.cache/claude-session-monitor/sessions/<id>.json
                                                                        │ Gio.FileMonitor
                                                                        ▼
                                                        GNOME Shell extension (top bar + notifications)
```

The hook and the records are the same as on macOS; [`shared/PROTOCOL.md`](../shared/PROTOCOL.md)
has the event table and the record schema. In short:

| Hook | Effect |
|---|---|
| every event | `entrypoint` from `CLAUDE_CODE_ENTRYPOINT` (`cli`, `claude-desktop`, `vscode`…), when Claude Code sets it |
| `SessionStart` | create the record (`state: idle`), or refresh `pid`/`cwd` on resume/compact |
| `UserPromptSubmit` | `state: working`, `last_prompt` (80 chars), `turn_started_at`; clears `message` and `tool` |
| `Stop` | `state: idle`; clears `tool` |
| `StopFailure` | sent instead of `Stop` when an API error (usage limit, auth, server error…) ended the turn: `state: idle`, like `Stop`. From a subagent: removes it from `tasks` |
| `Notification` | `state: waiting` and `message`. Ignores `idle_prompt` (the ~60 s "waiting for your input" nudge) and `auth_success`. |
| `PreToolUse` | `tool`: the tool about to run (shown as "Running command", "Editing"…). Also `waiting → working`, and creates a `working` record if there is none. An idle session stays idle. |
| `PostToolUse` | clears `tool`. Also `waiting → working`: a tool ran, so the permission prompt was answered. If there is no record yet, it creates one as `working`. A background command, monitor or subagent the tool started goes into `tasks` with its description; `TaskStop` removes one. |
| `SubagentStart` / `SubagentStop` | add / remove the subagent in `tasks` |
| `SessionEnd` | delete the record |

The hook is a bash script (`csm-hook.sh`, with `jq`). It always exits 0 and prints nothing.
That matters because `UserPromptSubmit` stdout would otherwise be added to Claude's context.
It finds the Claude process by walking up the parent-process chain.

A background command ends without any hook event (its notification often reaches Claude in
the middle of a turn), so every 3 s the extension looks at the Claude process's children
instead: Claude Code runs each background command and monitor as a child process whose
stdout is `/tmp/claude-<uid>/<project>/<session_id>/tasks/<task_id>.output`. Those still
running are listed, named from `tasks`; subagents are listed from `SubagentStart` until
`SubagentStop`.

Interrupting a turn (Esc, or the stop button in the Claude app) sends no hook event either,
so every 3 s the extension also reads the end of each working session's transcript (the
hook stores its `transcript_path`). When the last message is Claude Code's `[Request
interrupted by user]`, the session shows as idle, without a "finished" notification.

Every 30 s the extension deletes records whose `pid` no longer exists. This catches sessions
in a terminal that was closed without `SessionEnd` firing. Records with a dead pid are hidden
right away.

### Platform details

| | |
|---|---|
| Extension | `~/.local/share/gnome-shell/extensions/claude-session-monitor@local/` |
| Hook | `~/.local/share/claude-session-monitor/csm-hook.sh` |
| Watching | `Gio.FileMonitor` on the sessions directory |
| Settings | GSettings `org.gnome.shell.extensions.claude-session-monitor` |
| Notifications | GNOME Shell's message tray |
| Autostart | the extension loads with GNOME Shell at login |
| Desktop app sessions | read from `~/.config/Claude/claude-code-sessions/` and `ccd-session-presets.json`, opened with `claude://` links |

## Privacy

- **Nothing is sent over the network.** Neither the hook nor the extension makes network
  requests. Everything stays in files on your computer.
- **What the hook stores:** one plain-text JSON file per session in
  `~/.cache/claude-session-monitor/sessions/`. It holds the first 80 characters of your
  latest prompt, the session's working directory and the Claude process id, the session id,
  state and timestamps, the running tool's name, the terminal program name, where the
  session runs (`entrypoint`), the descriptions of up to 20 recent background tasks (or the
  first 60 characters of the command when it has none), and the text of the last Claude Code notification (for
  example a permission request). The files are not encrypted. Records are deleted when a
  session ends, or within 30 s once its process is gone.
- **Logs:** the extension logs to the GNOME Shell journal with a `[csm]` prefix (errors,
  project folder names when a window can't be found; not prompts). The hook logs only when
  `CSM_DEBUG` is set or `~/.cache/claude-session-monitor/csm-hook.log` exists; it logs
  errors, not prompts.
- **Reads:** to show titles and environment names and open Claude desktop sessions, the
  extension reads (never writes) the desktop app's session index in
  `~/.config/Claude/claude-code-sessions/` and its environments in
  `~/.config/Claude/ccd-session-presets.json`.
- **Removal:** `uninstall.sh` deletes `~/.cache/claude-session-monitor/`, including all
  session records and logs.

## Known limitations

- **Terminal sessions:** clicking a row or a notification focuses the terminal *window* that
  runs the session, not its tab. The window is found by walking up the Claude process's
  parent chain (`linux/extension/windowFocus.js`). Sessions inside tmux, screen, ssh or a
  container may not find a window at all.
- **Finished count:** which session the Claude desktop app shows is read from the same
  internal files (`lastFocusedAt`); if that field goes away, a finished desktop session only
  stops counting when you click its row, use **Clear finished** or send it a prompt.
- **Claude desktop app sessions:** mapping a CLI session to its desktop session relies on
  the desktop app's internal, undocumented files. If their format changes, the desktop title
  disappears, the row shows the project folder's name instead of the environment's, and the
  click falls back to focusing the window.
- **Sessions started before installing** appear after their next prompt.
- **Background tasks** started before the hook was updated show as `Background command`
  without a time; subagents started then are not listed.
- **No Quit item:** a GNOME Shell extension can't quit; turn it off in the Extensions app.
  "Open at login" is not a setting either: an enabled extension always loads at login.
- **Tooltips:** GNOME's top bar shows no tooltips; the summary the macOS app shows there is
  the item's accessible name.
- **Updating needs a new login on Wayland:** GNOME Shell keeps the code it loaded.

## Releasing

1. Set `version-name` in `linux/extension/metadata.json` and add its section to
   [`CHANGELOG.md`](CHANGELOG.md) (`## 1.0.0 — <date>`).
2. Push a `linux-v<version>` tag. The **Release Linux** workflow
   (`.github/workflows/release-linux.yml`) checks that the tag matches `version-name`, runs
   `linux/scripts/package.sh` and publishes the `.tar.gz`, the `.shell-extension.zip` and
   `SHA256SUMS` with the CHANGELOG section as notes. It is not marked Latest, so
   `releases/latest` stays the macOS app.

## Testing without Claude Code

[`scripts/csm-simulate.sh`](../scripts/csm-simulate.sh) writes fake records (shared with
macOS). The records use the pid of your shell, so they stay "live" while that terminal is
open, and clicking a row focuses that terminal:

```bash
scripts/csm-simulate.sh demo                # 4 sessions in mixed states
scripts/csm-simulate.sh add web working "Fix the build" 90   # name state [prompt] [seconds-ago]
scripts/csm-simulate.sh tool web Grep       # web is now "searching"
scripts/csm-simulate.sh set dotfiles waiting  # → "dotfiles: needs your input"
scripts/csm-simulate.sh finish build 372    # → "build: finished in 6m 12s"
scripts/csm-simulate.sh dead ghost          # dead pid: hidden now, deleted within 30 s
scripts/csm-simulate.sh list
scripts/csm-simulate.sh clear
```

Fake sessions get the id `sim-<name>`. For `add`, `SIM_TOOL=Bash` sets the running tool and
`SIM_ENTRYPOINT=claude-desktop` makes it an APP session (default `cli`). With **Only when the
session's terminal is not focused** on, switch to another window before a transition fires,
or you will not see the notification.

You can also feed the hook directly:

```bash
echo '{"hook_event_name":"UserPromptSubmit","session_id":"t1","cwd":"/tmp/x","prompt":"hi"}' \
  | ~/.local/share/claude-session-monitor/csm-hook.sh
```

The extension's GNOME-free modules (activity texts, colors, icons, animations) have tests:
`linux/tests/run.sh` (needs `node`).

## Developing in a nested shell

**GNOME 46–48:**

```bash
dbus-run-session -- gnome-shell --nested --wayland
```

**GNOME 49+** replaced `--nested` with a dev-kit viewer. It needs the mutter devkit,
which on Ubuntu is in the `mutter-dev-bin` package:

```bash
dbus-run-session -- gnome-shell --devkit --wayland
```

Inside the nested session, run `gnome-extensions enable claude-session-monitor@local`.
After editing the code, copy the files again (`./install.sh --extension-only`) and
restart the nested shell. A nested shell shares your dconf settings unless you also point
`HOME`/`XDG_CONFIG_HOME` somewhere else *before* `dbus-run-session`.

The top bar icons are drawn by `linux/tools/make-icons.py` (`--preview out.png` renders a
sheet); run it again after changing an icon.

## Debugging

```bash
journalctl -f -o cat /usr/bin/gnome-shell        # extension logs ([csm] prefix) and JS errors
journalctl -f -o cat /usr/bin/gjs                # preferences window errors
gnome-extensions info claude-session-monitor@local
ls -la ~/.cache/claude-session-monitor/sessions/ && cat ~/.cache/claude-session-monitor/sessions/*.json
```

Hook errors are silent by design, because hooks must never disturb Claude Code. The hook
logs to `csm-hook.log` whenever that file exists. Create it to turn logging on, delete it to
turn it off:

```bash
touch ~/.cache/claude-session-monitor/csm-hook.log
tail -f ~/.cache/claude-session-monitor/csm-hook.log
```

Inside Claude Code, `/hooks` shows the registered entries.

## Files

Paths are relative to the repository root.

```
install.sh / uninstall.sh           repository root: pick the macOS or Linux installer
scripts/csm-simulate.sh             fake records for UI testing (shared with macOS)
linux/
  hooks/csm-hook.sh                 the single hook script (dispatches on hook_event_name)
  tools/make-icons.py               draws the top bar icons into extension/icons/
  tests/                            node tests of the GNOME-free modules
  scripts/package.sh                release packages into dist/ (.tar.gz, .shell-extension.zip)
  CHANGELOG.md
  install.sh / uninstall.sh
  extension/
    metadata.json
    extension.js                    top bar item, menu, notifications, finished tracking, hook repair
    sessionStore.js                 FileMonitor, 30 s pruning
    activity.js                     tool name → "Running command"…, row texts, sorting
    animations.js                   the seven top bar animations
    colors.js                       color choices
    icons.js                        top bar icon choices
    desktopSessions.js              maps sessions to the Claude desktop app's own session files
    hookInstaller.js                adds/removes our entries in settings.json (extension and Preferences)
    windowFocus.js                  pid → window matching (best effort)
    prefs.js                        Adw preferences
    stylesheet.css
    icons/csm-*-symbolic.svg        top bar icons, each with an -active variant
    schemas/org.gnome.shell.extensions.claude-session-monitor.gschema.xml
```

## License

[MIT](../LICENSE)
