# Changelog — Linux (GNOME Shell extension)

The macOS app has its own [CHANGELOG](../macos/CHANGELOG.md). Linux releases are tagged
`linux-v<version>`, matching `version-name` in `extension/metadata.json`.

## Unreleased

### Added

- Background work in the menu: under each session, its running background commands,
  monitors and subagents, with their descriptions and how long they have run. An idle
  session with background work says `in background`. In the top bar such a session counts
  as working, and with nothing else working the activity shows it (`Background command
  1m 21s`, `3 background tasks  6m 55s`). The hook now also handles `SubagentStart` and
  `SubagentStop`; the extension updates the hook entries at the next login.

### Fixed

- A Claude desktop session started from an environment is now called after the environment
  in the menu and in notifications, not after the folder it runs in. With several folders in
  an environment, the row showed the name of the first one. A session started with neither an
  environment nor a folder is called `This computer`, as in the app, not
  `scratch-<date>-<id>`.
- A Claude desktop session that works in a git worktree is no longer called after the
  worktree's folder (`work-1`). Without an environment of its own, such as a session started
  with no folder and moved to a project later, it is called after the environment with its
  folder, as in the app's sidebar, or else after its project folder.
- A session whose turn ended on an API error, such as reaching the 5-hour usage limit, no
  longer stays `working` (still "Thinking" in the top bar). Claude Code sends `StopFailure`
  instead of `Stop` then; the hook now handles it, and a subagent that failed this way is
  removed from the background work.
- A turn you interrupt (Esc, or the stop button in the Claude app) no longer stays
  `working`. Claude Code sends no hook event for that, so the extension reads the end of the
  session's transcript, whose path the hook now records. An interrupted turn shows as idle
  and doesn't notify as finished.
- Hooks that run at the same time, such as for subagents started together, no longer
  overwrite each other's changes to the session record. Subagents could be missing from the
  background work, or stay listed after they ended.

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
