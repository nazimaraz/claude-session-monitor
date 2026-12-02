#!/usr/bin/env bash
# Build "Claude Session Monitor.app" into app/build/ with swiftc (no Xcode project).
# Unofficial. Not affiliated with Anthropic.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Claude Session Monitor.app"
ARCH="$(uname -m)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$HERE/Info.plist" "$APP/Contents/Info.plist"

# app icon (Finder + notifications): regenerated only when make-icon.swift changes
ICNS="$HERE/build/AppIcon.icns"
if [ ! -f "$ICNS" ] || [ "$HERE/make-icon.swift" -nt "$ICNS" ]; then
  swiftc -O -o "$HERE/build/make-icon" "$HERE/make-icon.swift"
  rm -rf "$HERE/build/AppIcon.iconset"
  "$HERE/build/make-icon" "$HERE/build/AppIcon.iconset"
  iconutil -c icns -o "$ICNS" "$HERE/build/AppIcon.iconset"
fi
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -swift-version 5 \
  -target "$ARCH-apple-macos13.0" \
  -o "$APP/Contents/MacOS/ClaudeSessionMonitor" \
  "$HERE"/Sources/*.swift

# ad-hoc signature: required for notifications to be attributed to the bundle
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "csm: warning: codesign failed" >&2
echo "csm: built $APP"
