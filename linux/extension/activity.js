// Claude Session Monitor — what a session is doing, as text. No GNOME imports, so it can be
// tested with plain node. Matches Session.activity in the macOS app (macos/Sources/Session.swift).

/** "Running command", "Editing", "Thinking"… for a Claude Code tool name ("" = no tool). */
export function toolLabel(tool) {
    switch (tool ?? '') {
    case '': return 'Thinking';
    case 'Bash': case 'BashOutput': return 'Running command';
    case 'Edit': case 'MultiEdit': case 'NotebookEdit': return 'Editing';
    case 'Write': return 'Writing';
    case 'Read': return 'Reading';
    case 'Grep': case 'Glob': case 'LS': return 'Searching';
    case 'WebFetch': return 'Fetching web';
    case 'WebSearch': return 'Searching web';
    case 'Task': case 'Agent': return 'Delegating';
    case 'TodoWrite': return 'Planning';
    default: {
        // mcp__<server>__<tool> -> "Using <server>"
        if (tool.startsWith('mcp__')) {
            const server = tool.slice(5).split('__')[0];
            if (server && server.length <= 24)
                return `Using ${server}`;
        }
        return 'Using tool';
    }
    }
}

/** Panel text for a session: "Waiting for you", "Idle" or the tool label. */
export function activity(session) {
    if (session.state === 'waiting')
        return 'Waiting for you';
    if (session.state === 'idle')
        return 'Idle';
    return toolLabel(session.tool);
}

/** Row detail state: "running command", "waiting", "in background", "finished", "idle". */
export function stateText(session, finished) {
    if (session.state === 'working') {
        const a = activity(session);
        return a[0].toLowerCase() + a.slice(1);
    }
    if (session.state === 'idle' && session.background?.length > 0)
        return 'in background';
    return finished ? 'finished' : session.state;
}

/**
 * The task a process writes for, from where its stdout points: Claude Code runs each command
 * (foreground ones too, so they can be moved to the background) and monitor as a child
 * process with stdout in `…/<session_id>/tasks/<task_id>.output`. null for any other path
 * or another session.
 */
export function taskIdFromOutput(path, sessionId) {
    const m = /\/([A-Za-z0-9_-]+)\/tasks\/([A-Za-z0-9_-]+)\.output$/.exec(path ?? '');
    return m && m[1] === sessionId ? m[2] : null;
}

const TASK_KINDS = {command: 'Command', monitor: 'Monitor', agent: 'Agent'};

/** An idle session that still runs background tasks. */
export function inBackground(session) {
    return session.state === 'idle' && session.background?.length > 0;
}

/** Top bar text for such a session: "Background command", "Background agent", "3 background tasks". */
export function backgroundActivity(session) {
    const tasks = session.background ?? [];
    if (tasks.length === 1)
        return `Background ${taskKind(tasks[0]).toLowerCase()}`;
    return `${tasks.length} background tasks`;
}

/** When the oldest running background task started (the session's state change if unknown). */
export function backgroundSince(session) {
    const starts = (session.background ?? []).map(t => t.started_at).filter(t => t !== null);
    return starts.length > 0 ? Math.min(...starts) : session.state_since;
}

/** "Agent", "Command" or "Monitor". */
export function taskKind(task) {
    return TASK_KINDS[task.kind] ?? 'Command';
}

/**
 * The session's running background tasks: subagents from the record (SubagentStart until
 * SubagentStop), and the commands and monitors the hook saw go to the background whose
 * process still runs (`liveIds`). Oldest first.
 *
 * A live process the hook didn't record (started before the hook handled background tasks)
 * is a foreground command while the session works, so it counts only while the session is
 * idle, and not while a subagent runs (its foreground commands look the same).
 * @param {{id: string, kind: string, label: string, started_at: number|null}[]} recorded
 * @param {string[]} liveIds
 * @param {boolean} idle
 */
