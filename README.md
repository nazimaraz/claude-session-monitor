# Claude Session Monitor

Lists the Claude Code sessions running on your computer, shows what each one is doing
(working, waiting for you, idle), and notifies you when a session finishes or needs your input.

> **Unofficial. Not affiliated with Anthropic.** This is a community tool built on Claude
> Code's documented [hooks](https://docs.claude.com/en/docs/claude-code/hooks).

<p>
  <img src="macos/docs/menu.png" alt="The macOS menu listing five sessions with their state, time and APP/CLI tag" width="386">
</p>

| Platform | What it is | Install | Docs |
|---|---|---|---|
| **macOS** 13+ | menu bar app (Swift) | [download the .dmg](https://github.com/nazimaraz/claude-session-monitor/releases/latest) or `./install.sh` | [macos/README.md](macos/README.md) |
| **Linux**, GNOME Shell 46–50 | top bar extension (GJS + bash/jq hook) | [download the .tar.gz](https://github.com/nazimaraz/claude-session-monitor/releases) (`linux-v*` releases) or `./install.sh` | [linux/README.md](linux/README.md) |

`./install.sh` and `./uninstall.sh` at the root pick the right version for your system and
pass their options on.

## How it works

Claude Code runs a hook on each session event. The hook keeps one small JSON file per session
in `~/.cache/claude-session-monitor/sessions/`, and the menu bar app (macOS) or top bar
extension (Linux) watches that folder. Both versions have the same features and settings;
[shared/PROTOCOL.md](shared/PROTOCOL.md) describes the events, the record format, the
behaviour both follow, and what each platform does differently.

## Repository layout

```
macos/      Swift menu bar app, its installer, packaging and CHANGELOG
linux/      GNOME Shell extension, hook script, installer, packaging and CHANGELOG
shared/     the hook/record contract both follow
scripts/    csm-simulate.sh: fake sessions for testing either version
install.sh / uninstall.sh   dispatch to macos/ or linux/
```

## License

[MIT](LICENSE)
