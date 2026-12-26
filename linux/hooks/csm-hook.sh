#!/usr/bin/env bash
# Claude Session Monitor — Claude Code hook (unofficial; not affiliated with Anthropic).
#
# Wired to SessionStart, UserPromptSubmit, Stop, StopFailure, Notification, PreToolUse,
# PostToolUse, SubagentStart, SubagentStop and SessionEnd (see shared/PROTOCOL.md). Reads the hook JSON from stdin and maintains one record per session:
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

# Claude Code runs hooks at the same time, e.g. for subagents started together: one at a time
# from here, so none overwrites another's change. The lock is on the folder itself (no extra
# file in it) and is released when the hook exits. Best effort: without flock (util-linux), or
# when the lock isn't free within 2 s (the hook timeout is 5 s), carry on without it.
lock_sessions() {
    command -v flock >/dev/null || return 0
    exec 9<"$CSM_DIR" || return 0
    flock -w 2 9 || echo "csm-hook: no lock on $CSM_DIR, continuing without it" >&2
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
            [[ -d $CSM_DIR ]] || return 0
            lock_sessions
            rm -f -- "$file"
            return 0 ;;
        SessionStart|UserPromptSubmit|Stop|StopFailure|Notification|PreToolUse|PostToolUse) ;;
        SubagentStart|SubagentStop) ;;
        *) return 0 ;;
    esac

    [[ -d $CSM_DIR ]] || mkdir -p "$CSM_DIR" || return 0

    local old="" pid tmp
    pid=$(find_claude_pid)

    lock_sessions
    [[ -f $file ]] && old=$(<"$file")
    tmp=$(mktemp "$CSM_DIR/.tmp.XXXXXX") || return 0
    if jq -c --arg oldraw "$old" --argjson pid "${pid:-0}" \
             --arg entrypoint "${CLAUDE_CODE_ENTRYPOINT:-}" --arg term "${TERM_PROGRAM:-}" '
        def setstate($s; $now): if .state == $s then . else .state = $s | .state_since = $now end;
        def oneline: gsub("[\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");
        def trunc($n): if length > $n then .[0:($n - 1)] + "…" else . end;
        def task_label($i): (($i.description // "") | if . == "" then ($i.command // "") else . end)
                       | tostring | oneline | trunc(60);
        # Background work a tool started or stopped. Commands and monitors are processes
        # (the extension checks they still run); agents last until SubagentStop.
        def background_tasks($in; $now):
            ($in.tool_input // {}) as $i
            | ($in.tool_response | if type == "object" then . else {} end) as $r
            | if ($r.backgroundTaskId // "") != "" then
                  .tasks[$r.backgroundTaskId] = {kind: "command", label: task_label($i), started_at: $now}
              elif $in.tool_name == "Monitor" and ($r.taskId // "") != "" then
                  .tasks[$r.taskId] = {kind: "monitor", label: task_label($i), started_at: $now}
              elif ($r.agentId // "") != "" and .tasks[$r.agentId] != null then
                  .tasks[$r.agentId].label = task_label($i)
              elif ($r.task_id // "") != "" then
                  del(.tasks[$r.task_id])
              else . end;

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
        # the extension reads its end to see a turn the user interrupted (no hook event for that)
        | .transcript_path = ($in.transcript_path // .transcript_path // "")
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
              # a background task that ended
              | ([($in.prompt // "") | capture("<task-id>(?<id>[^<]+)</task-id>[\\s\\S]*<status>(completed|failed|killed|stopped)</status>")?]
                 | .[0].id // null) as $ended
              | (if $ended != null then del(.tasks[$ended]) else . end)
              | .message = "" | .tool = ""
          elif $in.hook_event_name == "Stop" then
              setstate("idle"; $now) | .message = "" | .tool = ""
          elif $in.hook_event_name == "StopFailure" then
              # Sent instead of Stop when an API error (usage limit, auth, server error…)
              # ended the turn. From a subagent (agent_id set) only that subagent ended.
              if ($in.agent_id // "") != "" then del(.tasks[$in.agent_id])
              else setstate("idle"; $now) | .message = "" | .tool = "" end
          elif $in.hook_event_name == "Notification" then
              # idle_prompt = "Claude is waiting for your input" reminder after a
              # turn already ended; auth_success is informational. Neither is a
              # new request for input, so leave the state alone.
              if ($in.notification_type // "") as $t
                 | ($t == "idle_prompt" or $t == "auth_success"
                    or ($t == "" and (($in.message // "") | test("waiting for your input"; "i"))))
              then .
              else setstate("waiting"; $now) | .message = (($in.message // "") | oneline) end
          elif $in.hook_event_name == "SubagentStart" then
              # a subagent runs until SubagentStop; the Agent tool response names it below
              if ($in.agent_id // "") == "" then . else
                  .tasks[$in.agent_id] = {kind: "agent", label: ($in.agent_type // ""), started_at: $now}
              end
          elif $in.hook_event_name == "SubagentStop" then
              if ($in.agent_id // "") == "" then . else del(.tasks[$in.agent_id]) end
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
              | if $in.hook_event_name == "PostToolUse" then background_tasks($in; $now) else . end
          else . end
        | if (.tasks | type) == "object" then
              # keep the 20 newest: finished commands are only seen by their process ending
              .tasks |= (to_entries | sort_by(.value.started_at // "") | .[-20:] | from_entries)
              | if .tasks == {} then del(.tasks) else . end
          else del(.tasks) end
    ' <<<"$input" >"$tmp" && [[ -s $tmp ]]; then
        mv -f -- "$tmp" "$file"
    else
        rm -f -- "$tmp"
    fi
}

main "$@"
exit 0
