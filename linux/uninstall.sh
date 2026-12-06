#!/usr/bin/env bash
# Claude Session Monitor uninstaller. Removes only what install.sh added:
#   - this tool's hook entries from ~/.claude/settings.json (other hooks/settings kept;
#     a backup is written first)
#   - ~/.local/share/claude-session-monitor/
#   - ~/.local/share/gnome-shell/extensions/claude-session-monitor@local/
#   - ~/.cache/claude-session-monitor/ (session records)
set -euo pipefail

UUID="claude-session-monitor@local"
HOOK_DIR="$HOME/.local/share/claude-session-monitor"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
EXT_DIR="$HOME/.local/share/gnome-shell/extensions/$UUID"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/claude-session-monitor"

say() { printf '\033[1m[csm]\033[0m %s\n' "$*"; }

if [[ -f $SETTINGS ]]; then
    command -v jq >/dev/null || { echo "jq is required to edit $SETTINGS" >&2; exit 1; }
    if ! jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
        say "WARNING: $SETTINGS is not valid JSON; leaving it untouched"
    else
        stripped=$(jq --arg marker "claude-session-monitor/csm-hook.sh" '
            if has("hooks") then
                .hooks |= (with_entries(
                    .value |= (map(.hooks |= map(select(((.command // "") | contains($marker)) | not)))
                               | map(select((.hooks | length) > 0))))
                    | with_entries(select((.value | length) > 0)))
                | if .hooks == {} then del(.hooks) else . end
            else . end' "$SETTINGS")
        if jq -e --argjson new "$stripped" '. == $new' "$SETTINGS" >/dev/null; then
            say "No Claude Session Monitor hooks in $SETTINGS"
        else
            backup="$SETTINGS.csm-backup-$(date +%Y%m%d-%H%M%S)" n=0
            while [[ -e $backup${n#0} ]]; do n=$((n + 1)); done; backup+=${n#0}
            cp -p "$SETTINGS" "$backup"
            tmp=$(mktemp "$CLAUDE_DIR/.settings.json.XXXXXX")
            printf '%s\n' "$stripped" >"$tmp"
            chmod --reference="$SETTINGS" "$tmp"
            mv -f "$tmp" "$SETTINGS"
            say "Removed hooks from $SETTINGS (backup: $backup)"
        fi
    fi
fi

if command -v gnome-extensions >/dev/null; then
    gnome-extensions disable "$UUID" 2>/dev/null || true
fi
if command -v gsettings >/dev/null; then
    cur=$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null || true)
    if [[ $cur == *"'$UUID'"* ]]; then
        new=$(sed -E "s/'$UUID'(, )?//; s/, \]/]/" <<<"$cur")
        [[ $new == "[]" ]] && new="@as []"
        gsettings set org.gnome.shell enabled-extensions "$new"
    fi
fi

for d in "$EXT_DIR" "$HOOK_DIR" "$CACHE_DIR"; do
    if [[ -e $d ]]; then rm -rf -- "$d"; say "Removed $d"; fi
done
say "Done. Log out and back in to fully unload the extension from GNOME Shell."
