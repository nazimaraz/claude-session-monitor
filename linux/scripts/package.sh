#!/usr/bin/env bash
# package.sh — package the Linux version for download (used by the Release Linux workflow).
# Unofficial. Not affiliated with Anthropic.
#
#   linux/scripts/package.sh   # -> dist/claude-session-monitor-linux-<version>.tar.gz,
#                              #    .shell-extension.zip, SHA256SUMS
#
# The .tar.gz holds install.sh, uninstall.sh, the hook and the extension (extract and run
# ./install.sh). The .shell-extension.zip is the extension alone, with the hook it installs
# on Connect, for `gnome-extensions install`.
set -euo pipefail

LINUX="$(cd "$(dirname "$0")/.." && pwd)"   # linux/
ROOT="$(cd "$LINUX/.." && pwd)"            # repository root
DIST="$ROOT/dist"
UUID="claude-session-monitor@local"
VERSION="$(jq -r '."version-name"' "$LINUX/extension/metadata.json")"
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "csm: bad version-name in metadata.json: $VERSION" >&2; exit 1; }
BASE="claude-session-monitor-linux-$VERSION"

command -v glib-compile-schemas >/dev/null || { echo "csm: glib-compile-schemas is required" >&2; exit 1; }
command -v zip >/dev/null || { echo "csm: zip is required" >&2; exit 1; }

rm -rf "$DIST"
mkdir -p "$DIST"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

# tar.gz: the installer layout of linux/ (install.sh finds hooks/ and extension/ next to it)
pkg="$stage/$BASE"
mkdir -p "$pkg"
cp -r "$LINUX/extension" "$LINUX/hooks" "$pkg/"
cp "$LINUX/install.sh" "$LINUX/uninstall.sh" "$LINUX/README.md" "$LINUX/CHANGELOG.md" "$ROOT/LICENSE" "$pkg/"
tar -C "$stage" --sort=name --owner=0 --group=0 --numeric-owner \
    --mtime="@${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct)}" \
    -czf "$DIST/$BASE.tar.gz" "$BASE"

# shell-extension.zip: what install.sh puts in the extensions folder, schemas compiled
ext="$stage/$UUID"
cp -r "$LINUX/extension" "$ext"
install -m 755 "$LINUX/hooks/csm-hook.sh" "$ext/csm-hook.sh"
glib-compile-schemas --strict "$ext/schemas"
(cd "$ext" && zip -qrX "$DIST/$BASE.shell-extension.zip" .)

(cd "$DIST" && sha256sum "$BASE.tar.gz" "$BASE.shell-extension.zip" >SHA256SUMS)
echo "csm: packaged Linux $VERSION:"
ls -lh "$DIST"
