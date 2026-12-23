// Claude Session Monitor — session record store.
// Watches the sessions directory with Gio.FileMonitor (event driven) and keeps a
// Map<session_id, record> of live sessions, each with its running background tasks. Two things
// are looked at on a timer because no hook event reports them: background commands ending,
// and the user interrupting a turn (read from the end of the session's transcript). Same rules as the macOS app
// (macos/Sources/SessionStore.swift): records whose process is gone are hidden at once and
// deleted by the 30 s prune, which also deletes unreadable records older than a day.

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

import {taskIdFromOutput, backgroundTasks, interruptedAt, withInterruption} from './activity.js';

export const STATE_ORDER = {waiting: 0, working: 1, idle: 2};
const STALE_UNREADABLE_S = 86400;

const RELOAD_DEBOUNCE_MS = 75;
const PRUNE_INTERVAL_S = 30;
// background commands end without a hook event, so their processes are looked at this often
const TASKS_INTERVAL_S = 3;
// how much of a transcript's end is read to find an interruption
const TRANSCRIPT_TAIL_BYTES = 64 * 1024;

export function sessionsDir() {
    return GLib.build_filenamev([GLib.get_user_cache_dir(), 'claude-session-monitor', 'sessions']);
}

export function isPidAlive(pid) {
    if (!Number.isInteger(pid) || pid <= 1)
        return false;
    return GLib.file_test(`/proc/${pid}`, GLib.FileTest.EXISTS);
}

/** Seconds since 1970 from an ISO-8601 string (the format both hooks write) or a number
 * (records from Linux versions before the formats were shared). */
export function toSeconds(value) {
    if (typeof value === 'number')
        return Number.isFinite(value) ? value : null;
    if (typeof value === 'string') {
        const ms = Date.parse(value);
        return Number.isNaN(ms) ? null : Math.floor(ms / 1000);
    }
    return null;
}

function readText(path) {
    try {
        const [ok, bytes] = GLib.file_get_contents(path);
        return ok ? new TextDecoder().decode(bytes) : '';
    } catch {
        return '';
    }
}

/** Direct children of a process (over all its threads). */
function childPids(pid) {
    const pids = [];
    let en = null;
    try {
        en = Gio.File.new_for_path(`/proc/${pid}/task`).enumerate_children('standard::name',
            Gio.FileQueryInfoFlags.NONE, null);
        let info;
        while ((info = en.next_file(null))) {
            for (const child of readText(`/proc/${pid}/task/${info.get_name()}/children`).split(/\s+/)) {
                if (/^\d+$/.test(child))
                    pids.push(Number(child));
            }
        }
    } catch {
        // the process ended, or /proc/<pid>/task is not readable
    } finally {
        en?.close(null);
    }
    return pids;
}

/** Ids of the session's commands and monitors whose process still runs (foreground ones too). */
export function liveTaskIds(pid, sessionId) {
    if (!isPidAlive(pid))
        return [];
    const ids = [];
    for (const child of childPids(pid)) {
        let target = null;
        try {
            target = GLib.file_read_link(`/proc/${child}/fd/1`);
        } catch {
            continue;
        }
        const id = taskIdFromOutput(target, sessionId);
        if (id)
            ids.push(id);
    }
    return ids;
}

function parseTasks(value) {
    if (!value || typeof value !== 'object' || Array.isArray(value))
        return [];
    return Object.entries(value)
        .filter(([id, t]) => /^[A-Za-z0-9_-]+$/.test(id) && t && typeof t === 'object')
        .map(([id, t]) => ({
            id,
            kind: ['agent', 'command', 'monitor'].includes(t.kind) ? t.kind : 'command',
            label: typeof t.label === 'string' ? t.label : '',
            started_at: toSeconds(t.started_at),
        }));
}

/** The last bytes of a file, or '' when it can't be read. */
function readTail(file, size) {
    let stream = null;
    try {
        stream = file.read(null);
        const offset = Math.max(0, size - TRANSCRIPT_TAIL_BYTES);
        if (offset > 0)
            stream.seek(offset, GLib.SeekType.SET, null);
        const bytes = stream.read_bytes(TRANSCRIPT_TAIL_BYTES, null);
        return new TextDecoder().decode(bytes.toArray());
    } catch {
        return '';
    } finally {
        stream?.close(null);
    }
}

// transcript path -> {key: size and mtime, at: interruptedAt() of its end}
const interruptCache = new Map();

/** When the user interrupted the session's turn, per its transcript; null when not. A
 * transcript is read again only once it changed. */
