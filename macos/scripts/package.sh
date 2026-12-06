#!/usr/bin/env bash
# package.sh — build the universal app and package it for download (used by the Release
# workflow). Unofficial. Not affiliated with Anthropic.
#
#   scripts/package.sh     # -> dist/ClaudeSessionMonitor-<version>.dmg, .zip, SHA256SUMS
#
# The app is signed ad hoc, not with a Developer ID, and not notarized: macOS asks the user
# to confirm the first launch (README › Install).
set -euo pipefail

MAC="$(cd "$(dirname "$0")/.." && pwd)"   # macos/
ROOT="$(cd "$MAC/.." && pwd)"            # repository root
APP_NAME="Claude Session Monitor"
APP="$MAC/build/$APP_NAME.app"
DIST="$ROOT/dist"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$MAC/Info.plist")"
BASE="ClaudeSessionMonitor-$VERSION"

CSM_ARCHS="arm64 x86_64" "$MAC/build.sh"
archs="$(lipo -archs "$APP/Contents/MacOS/ClaudeSessionMonitor")"
[ "$archs" = "x86_64 arm64" ] || [ "$archs" = "arm64 x86_64" ] || { echo "csm: unexpected architectures: $archs" >&2; exit 1; }
codesign --verify --strict "$APP"

rm -rf "$DIST"
mkdir -p "$DIST"

# zip: ditto keeps the bundle's symlinks, permissions and signature intact
ditto -c -k --keepParent "$APP" "$DIST/$BASE.zip"

# dmg: the app next to an Applications link, to drag it across
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$APP" "$stage/$APP_NAME.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$DIST/$BASE.dmg"

(cd "$DIST" && shasum -a 256 "$BASE.dmg" "$BASE.zip" >SHA256SUMS)
echo "csm: packaged $VERSION:"
ls -lh "$DIST"
