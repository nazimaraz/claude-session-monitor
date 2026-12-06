#!/usr/bin/env bash
# Claude Session Monitor — Claude Code hook (unofficial; not affiliated with Anthropic).
#
# Wired to SessionStart, UserPromptSubmit, Stop, Notification, PreToolUse,
# PostToolUse and SessionEnd (the same events as the macOS app, see shared/PROTOCOL.md). Reads the hook JSON from stdin and maintains one record per session:
#   ${XDG_CACHE_HOME:-~/.cache}/claude-session-monitor/sessions/<session_id>.json
#
# Contract: fast, silent on stdout (SessionStart/UserPromptSubmit stdout would be
# injected into Claude's context), and ALWAYS exits 0.
# Errors are logged to .../claude-session-monitor/csm-hook.log when that file exists
# (create it to turn logging on, delete it to turn it off) or CSM_DEBUG is set.
# Records use the same format as the macOS app: ISO-8601 UTC timestamps.

CSM_BASE="${XDG_CACHE_HOME:-$HOME/.cache}/claude-session-monitor"
CSM_DIR="${CSM_DATA_DIR:-$CSM_BASE/sessions}"

exec >/dev/null
if [[ -n ${CSM_DEBUG:-} || -f $CSM_BASE/csm-hook.log ]]; then
    mkdir -p "$CSM_BASE" 2>/dev/null
    exec 2>>"$CSM_BASE/csm-hook.log"
else
    exec 2>/dev/null
fi

# Walk the parent chain to find the Claude Code process (comm "claude", or a
# node process running the npm-installed CLI). Fallback: the first ancestor that
# is not a shell, which is whatever spawned the hook.
find_claude_pid() {
    local pid=$PPID name ppid key val fallback="" i
    for ((i = 0; i < 20; i++)); do
        [[ $pid =~ ^[0-9]+$ ]] || break
        ((pid > 1)) || break
        read -r name <"/proc/$pid/comm" || break
        if [[ $name == claude ]]; then
            echo "$pid"; return
        fi
        if [[ $name == node ]]; then
            local cmd
            cmd=$(tr '\0' ' ' <"/proc/$pid/cmdline")
            [[ $cmd == *claude* ]] && { echo "$pid"; return; }
        fi
        case $name in
            sh|bash|dash|zsh|fish|timeout|env) ;;
            *) [[ -z $fallback ]] && fallback=$pid ;;
        esac
        ppid=""
        while read -r key val; do
            [[ $key == PPid: ]] && { ppid=$val; break; }
        done <"/proc/$pid/status"
        pid=$ppid
    done
    echo "${fallback:-$PPID}"
}

main() {
    command -v jq >/dev/null || return 0

    local input event sid
    input=$(cat) || return 0
    [[ -n $input ]] || return 0

    IFS=$'\t' read -r event sid < <(jq -r '[.hook_event_name // "", .session_id // ""] | @tsv' <<<"$input") || return 0
    # session ids are UUIDs; refuse anything that could escape the directory
    [[ -n $sid && $sid =~ ^[A-Za-z0-9_-]+$ ]] || return 0

    local file="$CSM_DIR/$sid.json"

    case $event in
        SessionEnd)
            rm -f -- "$file"
            return 0 ;;
        SessionStart|UserPromptSubmit|Stop|Notification|PreToolUse|PostToolUse) ;;
        *) return 0 ;;
    esac

    [[ -d $CSM_DIR ]] || mkdir -p "$CSM_DIR" || return 0

    local old="" pid
    [[ -f $file ]] && old=$(<"$file")
    pid=$(find_claude_pid)

    local tmp
    tmp=$(mktemp "$CSM_DIR/.tmp.XXXXXX") || return 0
    if jq -c --arg oldraw "$old" --argjson pid "${pid:-0}" \
             --arg entrypoint "${CLAUDE_CODE_ENTRYPOINT:-}" --arg term "${TERM_PROGRAM:-}" '
        def setstate($s; $now): if .state == $s then . else .state = $s | .state_since = $now end;
        def oneline: gsub("[\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");
        def trunc($n): if length > $n then .[0:($n - 1)] + "…" else . end;

        (now | floor | todate) as $now
        | . as $in
        | ($oldraw | if . == "" then null else (try fromjson catch null) end) as $old
        | ($old // {
              session_id: $in.session_id, cwd: "", pid: 0,
              started_at: $now, state: "idle", state_since: $now,
              last_prompt: "", turn_started_at: null,
              message: "", tool: "", entrypoint: "", term_program: $term
          })
        | if $entrypoint != "" then .entrypoint = $entrypoint else . end
        | .session_id = $in.session_id
        | .cwd = ($in.cwd // .cwd // "")
        | .pid = (if $pid > 0 then $pid else .pid end)
        | del(.updated_at)
        | if $in.hook_event_name == "SessionStart" then
              # new record: idle. resume / compact / clear of a known session: keep its state
              # (pid and cwd were refreshed above)
              .
          elif $in.hook_event_name == "UserPromptSubmit" then
              .state = "working" | .state_since = $now | .turn_started_at = $now
              # Claude Code also submits messages of its own as prompts, e.g. the
              # <task-notification> of a finished background task (a kebab-case tag; the
              # wrappers of the desktop app are snake_case): keep the last real prompt.
              | (($in.prompt // "") | test("^\\s*<[a-z]+(-[a-z]+)+[\\s>]")) as $injected
              | (if $injected then . else .last_prompt = (($in.prompt // "") | oneline | trunc(80)) end)
              | .message = "" | .tool = ""
          elif $in.hook_event_name == "Stop" then
              setstate("idle"; $now) | .message = "" | .tool = ""
          elif $in.hook_event_name == "Notification" then
              # idle_prompt = "Claude is waiting for your input" reminder after a
              # turn already ended; auth_success is informational. Neither is a
              # new request for input, so leave the state alone.
              if ($in.notification_type // "") as $t
                 | ($t == "idle_prompt" or $t == "auth_success"
                    or ($t == "" and (($in.message // "") | test("waiting for your input"; "i"))))
              then .
              else setstate("waiting"; $now) | .message = (($in.message // "") | oneline) end
          elif $in.hook_event_name == "PreToolUse" or $in.hook_event_name == "PostToolUse" then
              # PreToolUse records the running tool, PostToolUse clears it. Either way a
              # tool is moving, so a pending permission prompt was answered: waiting ->
              # working. No record yet (installed mid-turn, cache cleared): it is working.
              # An idle session stays idle.
              (if $old == null or .state == "waiting" then
                   .state = "working" | .state_since = $now | .message = ""
               else . end)
              | .tool = (if .state == "working" and $in.hook_event_name == "PreToolUse"
                         then ($in.tool_name // "") else "" end)
          else . end
    ' <<<"$input" >"$tmp" && [[ -s $tmp ]]; then
        mv -f -- "$tmp" "$file"
    else
        rm -f -- "$tmp"
    fi
}

main "$@"
exit 0