function transcriptInterruptedAt(path) {
    if (!path)
        return null;
    const file = Gio.File.new_for_path(path);
    let info;
    try {
        info = file.query_info('standard::size,time::modified,time::modified-usec',
            Gio.FileQueryInfoFlags.NONE, null);
    } catch {
        return null;
    }
    const size = info.get_size();
    const key = `${size}:${info.get_attribute_uint64('time::modified')}.${info.get_attribute_uint32('time::modified-usec')}`;
    const cached = interruptCache.get(path);
    if (cached?.key === key)
        return cached.at;
    const at = interruptedAt(readTail(file, size));
    if (interruptCache.size > 100)
        interruptCache.clear();
    interruptCache.set(path, {key, at});
    return at;
}

/** The record as shown: an interrupted turn as idle, and its running background tasks. */
function derive(rec) {
    const shown = rec.state === 'idle' ? rec : withInterruption(rec, transcriptInterruptedAt(rec.transcript_path));
    return {...shown, background: backgroundTasks(shown.tasks, liveTaskIds(shown.pid, shown.session_id), shown.state === 'idle')};
}

const shownKey = rec => `${rec.state}|${rec.background.map(t => `${t.id}:${t.label}`).join(',')}`;

function isRecordName(name) {
    return name && name.endsWith('.json') && !name.startsWith('.');
}

function parseRecord(text) {
    let r;
    try {
        r = JSON.parse(text);
    } catch {
        return null;
    }
    if (!r || typeof r.session_id !== 'string' || !(r.state in STATE_ORDER))
        return null;
    const num = toSeconds;
    const str = v => (typeof v === 'string' ? v : '');
    return {
        session_id: r.session_id,
        cwd: typeof r.cwd === 'string' ? r.cwd : '',
        pid: Number.isInteger(r.pid) ? r.pid : 0,
        started_at: num(r.started_at),
        state: r.state,
        state_since: num(r.state_since) ?? Math.floor(Date.now() / 1000),
        last_prompt: typeof r.last_prompt === 'string' ? r.last_prompt : '',
        turn_started_at: num(r.turn_started_at),
        message: str(r.message),
        tool: str(r.tool),
        entrypoint: str(r.entrypoint),
        term_program: str(r.term_program),
        transcript_path: /^\/.*\.jsonl$/.test(str(r.transcript_path)) ? r.transcript_path : '',
        tasks: parseTasks(r.tasks),
    };
}

export class SessionStore {
    /**
     * @param {(prev: Map, next: Map, initial: boolean) => void} onChange
     */
    constructor(onChange) {
        this._onChange = onChange;
        this._sessions = new Map();
        this._dir = Gio.File.new_for_path(sessionsDir());
        this._monitor = null;
        this._monitorId = 0;
        this._reloadId = 0;
        this._pruneId = 0;
        this._tasksId = 0;
        this._rearmId = 0;
    }

    get sessions() {
        return this._sessions;
    }

    start() {
        this._arm();
        this._prune();
        this._reload(true);

        this._pruneId = GLib.timeout_add_seconds(GLib.PRIORITY_LOW, PRUNE_INTERVAL_S, () => {
            this._prune();
            return GLib.SOURCE_CONTINUE;
        });
        this._tasksId = GLib.timeout_add_seconds(GLib.PRIORITY_LOW, TASKS_INTERVAL_S, () => {
            this._recheckTasks();
            return GLib.SOURCE_CONTINUE;
        });
    }

    /** Background commands come and go, and a turn can be interrupted, without touching the
     * records: look at the processes and the transcripts. */
    _recheckTasks() {
        let changed = false;
        const next = new Map();
        for (const [id, rec] of this._sessions) {
            const fresh = derive(rec);
            changed ||= shownKey(fresh) !== shownKey(rec);
            next.set(id, fresh);
        }
        if (changed)
            this._emit(next, false);
    }

