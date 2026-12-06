#!/usr/bin/env bash
# install.sh — run the macOS or Linux install.sh for this machine, passing all arguments on.
# Unofficial. Not affiliated with Anthropic.
#
#   ./install.sh [options]   # see macos/install.sh or linux/install.sh for the options
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
case "$(uname -s)" in
  Darwin) exec "$HERE/macos/install.sh" "$@" ;;
  Linux)  exec "$HERE/linux/install.sh" "$@" ;;
  *) echo "csm: unsupported system $(uname -s) (macOS and Linux only)" >&2; exit 1 ;;
esac
