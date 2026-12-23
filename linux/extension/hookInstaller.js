// Claude Session Monitor — adds and removes our hook entries in Claude Code's settings.json,
// for the extension (repair at startup, "Connect to Claude Code…" in the menu) and for
// Preferences (Connect / Disconnect). Ported from the macOS app (macos/Sources/HookInstaller.swift)
// and doing what linux/install.sh does for the hooks.
//
// - Only our handlers are touched; other settings and hooks stay as they are.
// - The file is backed up (settings.json.csm-backup-<timestamp>) before every change.
// - A symlinked settings.json is written through to its target, keeping its permissions.
// - The hook command is the bash script csm-hook.sh, copied from the extension directory to
//   ~/.local/share/claude-session-monitor/ (where linux/install.sh puts it too).

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';

export const EVENTS = ['SessionStart', 'UserPromptSubmit', 'Stop', 'StopFailure', 'Notification',
    'PreToolUse', 'PostToolUse', 'SubagentStart', 'SubagentStop', 'SessionEnd'];

const MARKER = 'claude-session-monitor/csm-hook.sh';

export function settingsPath() {
    const custom = GLib.getenv('CLAUDE_CONFIG_DIR');
    const dir = custom ? custom.replace(/^~(?=\/|$)/, GLib.get_home_dir()) : GLib.build_filenamev([GLib.get_home_dir(), '.claude']);
    return GLib.build_filenamev([dir, 'settings.json']);
}

/** "~/.claude/settings.json" for display. */
export function settingsDisplayPath() {
    const p = settingsPath(), home = GLib.get_home_dir();
    return p.startsWith(`${home}/`) ? `~${p.slice(home.length)}` : p;
}

export function hookPath() {
    return GLib.build_filenamev([GLib.get_home_dir(), '.local', 'share', 'claude-session-monitor', 'csm-hook.sh']);
}

/** The command written into settings.json: the quoted script path. */
export function hookCommand() {
    return `"${hookPath()}"`;
}

const isOurs = command => typeof command === 'string' && command.includes(MARKER);

/**
 * @param {string} extensionPath  where the bundled csm-hook.sh lives
 * @returns {{status: 'connected'|'outdated'|'notConnected'|'unreadable', message?: string}}
 */
export function hookStatus(extensionPath) {
    let settings;
    try {
        settings = load();
    } catch (e) {
        return {status: 'unreadable', message: e.message};
    }
    if (!settings)
        return {status: 'notConnected'};
    const hooks = isObject(settings.hooks) ? settings.hooks : {};
    const command = hookCommand();
    let anyOurs = false, allCurrent = true;
    for (const event of EVENTS) {
        const commands = ourCommands(hooks[event]);
        anyOurs ||= commands.length > 0;
        if (commands.length !== 1 || commands[0] !== command)
            allCurrent = false;
    }
    // a stray handler of ours under an event we no longer use
    for (const [event, value] of Object.entries(hooks)) {
        if (!EVENTS.includes(event) && ourCommands(value).length > 0) {
            anyOurs = true;
            allCurrent = false;
        }
    }
    // the installed script is missing or older than the one shipped with the extension
    if (allCurrent && !scriptIsCurrent(extensionPath))
        allCurrent = false;
    if (allCurrent)
        return {status: 'connected'};
    return {status: anyOurs ? 'outdated' : 'notConnected'};
}

/** Installs the hook script and makes every event run exactly one handler of ours. */
export function connect(extensionPath) {
    installScript(extensionPath);
    return modify(hooks => {
        removeOurs(hooks);
        for (const event of EVENTS) {
            const groups = Array.isArray(hooks[event]) ? hooks[event] : [];
            groups.push({matcher: '', hooks: [{type: 'command', command: hookCommand(), timeout: 5}]});
            hooks[event] = groups;
        }
    });
}

/** Removes every handler of ours (the script stays, as with the macOS app). */
export function disconnect() {
    return modify(hooks => removeOurs(hooks));
}

// --- internals ------------------------------------------------------------------------------

const isObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);

function ourCommands(value) {
    if (!Array.isArray(value))
        return [];
    return value.flatMap(group => (Array.isArray(group?.hooks) ? group.hooks : [])
        .map(h => h?.command).filter(isOurs));
}

/** Drops our handlers, then any group or event they leave empty. */
function removeOurs(hooks) {
    for (const [event, groups] of Object.entries(hooks)) {
        if (!Array.isArray(groups))
            continue;
        const kept = [];
        for (const group of groups) {
            if (!isObject(group) || !Array.isArray(group.hooks)) {
                kept.push(group);
                continue;
            }
            const others = group.hooks.filter(h => !isOurs(h?.command));
            if (others.length === group.hooks.length)
                kept.push(group);
            else if (others.length > 0)
                kept.push({...group, hooks: others});
        }
        if (kept.length === 0)
            delete hooks[event];
        else
            hooks[event] = kept;
    }
}