export function backgroundTasks(recorded, liveIds, idle) {
    const byId = new Map(recorded.map(t => [t.id, t]));
    const tasks = recorded.filter(t => t.kind === 'agent');
    for (const id of new Set(liveIds)) {
        const t = byId.get(id);
        if (t && t.kind !== 'agent')
            tasks.push(t);
        else if (!t && idle && !recorded.some(r => r.kind === 'agent'))
            tasks.push({id, kind: 'command', label: '', started_at: null});
    }
    return tasks.sort((a, b) => (a.started_at ?? Infinity) - (b.started_at ?? Infinity) || a.id.localeCompare(b.id));
}

/** Row subtitle: the permission/input message while waiting, else the last prompt. */
export function subtitle(session) {
    if (session.state === 'waiting' && session.message)
        return session.message;
    return readable(session.last_prompt ?? '');
}

/**
 * The prompt without markup the desktop app wraps around pasted text and attachments
 * (`<pasted_content id="…">`, `</pasted_content>`, …), with whitespace collapsed. Only
 * snake_case tags, so a prompt that mentions <div> keeps it; a tag cut off by the hook's
 * 80-character limit is removed too.
 */
export function readable(prompt) {
    // records written before the hook skipped prompts Claude Code submits itself,
    // such as a background task's `<task-notification>…`
    if (/^\s*<[a-z]+(-[a-z]+)+[\s>]/.test(prompt ?? ''))
        return '';
    return (prompt ?? '')
        .replace(/<\/?[a-z]+_[a-z_]+(\s[^>]*)?(>|$)/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
}

/** Shortened to `max` characters with an ellipsis. */
export function truncate(text, max) {
    return text.length > max ? `${text.slice(0, max - 1).trim()}…` : text;
}

/** 12s · 6m 12s · 1h 05m */
export function formatDuration(seconds) {
    const s = Math.max(0, Math.floor(seconds));
    if (s < 60)
        return `${s}s`;
    if (s < 3600)
        return `${Math.floor(s / 60)}m ${s % 60}s`;
    return `${Math.floor(s / 3600)}h ${String(Math.floor((s % 3600) / 60)).padStart(2, '0')}m`;
}

const INTERRUPTED = /^\[Request interrupted by user( for tool use)?\]/;

/**
 * When the user interrupted the session's turn (Esc, the stop button), from the end of its
 * transcript (JSON lines; the first one may be cut): the time in ms of the last message if it
 * is Claude Code's "[Request interrupted by user]" marker, otherwise null. An interruption
 * ends the turn without any hook event. Subagent (sidechain) and meta entries are skipped.
 */
export function interruptedAt(tail) {
    const lines = (tail ?? '').split('\n');
    for (let i = lines.length - 1; i >= 0; i--) {
        let e;
        try {
            e = JSON.parse(lines[i]);
        } catch {
            continue;
        }
        if (!e || (e.type !== 'user' && e.type !== 'assistant') || e.isSidechain || e.isMeta)
            continue;
        if (e.type !== 'user')
            return null;
        const c = e.message?.content;
        const texts = typeof c === 'string' ? [c]
            : Array.isArray(c) ? c.filter(b => b?.type === 'text').map(b => b.text) : [];
        if (!texts.some(t => typeof t === 'string' && INTERRUPTED.test(t.trim())))
            return null;
        const ms = Date.parse(e.timestamp);
        return Number.isNaN(ms) ? null : ms;
    }
    return null;
}

/**
 * A working or waiting session whose turn the user interrupted, shown as idle since then
 * (marked `interrupted`). The interruption must come after the turn started, by 1 s or more:
 * the hook's time is whole seconds, and the marker of an earlier turn can still be last when
 * the next prompt's hook runs.
 */
export function withInterruption(session, interruptMs) {
    if (session.state === 'idle' || interruptMs === null || session.turn_started_at === null ||
        interruptMs < (session.turn_started_at + 1) * 1000)
        return session;
    return {...session, state: 'idle', state_since: Math.floor(interruptMs / 1000), tool: '',
        message: '', interrupted: true};
}

/** The desktop app's built-in environment, which its presets file doesn't name. */
export const THIS_COMPUTER = {id: 'builtin_local', name: 'This computer'};

/**
 * The id of the environment a desktop session is called after, from its parsed session file:
 * the one it was started from, or "This computer" when no environment and no folder were
 * picked (it then runs in a generated `…/scratch-workspaces/…/scratch-<date>-<hex>` folder,
 * whose name says nothing). null: the project folder's name is the better one.
 */
export function environmentId(file) {
    if (typeof file.startedFromEnvironmentId === 'string')
        return file.startedFromEnvironmentId;
    const scratch = typeof file.cwd === 'string' && file.cwd.includes('/scratch-workspaces/');
    return scratch && file.envScopeId === THIS_COMPUTER.id ? THIS_COMPUTER.id : null;
}

/**
 * Environment id -> name: the built-in one, and those in the Claude desktop app's parsed
 * ccd-session-presets.json (`byAccount.<account>.presets[]`). Anything unexpected is skipped.
 */
export function environmentNames(presets) {
    const names = new Map([[THIS_COMPUTER.id, THIS_COMPUTER.name]]);
    for (const account of Object.values(presets?.byAccount ?? {})) {
        for (const preset of Array.isArray(account?.presets) ? account.presets : []) {
            const name = typeof preset?.name === 'string' ? preset.name.trim() : '';
            if (name && typeof preset.id === 'string')
                names.set(preset.id, name);
        }
    }
    return names;
}

/**
 * Folder -> name of the environment made for just that folder, from the same parsed file. The
 * desktop app lists a session that no environment was picked for under the one with its folder;
 * if there are several, under the one used last. Environments with extra folders don't count.
 */
export function environmentFolders(presets) {
    const names = new Map();
    const used = new Map(); // folder -> when the environment in `names` was last used
    for (const account of Object.values(presets?.byAccount ?? {})) {
        for (const preset of Array.isArray(account?.presets) ? account.presets : []) {
            const name = typeof preset?.name === 'string' ? preset.name.trim() : '';
            const {kind, cwd, additionalFolders, variant} = preset?.target ?? {};
            const folder = kind === 'local' && !variant && !additionalFolders?.length ? folderPath(cwd) : null;
            const lastUsed = Number.isFinite(preset?.lastUsedAt) ? preset.lastUsedAt : 0;
            if (!name || !folder || lastUsed < (used.get(folder) ?? 0))
                continue;
            names.set(folder, name);
            used.set(folder, lastUsed);
        }
    }
    return names;
}

/** The folder a desktop session belongs to, from its parsed session file, or null. Not the one
 * Claude works in now: that can be a git worktree (`…/.claude/worktrees/work-1`). */
export function sessionFolder(file) {
    return folderPath(file.originCwd) ?? folderPath(file.cwd);
}

/** A path without trailing slashes, or null if there is none. */
function folderPath(path) {
    return typeof path === 'string' && path ? path.replace(/(?<=.)\/+$/, '') : null;
}

/** What a session is called: the desktop app environment it belongs to, if any, else the
 * project folder's name, or the whole cwd, or "(unknown)". */
export function projectName(session, environment = null) {
    if (environment)
        return environment;
    const cwd = session.cwd ?? '';
    const base = cwd.replace(/\/+$/, '').split('/').pop();
    return base || cwd || '(unknown)';
}

/** Start of the current turn, for the elapsed clock (falls back to the state change). */
export function turnStart(session) {
    return session.turn_started_at ?? session.state_since;
}

const RANK = {waiting: 0, working: 1, idle: 2};

/**
 * Waiting, then working, then idle. Waiting and working: longest-running first; idle: most
 * recent first (so a session limit drops the oldest). Ties by `name`. Same order as macOS.
 */
export function sortSessions(sessions, name = s => projectName(s)) {
    return [...sessions].sort((a, b) => {
        if (RANK[a.state] !== RANK[b.state])
            return RANK[a.state] - RANK[b.state];
        if (a.state_since !== b.state_since)
            return a.state === 'idle' ? b.state_since - a.state_since : a.state_since - b.state_since;
        return name(a).localeCompare(name(b), undefined, {sensitivity: 'base'});
    });
}

/** "APP" for the Claude desktop app, "CLI" for a terminal or editor, "" when unknown. */
export function sourceTag(session) {
    if (!session.entrypoint)
        return '';
    return session.entrypoint === 'claude-desktop' ? 'APP' : 'CLI';
}