    _arm() {
        try {
            this._dir.make_directory_with_parents(null);
        } catch (e) {
            if (!e.matches(Gio.IOErrorEnum, Gio.IOErrorEnum.EXISTS))
                console.error(`[csm] cannot create ${this._dir.get_path()}: ${e.message}`);
        }
        try {
            this._monitor = this._dir.monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, null);
            this._monitorId = this._monitor.connect('changed',
                (_m, file, otherFile, type) => this._onMonitorEvent(file, otherFile, type));
        } catch (e) {
            console.error(`[csm] cannot monitor ${this._dir.get_path()}: ${e.message}`);
        }
    }

    _disarm() {
        if (this._monitor) {
            if (this._monitorId)
                this._monitor.disconnect(this._monitorId);
            this._monitor.cancel();
        }
        this._monitor = null;
        this._monitorId = 0;
    }

    stop() {
        this._disarm();
        if (this._rearmId)
            GLib.source_remove(this._rearmId);
        this._rearmId = 0;
        if (this._reloadId)
            GLib.source_remove(this._reloadId);
        if (this._pruneId)
            GLib.source_remove(this._pruneId);
        if (this._tasksId)
            GLib.source_remove(this._tasksId);
        this._reloadId = 0;
        this._pruneId = 0;
        this._tasksId = 0;
        this._sessions = new Map();
        this._onChange = null;
        interruptCache.clear();
    }

    _onMonitorEvent(file, otherFile, type) {
        // the directory itself went away (e.g. cache cleared): watch the new one
        if (type === Gio.FileMonitorEvent.DELETED && file?.equal(this._dir)) {
            this._disarm();
            if (!this._rearmId) {
                this._rearmId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, 500, () => {
                    this._rearmId = 0;
                    this._arm();
                    this._reload(false);
                    return GLib.SOURCE_REMOVE;
                });
            }
            return;
        }
        // Hooks write ".tmp.XXXX" then rename to "<id>.json"; with WATCH_MOVES that
        // arrives as RENAMED(file=.tmp, other=<id>.json). Any event touching a
        // record name triggers one debounced rescan; the directory holds a few
        // tiny files, so a rescan is cheaper than tracking per-event semantics.
        if (!isRecordName(file?.get_basename()) && !isRecordName(otherFile?.get_basename()))
            return;
        if (this._reloadId)
            return;
        this._reloadId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, RELOAD_DEBOUNCE_MS, () => {
            this._reloadId = 0;
            this._reload(false);
            return GLib.SOURCE_REMOVE;
        });
    }

    _reload(initial) {
        const next = new Map();
        let enumerator = null;
        try {
            enumerator = this._dir.enumerate_children('standard::name,standard::type',
                Gio.FileQueryInfoFlags.NONE, null);
            let info;
            while ((info = enumerator.next_file(null))) {
                const name = info.get_name();
                if (!isRecordName(name) || info.get_file_type() !== Gio.FileType.REGULAR)
                    continue;
                const rec = this._readRecord(this._dir.get_child(name));
                // dead process: hidden now, deleted by the next prune
                if (rec && isPidAlive(rec.pid))
                    next.set(rec.session_id, derive(rec));
            }
        } catch (e) {
            if (!e.matches?.(Gio.IOErrorEnum, Gio.IOErrorEnum.NOT_FOUND))
                console.error(`[csm] reading sessions failed: ${e.message}`);
        } finally {
            enumerator?.close(null);
        }
        this._emit(next, initial);
    }

    _readRecord(file) {
        try {
            const [, bytes] = file.load_contents(null);
            return parseRecord(new TextDecoder().decode(bytes));
        } catch {
            return null; // vanished between enumerate and read
        }
    }

    _prune() {
        let en = null;
        try {
            en = this._dir.enumerate_children('standard::name,standard::type,time::modified',
                Gio.FileQueryInfoFlags.NONE, null);
            let info;
            const now = Date.now() / 1000;
            while ((info = en.next_file(null))) {
                const name = info.get_name();
                if (!isRecordName(name) || info.get_file_type() !== Gio.FileType.REGULAR)
                    continue;
                const file = this._dir.get_child(name);
                const rec = this._readRecord(file);
                if (rec ? !isPidAlive(rec.pid)
                    : now - info.get_attribute_uint64('time::modified') > STALE_UNREADABLE_S)
                    this._deleteFile(file); // the monitor then reloads
            }
        } catch (e) {
            if (!e.matches?.(Gio.IOErrorEnum, Gio.IOErrorEnum.NOT_FOUND))
                console.error(`[csm] pruning sessions failed: ${e.message}`);
        } finally {
            en?.close(null);
        }
    }

    _deleteFile(file) {
        try {
            file.delete(null);
        } catch (e) {
            if (!e.matches(Gio.IOErrorEnum, Gio.IOErrorEnum.NOT_FOUND))
                console.warn(`[csm] could not delete ${file.get_path()}: ${e.message}`);
        }
    }

    _emit(next, initial) {
        const prev = this._sessions;
        this._sessions = next;
        this._onChange?.(prev, next, initial);
    }
}
