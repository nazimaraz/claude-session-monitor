#!/usr/bin/env bash
# Build "Claude Session Monitor.app" into macos/build/ with swiftc (no Xcode project).
# Unofficial. Not affiliated with Anthropic.
#
# CSM_ARCHS="arm64 x86_64" builds a universal app (scripts/package.sh does); the default is
# the host's architecture only.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/build/Claude Session Monitor.app"
ARCHS="${CSM_ARCHS:-$(uname -m)}"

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

slices=()
for arch in $ARCHS; do
  swiftc -O -swift-version 5 \
    -target "$arch-apple-macos13.0" \
    -o "$HERE/build/ClaudeSessionMonitor-$arch" \
    "$HERE"/Sources/*.swift
  slices+=("$HERE/build/ClaudeSessionMonitor-$arch")
done
lipo -create -output "$APP/Contents/MacOS/ClaudeSessionMonitor" "${slices[@]}"
rm -f "${slices[@]}"

# ad-hoc signature: required for notifications to be attributed to the bundle
codesign --force --sign - "$APP" >/dev/null 2>&1 || echo "csm: warning: codesign failed" >&2
echo "csm: built $APP"
