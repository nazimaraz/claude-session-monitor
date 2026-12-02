#!/usr/bin/env bash
# install.sh — build Claude Session Monitor from source and install it (macOS).
# Unofficial. Not affiliated with Anthropic.
#
#   ./install.sh                  # build + install the app, connect the hooks, open at login
#   ./install.sh --no-login-item  # don't add the LaunchAgent
#
# The app is its own hook handler (`ClaudeSessionMonitor --hook`), so nothing else is
# installed. Connecting the hooks backs up settings.json first and only touches our
# entries; it also replaces the hook script used by earlier versions. Safe to re-run.
set -euo pipefail

APP_NAME="Claude Session Monitor"
BUNDLE_ID="local.claude-session-monitor.menubar"
LEGACY_BUNDLE_ID="local.claude-session-monitor"   # used by versions before 1.1.0
HERE="$(cd "$(dirname "$0")" && pwd)"
LEGACY_HOOK_DIR="$HOME/.local/share/claude-session-monitor"   # bash hook, before 1.2.0
APP_DEST="$HOME/Applications/$APP_NAME.app"
APP_BIN="$APP_DEST/Contents/MacOS/ClaudeSessionMonitor"
AGENT_PLIST="$HOME/Library/LaunchAgents/$BUNDLE_ID.plist"

LOGIN_ITEM=1
for arg in "$@"; do
  case "$arg" in
    --no-login-item) LOGIN_ITEM=0 ;;
    -h | --help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "csm: unknown option $arg" >&2; exit 2 ;;
  esac
done

say() { printf 'csm: %s\n' "$*"; }
die() { printf 'csm: error: %s\n' "$*" >&2; exit 1; }

# --- 1. build -----------------------------------------------------------------
command -v swiftc >/dev/null || die "swiftc not found; install Xcode Command Line Tools (xcode-select --install)"
"$HERE/app/build.sh"

# --- 2. install the app ---------------------------------------------------------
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
# `defaults export` succeeds (with an empty dict) even for a missing domain, so count the
# keys, and only delete the old domain once the copy is verified.
pref_count() { defaults export "$1" - 2>/dev/null | grep -c '<key>' || true; }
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

# --- 3. connect the hooks (the app writes them; no first-launch prompt then) ----------
"$APP_BIN" --install-hooks | sed 's/^/csm: /'
if [ -d "$LEGACY_HOOK_DIR" ]; then
  rm -rf "$LEGACY_HOOK_DIR"
  say "removed the old hook script ($LEGACY_HOOK_DIR)"
fi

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
  <array><string>$APP_BIN</string></array>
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
