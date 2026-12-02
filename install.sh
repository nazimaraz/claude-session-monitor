#!/usr/bin/env bash
# install.sh — install Claude Session Monitor for macOS.
# Unofficial. Not affiliated with Anthropic.
#
#   ./install.sh                  # hooks + menu bar app + open at login
#   ./install.sh --no-login-item  # don't add the LaunchAgent
#   ./install.sh --hooks-only     # only the hook script + settings.json entries
#
# Safe to run repeatedly: hook entries are only added if missing, and
# settings.json is backed up before every change.
set -euo pipefail

APP_NAME="Claude Session Monitor"
BUNDLE_ID="local.claude-session-monitor.menubar"
LEGACY_BUNDLE_ID="local.claude-session-monitor"   # used by versions before 1.1.0
HERE="$(cd "$(dirname "$0")" && pwd)"
HOOK_DIR="$HOME/.local/share/claude-session-monitor"
HOOK_PATH="$HOOK_DIR/csm-hook.sh"
DATA_DIR="$HOME/.cache/claude-session-monitor/sessions"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="$CLAUDE_DIR/settings.json"
APP_DEST="$HOME/Applications/$APP_NAME.app"
AGENT_PLIST="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"
EVENTS='["SessionStart","UserPromptSubmit","Stop","Notification","PreToolUse","PostToolUse","SessionEnd"]'

HOOKS_ONLY=0
LOGIN_ITEM=1
for arg in "$@"; do
  case "$arg" in
    --hooks-only) HOOKS_ONLY=1 ;;
    --no-login-item) LOGIN_ITEM=0 ;;
    -h | --help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "csm: unknown option $arg" >&2; exit 2 ;;
  esac
done

say() { printf 'csm: %s\n' "$*"; }
die() { printf 'csm: error: %s\n' "$*" >&2; exit 1; }

command -v jq >/dev/null || die "jq is required (brew install jq)"

# --- 1. hook script ---------------------------------------------------------
mkdir -p "$HOOK_DIR" "$DATA_DIR"
install -m 0755 "$HERE/hooks/csm-hook.sh" "$HOOK_PATH"
say "hook script -> $HOOK_PATH"

# --- 2. merge hook entries into settings.json -------------------------------
mkdir -p "$CLAUDE_DIR"
[ -f "$SETTINGS" ] || echo '{}' >"$SETTINGS"
jq -e 'type == "object"' "$SETTINGS" >/dev/null 2>&1 ||
  die "$SETTINGS is not a valid JSON object; not touching it"

# Command is quoted so a $HOME containing spaces still works.
HOOK_CMD="\"$HOOK_PATH\""
merged=$(jq --arg cmd "$HOOK_CMD" --argjson events "$EVENTS" '
  def ours: (.command? // "") | test("claude-session-monitor/csm-hook\\.sh");
  .hooks = (.hooks // {})
  | reduce $events[] as $e (.;
      if ((.hooks[$e] // []) | any(.[]; any(.hooks[]?; ours))) then .
      else .hooks[$e] = ((.hooks[$e] // []) + [{matcher: "", hooks: [{type: "command", command: $cmd, timeout: 5}]}])
      end)' "$SETTINGS")

if [ "$merged" = "$(jq . "$SETTINGS")" ]; then
  say "hooks already present in $SETTINGS (nothing to change)"
else
  backup="$SETTINGS.csm-backup-$(date +%Y%m%d-%H%M%S)"
  cp -p "$SETTINGS" "$backup"
  target="$SETTINGS"
  [ -L "$SETTINGS" ] && target="$(readlink -f "$SETTINGS")"   # keep symlinked dotfiles intact
  tmp=$(mktemp "$(dirname "$target")/.settings.json.XXXXXX")
  printf '%s\n' "$merged" >"$tmp"
  chmod "$(stat -f %Lp "$target")" "$tmp"
  mv -f "$tmp" "$target"
  say "hooks merged into $SETTINGS (backup: $backup)"
fi

[ "$HOOKS_ONLY" = 1 ] && { say "done (hooks only)"; exit 0; }

# --- 3. build + install the menu bar app ------------------------------------
command -v swiftc >/dev/null || die "swiftc not found; install Xcode Command Line Tools (xcode-select --install) or use --hooks-only"
"$HERE/app/build.sh"

# stop a running copy (LaunchAgent or manual)
launchctl bootout "gui/$(id -u)/$BUNDLE_ID" 2>/dev/null || true
pkill -x ClaudeSessionMonitor 2>/dev/null || true

# migrate from the old bundle id: login item and preferences
LEGACY_PLIST="$HOME/Library/LaunchAgents/$LEGACY_BUNDLE_ID.plist"
if [ -f "$LEGACY_PLIST" ]; then
  launchctl bootout "gui/$(id -u)/$LEGACY_BUNDLE_ID" 2>/dev/null || true
  rm -f "$LEGACY_PLIST"
  say "removed old login item $LEGACY_PLIST"
fi
# `defaults export` succeeds (with an empty dict) even for a missing domain, so check the
# key count, and only delete the old domain once the copy is verified.
pref_count() { defaults export "$1" - 2>/dev/null | plutil -convert json -o - - 2>/dev/null | jq 'length' 2>/dev/null || echo 0; }
if [ "$(pref_count "$LEGACY_BUNDLE_ID")" -gt 0 ]; then
  if [ "$(pref_count "$BUNDLE_ID")" -eq 0 ]; then
    defaults export "$LEGACY_BUNDLE_ID" - | defaults import "$BUNDLE_ID" -
  fi
  if [ "$(pref_count "$BUNDLE_ID")" -gt 0 ]; then
    defaults delete "$LEGACY_BUNDLE_ID" 2>/dev/null || true
    say "preferences migrated from $LEGACY_BUNDLE_ID"
  else
    say "warning: could not migrate preferences from $LEGACY_BUNDLE_ID (left in place)"
  fi
fi

mkdir -p "$HOME/Applications"
rm -rf "$APP_DEST"
ditto "$HERE/app/build/$APP_NAME.app" "$APP_DEST"
# Register the installed copy with LaunchServices and drop the build copy, so Finder and
# notifications resolve the bundle id to this app (and its current icon).
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREGISTER" -u "$HERE/app/build/$APP_NAME.app" 2>/dev/null || true
"$LSREGISTER" -f "$APP_DEST" 2>/dev/null || true
say "app -> $APP_DEST"

# --- 4. open at login (LaunchAgent) -----------------------------------------
if [ "$LOGIN_ITEM" = 1 ]; then
  mkdir -p "$(dirname "$AGENT_PLIST")"
  cat >"$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$BUNDLE_ID</string>
  <key>ProgramArguments</key>
  <array><string>$APP_DEST/Contents/MacOS/ClaudeSessionMonitor</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardErrorPath</key><string>$HOME/.cache/claude-session-monitor/app.log</string>
</dict>
</plist>
EOF
  launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
  say "login item -> $AGENT_PLIST (started)"
else
  open "$APP_DEST"
  say "started $APP_NAME"
fi

say "done. New Claude Code sessions will appear in the menu bar;"
say "sessions that were already running show up after their next prompt."
