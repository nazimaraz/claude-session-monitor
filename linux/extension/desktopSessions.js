// Claude Session Monitor — maps Claude Code CLI session ids to sessions of the Claude desktop
// app (Code tab), so a click can open that exact session with the app's
// `claude://code/continue?session=local_…` link, and rows can show the session's title and the
// environment it was started from.
// Ported from the macOS app (macos/Sources/DesktopSessions.swift).
//
// The desktop app keeps one metadata file per session at
// ~/.config/Claude/claude-code-sessions/<account>/<org>/local_<id>.json with `sessionId`
// (local_…), `cliSessionId`, `title`, `isArchived`, `lastActivityAt` and `lastFocusedAt`
// (ms since 1970: when the session was last opened in the app). `startedFromEnvironmentId` is
// the environment picked for the session; the names are in ~/.config/Claude/ccd-session-presets.json.
// Without one, `envScopeId` is `builtin_local`: "This computer", or the environment whose folder
// is the session's `originCwd` (`cwd` can be a git worktree of it).
// These are internal, undocumented files: if their format changes, lookups simply fail and the
// caller falls back to focusing the terminal window and to the project folder's name.

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

import {environmentFolders, environmentId, environmentNames, sessionFolder} from './activity.js';

const LOCAL_ID = /^local_[A-Za-z0-9-]{1,64}$/;
const REFRESH_MIN_MS = 1000; // rescan at most once a second

export class DesktopSessions {
    constructor() {
        const file = name => Gio.File.new_for_path(
            GLib.build_filenamev([GLib.get_user_config_dir(), 'Claude', name]));
        this._root = file('claude-code-sessions');
        this._presets = file('ccd-session-presets.json');
        this._cache = new Map(); // path -> {mtime, entry}
        // names: environment id -> name; folders: folder -> name
        this._environments = {mtime: null, names: environmentNames(null), folders: environmentFolders(null)};
        this._lastRefresh = 0;
    }

    /** The desktop session for a CLI session id, if the desktop app owns one. */
    entry(cliSessionId) {
        if (!cliSessionId)
            return null;
        this._refresh();
        let best = null;
        for (const {entry} of this._cache.values()) {
            if (!entry?.cliIds.has(cliSessionId))
                continue;
            if (!best ||
                (best.isArchived && !entry.isArchived) ||
                (best.isArchived === entry.isArchived && entry.lastActivity > best.lastActivity))
                best = entry;
        }
        return best;
    }

    /** The name of the environment the desktop app lists the session under: the one it was
     * started from, else the one with its folder. null: not a desktop session, no environment
     * with that folder, or the environment was deleted since. */
    environmentName(cliSessionId) {
        const entry = this.entry(cliSessionId);
        if (!entry)
            return null;
        const {names, folders} = this._environments;
        return (entry.environmentId ? names.get(entry.environmentId) : folders.get(entry.folder)) ?? null;
    }

    /** The project folder of a desktop session, also while it works in a worktree, or null. */
    folder(cliSessionId) {
        return this.entry(cliSessionId)?.folder ?? null;
    }

    /** The session the app shows now (or showed last): the one opened most recently. */
    focusedEntry() {
        this._refresh();
        let best = null;
        for (const {entry} of this._cache.values()) {
            if (entry && !entry.isArchived && entry.lastFocused !== null &&
                (!best || entry.lastFocused > best.lastFocused))
                best = entry;
        }
        return best;
    }

    /** Opens the session in the Claude desktop app. Returns false if there is none. */
    open(cliSessionId) {
        const entry = this.entry(cliSessionId);
        if (!entry)
            return false;
        try {
            return Gio.AppInfo.launch_default_for_uri(`claude://code/continue?session=${entry.localId}`, null);
        } catch (e) {
            console.warn(`[csm] could not open desktop session ${entry.localId}: ${e.message}`);
            return false;
        }
    }

    _refresh() {
        const now = Date.now();
        if (now - this._lastRefresh < REFRESH_MIN_MS)
            return;
        this._lastRefresh = now;
        this._refreshEnvironments();
        const seen = new Set();
        for (const account of children(this._root, Gio.FileType.DIRECTORY)) {
            for (const org of children(account, Gio.FileType.DIRECTORY)) {
                for (const file of children(org, Gio.FileType.REGULAR)) {
                    const name = file.get_basename();
                    if (!name.startsWith('local_') || !name.endsWith('.json'))
                        continue;
                    const path = file.get_path();
                    seen.add(path);
                    const mtime = modified(file);
                    if (mtime === null || this._cache.get(path)?.mtime === mtime)
                        continue;
                    this._cache.set(path, {mtime, entry: parse(file)});
                }
            }
        }
        for (const path of [...this._cache.keys()]) {
            if (!seen.has(path))
                this._cache.delete(path);
        }
    }

    _refreshEnvironments() {
        const mtime = modified(this._presets);
        if (mtime === this._environments.mtime)
            return;
        let presets = null;
        try {
            presets = readJson(this._presets);
        } catch {
            // missing or unreadable: rows show the project folder's name
        }
        this._environments = {mtime, names: environmentNames(presets), folders: environmentFolders(presets)};
    }
}

/** When the file last changed (µs since 1970), or null if it can't be read. */
function modified(file) {
    try {
        const info = file.query_info('time::modified,time::modified-usec', Gio.FileQueryInfoFlags.NONE, null);
        return info.get_attribute_uint64('time::modified') * 1e6 + info.get_attribute_uint32('time::modified-usec');
    } catch {
        return null;
    }
}

function readJson(file) {
    const [, bytes] = file.load_contents(null);
    return JSON.parse(new TextDecoder().decode(bytes));
}

function children(dir, type) {
    const out = [];
    let en = null;
    try {
        en = dir.enumerate_children('standard::name,standard::type,standard::is-hidden',
            Gio.FileQueryInfoFlags.NONE, null);
        let info;
        while ((info = en.next_file(null))) {
            if (!info.get_is_hidden() && info.get_file_type() === type)
                out.push(dir.get_child(info.get_name()));
        }
    } catch {
        // missing directory: no desktop app sessions
    } finally {
        en?.close(null);
    }
    return out;
}

function parse(file) {
    try {
        const obj = readJson(file);
        if (typeof obj?.sessionId !== 'string' || !LOCAL_ID.test(obj.sessionId))
            return null;
        const cliIds = new Set(['cliSessionId', 'lastAssistantCliSessionId']
            .map(k => obj[k]).filter(v => typeof v === 'string' && v));
        if (cliIds.size === 0)
            return null;
        return {
            localId: obj.sessionId,
            title: typeof obj.title === 'string' && obj.title ? obj.title : null,
            environmentId: environmentId(obj),
            folder: sessionFolder(obj),
            cliIds,
            isArchived: obj.isArchived === true,
            lastActivity: Number.isFinite(obj.lastActivityAt) ? obj.lastActivityAt : 0,
            lastFocused: Number.isFinite(obj.lastFocusedAt) ? obj.lastFocusedAt / 1000 : null, // seconds
        };
    } catch {
        return null;
    }
}
