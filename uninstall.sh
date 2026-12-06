#!/usr/bin/env bash
# uninstall.sh — run the macOS or Linux uninstall.sh for this machine, passing all arguments on.
# Unofficial. Not affiliated with Anthropic.
#
#   ./uninstall.sh [options]   # see macos/uninstall.sh or linux/uninstall.sh for the options
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)" in
  Darwin) exec "$HERE/macos/uninstall.sh" "$@" ;;
  Linux)  exec "$HERE/linux/uninstall.sh" "$@" ;;
  *) echo "csm: unsupported system $(uname -s) (macOS and Linux only)" >&2; exit 1 ;;
esac
