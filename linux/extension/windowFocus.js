// Claude Session Monitor — mapping a session PID to its terminal window.
//
// TODO(best effort): this walks the Claude process's parent chain and picks a
// window whose owning PID is one of those ancestors. It works for terminals that
// are an ancestor of the shell (GNOME Terminal via gnome-terminal-server, Ptyxis,
// Kitty, Alacritty, VS Code, ...). It cannot find the window when the session
// runs under tmux/screen (the server is detached from the terminal), over ssh,
// or in a container. When one terminal process owns several windows, the window
// whose title mentions the project folder wins, then the most recently used one.
// It never focuses a specific *tab*.

import GLib from 'gi://GLib';
import Meta from 'gi://Meta';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';

const MAX_DEPTH = 32;

/** PIDs from `pid` up to (not including) init. */
export function ancestorPids(pid) {
    const chain = [];
    let cur = pid;
    for (let i = 0; i < MAX_DEPTH && Number.isInteger(cur) && cur > 1; i++) {
        chain.push(cur);
        let text;
        try {
            const [ok, bytes] = GLib.file_get_contents(`/proc/${cur}/status`);
            if (!ok)
                break;
            text = new TextDecoder().decode(bytes);
        } catch {
            break;
        }
        const m = /^PPid:\s+(\d+)/m.exec(text);
        cur = m ? parseInt(m[1], 10) : 0;
    }
    return chain;
}

/** Best-effort: the Meta.Window that hosts the given session, or null. */
export function findSessionWindow(session) {
    if (!session?.pid)
        return null;
    const chain = ancestorPids(session.pid);
    if (chain.length === 0)
        return null;
    const rank = new Map(chain.map((p, i) => [p, i])); // closer ancestor = better

    const project = GLib.path_get_basename(session.cwd || '');
    const candidates = global.get_window_actors()
        .map(a => a.get_meta_window())
        .filter(w => w && w.get_window_type() === Meta.WindowType.NORMAL && rank.has(w.get_pid()));
    if (candidates.length === 0)
        return null;

    const titleHit = w => (project && (w.get_title() ?? '').includes(project) ? 0 : 1);
    candidates.sort((a, b) =>
        rank.get(a.get_pid()) - rank.get(b.get_pid()) ||
        titleHit(a) - titleHit(b) ||
        b.get_user_time() - a.get_user_time());
    return candidates[0];
}

/** Focus the session's terminal window. Returns true when a window was found. */
export function focusSessionWindow(session) {
    const win = findSessionWindow(session);
    if (!win)
        return false;
    Main.activateWindow(win);
    return true;
}

export function isSessionWindowFocused(session) {
    const focused = global.display.get_focus_window();
    return focused !== null && focused === findSessionWindow(session);
}
