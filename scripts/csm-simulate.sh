#!/usr/bin/env bash
# csm-simulate.sh — write fake session records so the menu bar UI can be tested
# without running Claude Code. Unofficial. Not affiliated with Anthropic.
#
# Fake sessions use ids "sim-<name>" and, by default, the pid of the shell you
# run this from, so they stay "live" while that terminal is open (and clicking a
# row focuses that terminal).
#
#   csm-simulate.sh demo                         # 4 sessions in mixed states
#   csm-simulate.sh add <name> <state> [prompt] [seconds-ago]
#                                                # env SIM_TOOL=Bash, SIM_ENTRYPOINT=cli|claude-desktop
#   csm-simulate.sh set <name> <state>           # transition -> triggers notifications
#   csm-simulate.sh finish <name> [seconds]      # working for N s (default 372) -> idle
#   csm-simulate.sh dead <name>                  # record with a dead pid (tests pruning)
#   csm-simulate.sh list
#   csm-simulate.sh clear                        # remove all sim-* records
#
# Env: CSM_DATA_DIR (default ~/.cache/claude-session-monitor/sessions), CSM_SIM_PID.
set -euo pipefail

DATA_DIR="${CSM_DATA_DIR:-$HOME/.cache/claude-session-monitor/sessions}"
PID="${CSM_SIM_PID:-$PPID}"
mkdir -p "$DATA_DIR"
command -v jq >/dev/null || { echo "csm-simulate: jq is required" >&2; exit 1; }

iso() { # seconds ago -> ISO-8601 UTC (BSD date)
  date -u -v-"${1:-0}"S +%Y-%m-%dT%H:%M:%SZ
}

write() { # $1 = id, $2 = json
  local tmp
  tmp=$(mktemp "$DATA_DIR/.$1.XXXXXX")
  printf '%s\n' "$2" >"$tmp" && mv -f "$tmp" "$DATA_DIR/$1.json"
}

check_state() {
  case "$1" in working | waiting | idle) ;; *) echo "state must be working|waiting|idle" >&2; exit 1 ;; esac
}

add() { # name state [prompt] [ago] [pid] [tool] [entrypoint]
  local name=$1 state=$2 prompt=${3:-"Refactor the auth middleware and add tests"} ago=${4:-0} pid=${5:-$PID}
  local tool=${6:-${SIM_TOOL:-}} ep=${7:-${SIM_ENTRYPOINT:-cli}}
  check_state "$state"
  local id="sim-$name" since turn=null msg=""
  since=$(iso "$ago")
  [ "$state" = working ] && turn="\"$since\""
  [ "$state" = waiting ] && msg="Claude needs your permission to use Bash"
  write "$id" "$(jq -n --arg id "$id" --arg cwd "$HOME/Projects/$name" --argjson pid "$pid" \
    --arg started "$(iso $((ago + 600)))" --arg st "$state" --arg since "$since" \
    --argjson turn "$turn" --arg p "$prompt" --arg msg "$msg" --arg tool "$tool" --arg ep "$ep" \
    '{session_id:$id, cwd:$cwd, pid:$pid, started_at:$started, state:$st, state_since:$since,
      turn_started_at:$turn, last_prompt:$p, message:$msg,
      tool:(if $st == "working" then $tool else "" end), entrypoint:$ep,
      term_program:(if $ep == "claude-desktop" then "" else "Apple_Terminal" end)}')"
  echo "added $id ($state)"
}

set_state() { # name state
  local id="sim-$1" now out
  check_state "$2"
  [ -f "$DATA_DIR/$id.json" ] || { echo "no such session: $id" >&2; exit 1; }
  now=$(iso 0)
  out=$(jq --arg st "$2" --arg now "$now" '
    (if .state != $st then .state = $st | .state_since = $now else . end)
    | (if $st == "working" then .turn_started_at = $now else . end)
    | .message = (if $st == "waiting" then "Claude needs your permission to use Bash" else "" end)' \
    "$DATA_DIR/$id.json")
  write "$id" "$out"
  echo "$id -> $2"
}

cmd=${1:-help}
shift || true
case "$cmd" in
  demo)
    add api-server waiting "Run the migration against the staging database" 45 "$PID" Bash claude-desktop
    add web-frontend working "Fix the flaky checkout e2e test in Safari" 1123 "$PID" Bash claude-desktop
    add infra working "Bump terraform providers and plan" 157 "$PID" Edit cli
    add dotfiles idle "Add a zsh alias for git worktrees" 900 "$PID" "" cli
    ;;
  add) add "$@" ;;
  set) set_state "$@" ;;
  finish)
    add "$1" working "Long running task" "${2:-372}"
    sleep 1
    set_state "$1" idle
    ;;
  dead)
    sleep 0 &
    deadpid=$!
    wait "$deadpid" 2>/dev/null || true
    add "${1:-ghost}" working "This session's process is gone" 30 "$deadpid"
    echo "pid $deadpid is dead; the app hides it at once and deletes it within 30s"
    ;;
  list)
    for f in "$DATA_DIR"/*.json; do
      [ -e "$f" ] || continue
      jq -r '"\(.session_id)\t\(.state)\t\(.pid)\t\(.cwd)"' "$f"
    done
    ;;
  clear)
    rm -f "$DATA_DIR"/sim-*.json
    echo "removed sim-* sessions"
    ;;
  *) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