function readText(path) {
    const [, bytes] = GLib.file_get_contents(path);
    return new TextDecoder().decode(bytes);
}

/** null when the file doesn't exist. */
function load() {
    const path = settingsPath();
    if (!GLib.file_test(path, GLib.FileTest.EXISTS))
        return null;
    const text = readText(path);
    if (text.trim() === '')
        return {};
    let obj;
    try {
        obj = JSON.parse(text);
    } catch (e) {
        throw new Error(`${settingsDisplayPath()} is not valid JSON (${e.message}); it was left unchanged.`);
    }
    if (!isObject(obj))
        throw new Error(`${settingsDisplayPath()} is not a JSON object; it was left unchanged.`);
    return obj;
}

/** Returns false if nothing changed. Throws on errors. */
function modify(change) {
    const settings = load() ?? {};
    const before = JSON.stringify(settings.hooks ?? {});
    const hooks = JSON.parse(before);
    change(hooks);
    if (JSON.stringify(hooks) === before)
        return false;
    if (Object.keys(hooks).length === 0)
        delete settings.hooks;
    else
        settings.hooks = hooks;
    save(settings);
    return true;
}

function resolveSymlink(path) {
    const file = Gio.File.new_for_path(path);
    try {
        const info = file.query_info('standard::is-symlink,standard::symlink-target',
            Gio.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        if (info.get_is_symlink()) {
            const target = info.get_symlink_target();
            return GLib.path_is_absolute(target) ? target
                : GLib.build_filenamev([GLib.path_get_dirname(path), target]);
        }
    } catch {
        // missing file: write it where it is expected
    }
    return path;
}

function save(settings) {
    const path = settingsPath();
    const target = resolveSymlink(path);
    const dir = GLib.path_get_dirname(target);
    GLib.mkdir_with_parents(dir, 0o700);
    let mode = 0o600;
    if (GLib.file_test(target, GLib.FileTest.EXISTS)) {
        const stamp = GLib.DateTime.new_now_local().format('%Y%m%d-%H%M%S');
        const backup = Gio.File.new_for_path(
            GLib.build_filenamev([GLib.path_get_dirname(path), `settings.json.csm-backup-${stamp}`]));
        if (!backup.query_exists(null))
            Gio.File.new_for_path(target).copy(backup, Gio.FileCopyFlags.ALL_METADATA, null, null);
        mode = Gio.File.new_for_path(target).query_info('unix::mode', Gio.FileQueryInfoFlags.NONE, null)
            .get_attribute_uint32('unix::mode') & 0o7777;
    }
    writeAtomic(target, `${JSON.stringify(settings, null, 2)}\n`, mode);
}

function writeAtomic(path, text, mode) {
    const tmp = Gio.File.new_for_path(`${GLib.path_get_dirname(path)}/.${GLib.path_get_basename(path)}.csm-${GLib.random_int()}`);
    try {
        tmp.replace_contents(new TextEncoder().encode(text), null, false, Gio.FileCreateFlags.PRIVATE, null);
        tmp.set_attribute_uint32('unix::mode', mode, Gio.FileQueryInfoFlags.NONE, null);
        tmp.move(Gio.File.new_for_path(path), Gio.FileCopyFlags.OVERWRITE, null, null);
    } catch (e) {
        try {
            tmp.delete(null);
        } catch {}
        throw e;
    }
}

function bundledScript(extensionPath) {
    return GLib.build_filenamev([extensionPath, 'csm-hook.sh']);
}

function scriptIsCurrent(extensionPath) {
    const installed = hookPath(), bundled = bundledScript(extensionPath);
    if (!GLib.file_test(installed, GLib.FileTest.IS_EXECUTABLE))
        return false;
    if (!GLib.file_test(bundled, GLib.FileTest.EXISTS))
        return true; // nothing to compare with (development copy without the script)
    try {
        return readText(installed) === readText(bundled);
    } catch {
        return false;
    }
}

function installScript(extensionPath) {
    const bundled = bundledScript(extensionPath);
    if (!GLib.file_test(bundled, GLib.FileTest.EXISTS)) {
        if (GLib.file_test(hookPath(), GLib.FileTest.IS_EXECUTABLE))
            return; // keep the one install.sh put there
        throw new Error('The hook script is missing from the extension; run install.sh again.');
    }
    GLib.mkdir_with_parents(GLib.path_get_dirname(hookPath()), 0o755);
    writeAtomic(hookPath(), readText(bundled), 0o755);
}
