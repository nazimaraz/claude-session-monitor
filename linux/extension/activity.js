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

/** Row detail state: "running command", "waiting", "finished", "idle". */
export function stateText(session, finished) {
    if (session.state === 'working') {
        const a = activity(session);
        return a[0].toLowerCase() + a.slice(1);
    }
    return finished ? 'finished' : session.state;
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

/** The project folder's name, or the whole cwd, or "(unknown)". */
export function projectName(session) {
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
 * recent first (so a session limit drops the oldest). Same order as macOS.
 */
export function sortSessions(sessions) {
    return [...sessions].sort((a, b) => {
        if (RANK[a.state] !== RANK[b.state])
            return RANK[a.state] - RANK[b.state];
        if (a.state_since !== b.state_since)
            return a.state === 'idle' ? b.state_since - a.state_since : a.state_since - b.state_since;
        return projectName(a).localeCompare(projectName(b), undefined, {sensitivity: 'base'});
    });
}

/** "APP" for the Claude desktop app, "CLI" for a terminal or editor, "" when unknown. */
export function sourceTag(session) {
    if (!session.entrypoint)
        return '';
    return session.entrypoint === 'claude-desktop' ? 'APP' : 'CLI';
}
