#!/usr/bin/env bash
# Runs the tests of the extension's GNOME-free modules (activity, colors, icons, animations)
# with node. The modules use the .js extension in ES module syntax, so they are copied to
# .mjs files in a temporary directory first.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for f in activity colors icons animations; do
  sed "s#from '\./\([a-zA-Z]*\)\.js'#from './\1.mjs'#" "$HERE/../extension/$f.js" >"$TMP/$f.mjs"
done
cp "$HERE/modules.test.mjs" "$TMP/"
node "$TMP/modules.test.mjs"
