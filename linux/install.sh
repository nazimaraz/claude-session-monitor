#!/usr/bin/env bash
# Claude Session Monitor installer (unofficial; not affiliated with Anthropic).
#
#   ./install.sh                  install hook script, Claude Code hooks and the extension
#   ./install.sh --hooks-only     skip the GNOME Shell extension
#   ./install.sh --extension-only skip hook script + settings.json changes
#
# Idempotent: re-running replaces this tool's hook entries instead of duplicating
# them, and never touches other settings or other hooks. settings.json is backed
# up (settings.json.csm-backup-<timestamp>) before any change.
set -euo pipefail

UUID="claude-session-monitor@local"
SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HOOK_DIR="$HOME/.local/share/claude-session-monitor"
HOOK="$HOOK_DIR/csm-hook.sh"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
EXT_DIR="$HOME/.local/share/gnome-shell/extensions/$UUID"
EVENTS=(SessionStart UserPromptSubmit Stop StopFailure Notification PreToolUse PostToolUse SubagentStart SubagentStop SessionEnd)

do_hooks=1 do_ext=1
case ${1:-} in
    --hooks-only) do_ext=0 ;;
    --extension-only) do_hooks=0 ;;
    "") ;;
    *) echo "usage: $0 [--hooks-only|--extension-only]" >&2; exit 2 ;;
esac

say() { printf '\033[1m[csm]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[csm]\033[0m %s\n' "$*" >&2; exit 1; }

command -v jq >/dev/null || die "jq is required (sudo apt install jq)"

install_hooks() {
    local current='{}'
    if [[ -f $SETTINGS ]]; then
        jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 \
            || die "$SETTINGS is not a valid JSON object; fix it first (nothing changed)"
        current=$(<"$SETTINGS")
    fi

    install -d -m 755 "$HOOK_DIR"
    install -m 755 "$SRC/hooks/csm-hook.sh" "$HOOK"
    say "Installed hook script -> $HOOK"
    mkdir -p "$CLAUDE_DIR"

    local events_json merged
    events_json=$(printf '%s\n' "${EVENTS[@]}" | jq -R . | jq -sc .)
    # 1) strip any existing entries pointing at our script (makes this idempotent
    #    and upgrades old entries), 2) append one fresh entry per event.
    merged=$(jq --arg cmd "\"$HOOK\"" --arg marker "claude-session-monitor/csm-hook.sh" \
                --argjson events "$events_json" '
        def strip_ours:
            map(.hooks |= map(select(((.command // "") | contains($marker)) | not)))
            | map(select((.hooks | length) > 0));
        .hooks = ((.hooks // {}) | with_entries(.value |= strip_ours))
        | reduce $events[] as $e (.;
            .hooks[$e] = ((.hooks[$e] // []) + [{matcher: "", hooks: [{type: "command", command: $cmd, timeout: 5}]}]))
    ' <<<"$current")

    if [[ -f $SETTINGS ]] && jq -e --argjson new "$merged" '. == $new' "$SETTINGS" >/dev/null; then
        say "Claude Code hooks already installed in $SETTINGS (no change)"
        return
    fi

    if [[ -f $SETTINGS ]]; then
        local backup n=0
        backup="$SETTINGS.csm-backup-$(date +%Y%m%d-%H%M%S)"
        while [[ -e $backup${n#0} ]]; do n=$((n + 1)); done; backup+=${n#0}
        cp -p "$SETTINGS" "$backup"
        say "Backed up settings -> $backup"
    fi
    local tmp
    tmp=$(mktemp "$CLAUDE_DIR/.settings.json.XXXXXX")
    printf '%s\n' "$merged" >"$tmp"
    if [[ -f $SETTINGS ]]; then
        chmod --reference="$SETTINGS" "$tmp"
    else
        chmod 600 "$tmp"
    fi
    mv -f "$tmp" "$SETTINGS"
    say "Merged hooks (${EVENTS[*]}) into $SETTINGS"
    say "Restart running Claude Code sessions (or open /hooks) for them to pick up the hooks."
}

install_extension() {
    rm -rf "$EXT_DIR"
    install -d "$EXT_DIR"
    cp -r "$SRC/extension/." "$EXT_DIR/"
    # Preferences' Connect button and the startup repair install the hook from here
    install -m 755 "$SRC/hooks/csm-hook.sh" "$EXT_DIR/csm-hook.sh"
    if command -v glib-compile-schemas >/dev/null; then
        glib-compile-schemas "$EXT_DIR/schemas"
    else
        die "glib-compile-schemas not found (sudo apt install libglib2.0-bin)"
    fi
    say "Installed extension -> $EXT_DIR"

    if gnome-extensions enable "$UUID" 2>/dev/null; then
        say "Enabled $UUID"
    elif command -v gsettings >/dev/null; then
        # The running shell has not discovered the new extension yet (Wayland needs a
        # re-login). Add it to enabled-extensions so it starts on next login.
        local cur
        cur=$(gsettings get org.gnome.shell enabled-extensions)
        if [[ $cur != *"'$UUID'"* ]]; then
            if [[ $cur == "@as []" || $cur == "[]" ]]; then
                gsettings set org.gnome.shell enabled-extensions "['$UUID']"
            else
                gsettings set org.gnome.shell enabled-extensions "${cur%]}, '$UUID']"
            fi
        fi
        say "Marked $UUID as enabled. Log out and back in to load it (Wayland cannot restart the shell in place)."
    fi
}

((do_hooks)) && install_hooks
((do_ext)) && install_extension
say "Done."
