#!/usr/bin/env bash
# uninstall.sh — remove everything install.sh added, and nothing else.
# Unofficial. Not affiliated with Anthropic.
#
# Removes: our hook entries from settings.json (other hooks untouched), the hook
# script dir, the app, the LaunchAgent, the session cache and app preferences.
# Keeps: settings.json backups (settings.json.csm-backup-*).
set -euo pipefail

APP_NAME="Claude Session Monitor"
BUNDLE_ID="local.claude-session-monitor"
HOOK_DIR="$HOME/.local/share/claude-session-monitor"
CACHE_DIR="$HOME/.cache/claude-session-monitor"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
APP_DEST="$HOME/Applications/$APP_NAME.app"
AGENT_PLIST="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"

say() { printf 'csm: %s\n' "$*"; }
command -v jq >/dev/null || { echo "csm: jq is required" >&2; exit 1; }

# --- settings.json: drop only our hook handlers ------------------------------
if [ -f "$SETTINGS" ] && jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1; then
  cleaned=$(jq '
    def ours: (.command? // "") | test("claude-session-monitor/csm-hook\\.sh");
    ((.hooks // {}) | to_entries
      | map(select(.value | type == "array" and any(.[]; any(.hooks[]?; ours)))) | map(.key)) as $touched
    | if ($touched | length) == 0 then .
      else reduce $touched[] as $e (.;
             .hooks[$e] |= map(if any(.hooks[]?; ours)
                               then (.hooks |= map(select(ours | not))) | select(.hooks | length > 0)
                               else . end)
             | if (.hooks[$e] | length) == 0 then del(.hooks[$e]) else . end)
           | if (.hooks | length) == 0 then del(.hooks) else . end
      end' "$SETTINGS")
  if [ "$cleaned" = "$(jq . "$SETTINGS")" ]; then
    say "no csm hooks in $SETTINGS"
  else
    backup="$SETTINGS.csm-backup-$(date +%Y%m%d-%H%M%S)"
    cp -p "$SETTINGS" "$backup"
    target="$SETTINGS"
    [ -L "$SETTINGS" ] && target="$(readlink -f "$SETTINGS")"
    tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
    printf '%s\n' "$cleaned" >"$tmp"
    chmod "$(stat -f %Lp "$target")" "$tmp"
    mv -f "$tmp" "$target"
    say "removed csm hooks from $SETTINGS (backup: $backup)"
  fi
fi

# --- app, login item, files --------------------------------------------------
launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
pkill -x ClaudeSessionMonitor 2>/dev/null || true
rm -f "$AGENT_PLIST"
rm -rf "$APP_DEST" "$HOOK_DIR" "$CACHE_DIR"
defaults delete "$BUNDLE_ID" 2>/dev/null || true
say "removed app, login item, hook script, session cache and preferences"
