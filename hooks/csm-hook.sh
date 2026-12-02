#!/usr/bin/env bash
# csm-hook.sh — Claude Session Monitor hook (macOS).
# Unofficial. Not affiliated with Anthropic.
#
# Wired into Claude Code hooks (SessionStart, UserPromptSubmit, Stop,
# Notification, PreToolUse, PostToolUse, SessionEnd). Reads the hook JSON from stdin and
# keeps one record per session in $CSM_DATA_DIR/<session_id>.json.
#
# Rules: be fast, never block, never print to stdout (UserPromptSubmit stdout is
# injected into Claude's context), never fail loudly — always exit 0.
# Set CSM_DEBUG=1 to log to ~/.cache/claude-session-monitor/csm-hook.log.

exec 3<&0 </dev/null >/dev/null 2>&1   # keep stdin on fd 3, silence everything
trap 'exit 0' EXIT
set +e

DATA_DIR="${CSM_DATA_DIR:-$HOME/.cache/claude-session-monitor/sessions}"
LOG_FILE="${CSM_LOG:-$HOME/.cache/claude-session-monitor/csm-hook.log}"
log() { [ -n "${CSM_DEBUG:-}" ] && printf '%s csm-hook[%s]: %s\n' "$(date '+%F %T')" "$$" "$*" >>"$LOG_FILE"; }

command -v jq >/dev/null || exit 0
input=$(cat <&3)
exec 3<&-
[ -n "$input" ] || exit 0

US=$'\x1f'   # unit separator: non-whitespace, so empty fields don't collapse
IFS="$US" read -r event sid cwd ntype nmsg tool < <(
  jq -r --arg us "$US" '[.hook_event_name, .session_id, .cwd, .notification_type, .message, .tool_name]
                        | map(. // "" | tostring | gsub("[\u001f\n\r]"; " ")) | join($us)' <<<"$input"
)
event="${event:-${1:-}}"

# session ids are UUIDs; refuse anything that could escape the data dir
case "$sid" in '' | *[!A-Za-z0-9_-]*) log "bad session id '$sid'"; exit 0 ;; esac

file="$DATA_DIR/$sid.json"
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
log "$event sid=$sid ntype=$ntype"

# Walk the $PPID chain to find the Claude Code process.
find_claude_pid() {
  local p=$PPID i=0 pp comm args
  while [ "${p:-0}" -gt 1 ] && [ "$i" -lt 20 ]; do
    read -r pp comm < <(ps -o ppid=,comm= -p "$p")
    case "${comm##*/}" in
      claude | claude.exe) echo "$p"; return ;;
      node | bun)
        args=$(ps -o args= -p "$p")
        case "$args" in *claude-code* | */claude | */claude\ *) echo "$p"; return ;; esac ;;
    esac
    p=$pp; i=$((i + 1))
  done
  echo "$PPID"
}

write_atomic() { # $1 = full JSON document
  local tmp
  mkdir -p "$DATA_DIR" || return
  tmp=$(mktemp "$DATA_DIR/.$sid.XXXXXX") || return
  if printf '%s\n' "$1" >"$tmp" && [ -s "$tmp" ]; then
    mv -f "$tmp" "$file"
  else
    rm -f "$tmp"
  fi
}

new_record() {
  jq -n --arg sid "$sid" --arg cwd "$cwd" --argjson pid "$(find_claude_pid)" \
    --arg now "$now" --arg tp "${TERM_PROGRAM:-}" --arg ep "${CLAUDE_CODE_ENTRYPOINT:-}" \
    '{session_id:$sid, cwd:$cwd, pid:$pid, started_at:$now, state:"idle",
      state_since:$now, turn_started_at:null, last_prompt:"", message:"",
      tool:"", term_program:$tp, entrypoint:$ep}'
}

# Where the session runs, as Claude Code reports it: "cli", "claude-desktop", "vscode"…
ENTRYPOINT="${CLAUDE_CODE_ENTRYPOINT:-}"

current() { # existing valid record, or a fresh one; stamped with the entrypoint when known
  if [ -f "$file" ] && jq -e 'type == "object"' "$file" >/dev/null; then cat "$file"; else new_record; fi |
    jq --arg ep "$ENTRYPOINT" 'if $ep != "" then .entrypoint = $ep else . end'
}

set_state() { # $1 = state; only bumps state_since on an actual change
  local out
  out=$(current | jq --arg st "$1" --arg now "$now" --arg msg "${2:-}" '
    (if .state != $st then .state = $st | .state_since = $now else . end)
    | .message = $msg') && write_atomic "$out"
}

case "$event" in
  SessionStart)
    if [ -f "$file" ]; then # resume / compact: refresh pid + cwd (+ entrypoint), keep state
      out=$(current | jq --argjson pid "$(find_claude_pid)" --arg cwd "$cwd" '.pid = $pid | .cwd = $cwd')
    else
      out=$(new_record)
    fi
    write_atomic "$out"
    ;;
  UserPromptSubmit)
    prompt=$(jq -r '(.prompt // "") | gsub("\\s+"; " ") | ltrimstr(" ")
                    | if length > 80 then .[0:79] + "…" else . end' <<<"$input")
    out=$(current | jq --arg now "$now" --arg p "$prompt" '
      .state = "working" | .state_since = $now | .turn_started_at = $now
      | .last_prompt = $p | .message = "" | .tool = ""') && write_atomic "$out"
    ;;
  Stop)
    out=$(current | jq --arg now "$now" '
      (if .state != "idle" then .state = "idle" | .state_since = $now else . end)
      | .message = "" | .tool = ""') && write_atomic "$out"
    ;;
  Notification)
    # "idle_prompt" is Claude nudging after ~60s of inactivity at the prompt;
    # the session is already idle, so don't turn every idle session "waiting".
    if [ "$ntype" = "idle_prompt" ] || { [ -z "$ntype" ] && [[ "$nmsg" == *"waiting for your input"* ]]; }; then
      exit 0
    fi
    set_state waiting "$nmsg"
    ;;
  PreToolUse | PostToolUse)
    # PreToolUse records the running tool (the menu bar shows e.g. "Running command");
    # PostToolUse clears it. Either way a tool is moving, so any pending permission prompt
    # was answered: waiting -> working. No record yet (installed mid-turn, cache cleared):
    # we know it's working, so create one. An idle session stays idle.
    [ "$event" = PreToolUse ] || tool=""
    out=$(current | jq --arg now "$now" --arg tool "$tool" --argjson fresh "$([ -f "$file" ] && echo false || echo true)" '
      (if $fresh or .state == "waiting" then .state = "working" | .state_since = $now | .message = "" else . end)
      | .tool = (if .state == "working" then $tool else "" end)') && write_atomic "$out"
    ;;
  SessionEnd)
    rm -f "$file"
    ;;
esac
exit 0
