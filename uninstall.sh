#!/usr/bin/env bash
# uninstall.sh — remove everything install.sh (or the app) added, and nothing else.
# Unofficial. Not affiliated with Anthropic.
#
# Removes: our hook entries from settings.json (other hooks untouched), the app, the
# LaunchAgent, the session cache and app preferences, and the hook script of versions
# before 1.2.0. Keeps: settings.json backups (settings.json.csm-backup-*).
set -euo pipefail

APP_NAME="Claude Session Monitor"
BUNDLE_ID="local.claude-session-monitor.menubar"
LEGACY_BUNDLE_ID="local.claude-session-monitor"   # used by versions before 1.1.0
LEGACY_HOOK_DIR="$HOME/.local/share/claude-session-monitor"
CACHE_DIR="$HOME/.cache/claude-session-monitor"
APP_DEST="$HOME/Applications/$APP_NAME.app"     # install.sh puts it here
APP_DOWNLOADED="/Applications/$APP_NAME.app"   # the downloaded app usually goes here
HERE="$(cd "$(dirname "$0")" && pwd)"

say() { printf 'csm: %s\n' "$*"; }

# --- settings.json: drop only our hook handlers ------------------------------
# The app does this itself (also from Preferences > Disconnect). Use the installed copy,
# or the build in this checkout if the app is already gone.
bin=""
for candidate in "$APP_DEST/Contents/MacOS/ClaudeSessionMonitor" \
                 "$APP_DOWNLOADED/Contents/MacOS/ClaudeSessionMonitor" \
                 "$HERE/app/build/$APP_NAME.app/Contents/MacOS/ClaudeSessionMonitor"; do
  [ -x "$candidate" ] && { bin="$candidate"; break; }
done
if [ -n "$bin" ]; then
  "$bin" --uninstall-hooks | sed 's/^/csm: /' || say "warning: could not update settings.json; remove our hooks by hand"
else
  say "warning: app not found; remove the ClaudeSessionMonitor / csm-hook.sh hooks from settings.json by hand"
fi

# --- app, login item, files --------------------------------------------------
for id in "$BUNDLE_ID" "$LEGACY_BUNDLE_ID"; do
  launchctl bootout "gui/$(id -u)/$id" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$id.plist"
  defaults delete "$id" 2>/dev/null || true
done
pkill -x ClaudeSessionMonitor 2>/dev/null || true
for app in "$APP_DEST" "$APP_DOWNLOADED"; do
  [ -d "$app" ] || continue
  # the app's own login item (SMAppService) goes away with the app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -u "$app" 2>/dev/null || true
  rm -rf "$app"
done
rm -rf "$LEGACY_HOOK_DIR" "$CACHE_DIR"
say "removed app, login item, hook script, session cache and preferences"
