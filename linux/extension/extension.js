// Claude Session Monitor — GNOME Shell extension (GNOME 46+).
// Unofficial community tool. Not affiliated with Anthropic.
//
// The Linux counterpart of the macOS menu bar app: the same top bar item, menu, notifications
// and settings (macos/Sources/StatusController.swift, SessionRowView.swift, AppDelegate.swift).

import GLib from 'gi://GLib';
import Gio from 'gi://Gio';
import GObject from 'gi://GObject';
import St from 'gi://St';
import Clutter from 'gi://Clutter';
import Pango from 'gi://Pango';

import {Extension} from 'resource:///org/gnome/shell/extensions/extension.js';
import * as Main from 'resource:///org/gnome/shell/ui/main.js';
import * as PanelMenu from 'resource:///org/gnome/shell/ui/panelMenu.js';
import * as PopupMenu from 'resource:///org/gnome/shell/ui/popupMenu.js';
import * as MessageTray from 'resource:///org/gnome/shell/ui/messageTray.js';

import {SessionStore} from './sessionStore.js';
import {focusSessionWindow, findSessionWindow} from './windowFocus.js';
import {
    activity, stateText, subtitle, sourceTag, readable, truncate, formatDuration, projectName,
    turnStart, sortSessions, taskKind, inBackground, backgroundActivity, backgroundSince,
} from './activity.js';
import {panelIconPath} from './icons.js';
import {colorHex, badgeHex, textOn, WORKING_HEX} from './colors.js';
import {animationInfo, drawFrame} from './animations.js';
import {DesktopSessions} from './desktopSessions.js';
import * as Hooks from './hookInstaller.js';

const nowSec = () => Date.now() / 1000;
const IDLE_GREY = '#9A9996';
const SEEN_CHECK_S = 2;
const MAX_TASK_LINES = 5;

// St.BoxLayout:vertical is deprecated in GNOME 48 in favour of :orientation,
// which does not exist on 46/47.
function vbox(params) {
    const box = new St.BoxLayout(params);
    if ('orientation' in box)
        box.orientation = Clutter.Orientation.VERTICAL;
    else
        box.vertical = true;
    return box;
}

/** Cogl/Clutter color -> [r, g, b] in 0..1 (the field range differs between GNOME versions). */
function colorParts(c) {
    const parts = [c.red, c.green, c.blue];
    const scale = parts.some(v => v > 1) ? 255 : 1;
    return parts.map(v => v / scale);
}

function hexParts(hex) {
    const v = parseInt(hex.slice(1), 16);
    return [((v >> 16) & 255) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255];
}

// One menu row:
//   ● name — title                            6m 12s  [APP]
//     running command · last prompt
//     Agent  Review the parser                2m 05s      (one line per background task)
const SessionRow = GObject.registerClass(
class SessionRow extends PopupMenu.PopupBaseMenuItem {
    _init(session, {name: sessionName, title, tag, finished, look}) {
        super._init({style_class: 'csm-session-item'});
        this.session = session;
        this._taskClocks = [];
        const background = session.background ?? [];
        const stateColor = finished ? look.finished
            : session.state === 'waiting' ? look.waiting
                : session.state === 'working' ? WORKING_HEX : null;
        const stateTextColor = session.state === 'idle' && background.length > 0 ? WORKING_HEX : stateColor;

        const body = vbox({style_class: 'csm-session-box', x_expand: true});
        const header = new St.BoxLayout({style_class: 'csm-session-header', x_expand: true});
        header.add_child(new St.Widget({
            style_class: 'csm-dot',
            style: `background-color: ${stateColor ?? IDLE_GREY};`,
            y_align: Clutter.ActorAlign.CENTER,
        }));
        const names = new St.BoxLayout({x_expand: true, style_class: 'csm-names'});
        const name = new St.Label({text: sessionName, style_class: 'csm-project', y_align: Clutter.ActorAlign.CENTER});
        names.add_child(name);
        if (title) {
            const titleLabel = new St.Label({text: ` — ${title}`, style_class: 'csm-title', x_expand: true, y_align: Clutter.ActorAlign.CENTER});
            titleLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            names.add_child(titleLabel);
        }
        header.add_child(names);
        this._elapsed = new St.Label({style_class: 'csm-elapsed', y_align: Clutter.ActorAlign.CENTER});
        header.add_child(this._elapsed);
        // the tag's slot is kept even without a tag, so every row's time lines up
        const tagSlot = new St.Bin({style_class: 'csm-tag-slot', y_align: Clutter.ActorAlign.CENTER});
        if (tag)
            tagSlot.set_child(new St.Label({text: tag, style_class: 'csm-tag'}));
        header.add_child(tagSlot);
        body.add_child(header);

        const detail = new St.BoxLayout({style_class: 'csm-detail', x_expand: true});
        detail.add_child(new St.Label({
            text: stateText(session, finished),
            style_class: 'csm-state',
            style: stateTextColor ? `color: ${stateTextColor};` : '',
        }));
        const sub = subtitle(session);
        if (sub) {
            const subLabel = new St.Label({text: ` · ${truncate(sub, 70)}`, style_class: 'csm-prompt', x_expand: true});
            subLabel.clutter_text.ellipsize = Pango.EllipsizeMode.END;
            detail.add_child(subLabel);
        }
        body.add_child(detail);

        for (const task of background.slice(0, MAX_TASK_LINES))
            body.add_child(this._taskLine(task));
        if (background.length > MAX_TASK_LINES) {
            const more = new St.BoxLayout({style_class: 'csm-task', x_expand: true});
            more.add_child(new St.Label({
                text: `+${background.length - MAX_TASK_LINES} more in background`, style_class: 'csm-task-label',
            }));
            body.add_child(more);
        }

        this.add_child(body);
        this.label_actor = name;
        this.refresh();
    }

    _taskLine(task) {
        const line = new St.BoxLayout({style_class: 'csm-task', x_expand: true});
        line.add_child(new St.Label({text: taskKind(task), style_class: 'csm-task-kind', y_align: Clutter.ActorAlign.CENTER}));
        const label = new St.Label({
            text: task.label || (task.kind === 'agent' ? 'Subagent' : 'Background command'),
            style_class: 'csm-task-label', x_expand: true, y_align: Clutter.ActorAlign.CENTER,
        });
        label.clutter_text.ellipsize = Pango.EllipsizeMode.END;
        line.add_child(label);
        if (task.started_at !== null) {
            const clock = new St.Label({style_class: 'csm-task-elapsed', y_align: Clutter.ActorAlign.CENTER});
            line.add_child(clock);
            this._taskClocks.push([clock, task.started_at]);
        }
        return line;
    }

    refresh() {
        this._elapsed.text = formatDuration(nowSec() - this.session.state_since);
        for (const [clock, since] of this._taskClocks)
            clock.text = formatDuration(nowSec() - since);
    }
});

// The top bar item. Mirrors StatusController.updateButton / renderActivity on macOS:
//  - while a session works and none waits: the animation, then what the newest turn is doing
//    ("Running command  18m 43s  +2") and the finished count;
//  - otherwise: the icon (its active variant while anything works or waits, tinted in the
//    waiting color while a session waits), the working count and the colored counts.
const Indicator = GObject.registerClass(
class Indicator extends PanelMenu.Button {
    _init(ext) {
        super._init(0.5, 'Claude Session Monitor');
        this._ext = ext;
        this._settings = ext.settings;
        this._sessions = [];
        this._rows = [];
        this._lead = null;
        this._otherActive = 0;
        this._finishedCount = 0;
        this._frame = 0;
        this._animId = 0;
        this._animStyle = null;
        this._tickId = 0;

        const box = new St.BoxLayout({style_class: 'panel-status-menu-box csm-panel-box'});
        this._icon = new St.Icon({style_class: 'system-status-icon csm-icon'});
        this._anim = new St.DrawingArea({style_class: 'csm-anim', y_align: Clutter.ActorAlign.CENTER, visible: false});
        this._anim.connect('repaint', area => this._paintAnimation(area));
        const label = cls => new St.Label({style_class: cls, y_align: Clutter.ActorAlign.CENTER, visible: false});
        this._activity = label('csm-activity');
        this._count = label('csm-count');
        this._waitingPill = label('csm-pill');
        this._finishedPill = label('csm-pill');
        for (const actor of [this._icon, this._anim, this._activity, this._count, this._waitingPill, this._finishedPill])
            box.add_child(actor);
        this.add_child(box);

        this.menu.connect('open-state-changed', (_m, open) => {
            if (open) {
                this._ext.refreshHooks(); // settings.json may have changed behind our back
                this._rebuildMenu();
                this._startTicking();
            } else {
                this._stopTicking();
            }
        });
        this.update([], new Map());
    }

    /** @param {object[]} sessions  @param {Map<string, number>} finished  unseen finished sessions */
    update(sessions, finished) {
        this._sessions = sortSessions(sessions, x => this._ext.sessionName(x));
        this._finished = finished;
        this._updateButton();
        // Always keep the menu built: PopupMenu.open() does nothing while the menu is empty,
        // so building it only when it opens would leave it unopenable.
        this._rebuildMenu();
    }

    /** Settings, colors or the hook status changed. */
    refresh() {
        this.update(this._sessions, this._finished);
    }

    _isFinished(session) {
        return this._settings.get_boolean('show-badges') && this._finished.has(session.session_id);
    }

    _updateButton() {
        const s = this._settings, look = this._ext.look();
        const showBadges = s.get_boolean('show-badges');
        const working = this._sessions.filter(x => x.state === 'working');
        const waiting = this._sessions.filter(x => x.state === 'waiting').length;
        const active = working.length + waiting;
        const finished = showBadges ? this._sessions.filter(x => this._finished.has(x.session_id)).length : 0;
        const background = this._sessions.reduce((n, x) => n + (x.background?.length ?? 0), 0);
        // idle sessions that still run background tasks: shown like working ones, after them
        const busy = this._sessions.filter(inBackground);
        this.accessible_name = this._sessions.length === 0
            ? 'Claude Session Monitor — no sessions'
            : `Claude Session Monitor — ${waiting} waiting, ${working.length} working, ${this._sessions.length - active} idle` +
              (background > 0 ? `, ${background} background task${background === 1 ? '' : 's'}` : '') +
              (finished > 0 ? ` (${finished} finished since you last looked)` : '');

        // A waiting session keeps the tinted icon so it stands out; otherwise show what the most
        // recently started working session is doing.
        if (s.get_boolean('show-activity') && waiting === 0 && working.length + busy.length > 0) {
            this._lead = working.length > 0
                ? working.reduce((a, b) => (turnStart(b) > turnStart(a) ? b : a))
                : busy.reduce((a, b) => (backgroundSince(b) > backgroundSince(a) ? b : a));
            this._otherActive = active + busy.length - 1;
            this._finishedCount = finished;
            this._icon.visible = false;
            this._count.visible = false;
            this._waitingPill.visible = false;
            this._setPill(this._finishedPill, finished, look.finished);
            this._activity.visible = true;
            this.opacity = 255;
            this._startAnimating();
            this._renderActivity();
            return;
        }
        this._lead = null;
        this._stopAnimating();
        this._anim.visible = false;
        this._activity.visible = false;

        this._icon.visible = true;
        this._icon.gicon = Gio.icon_new_for_string(panelIconPath(this._ext.path, s.get_string('panel-icon'), active + busy.length > 0));
        this._icon.style = waiting > 0 ? `color: ${look.waiting};` : '';
        if (showBadges) {
            // plain count of working sessions, then a colored pill each for waiting and finished
            this._count.text = working.length + busy.length > 0 ? String(working.length + busy.length) : '';
            this._count.style = '';
            this._setPill(this._waitingPill, waiting, look.waiting);
            this._setPill(this._finishedPill, finished, look.finished);
        } else {
            this._count.text = active + busy.length > 0 ? String(active + busy.length) : '';
            this._count.style = waiting > 0 ? `color: ${look.waiting};` : '';
            this._waitingPill.visible = false;
            this._finishedPill.visible = false;
        }
        this._count.visible = this._count.text !== '';
        // dimmed when nothing is working, waiting, running in the background or newly finished
        this.opacity = active === 0 && finished === 0 && background === 0 ? 110 : 255;
    }

    _setPill(pill, count, hex) {
        pill.visible = count > 0;
        if (count > 0) {
            pill.text = String(count);
            pill.style = `background-color: ${hex}; color: ${textOn(hex)};`;
        }
    }

    // --- top bar activity -------------------------------------------------------------------

    _startAnimating() {
        const style = this._settings.get_string('activity-animation');
        const still = !St.Settings.get().enable_animations; // reduce motion: one frame, clock only
        const key = `${style}/${still}`;
        if (this._animId && this._animStyle === key)
            return;
        this._stopAnimating();
        const info = animationInfo(style);
        this._animStyle = key;
        this._anim.style = `width: ${info.width}px; height: ${info.height}px;`;
        this._anim.visible = true;
        this._frame = 0;
        this._animId = GLib.timeout_add(GLib.PRIORITY_DEFAULT, still ? 1000 : Math.round(info.interval * 1000), () => {
            if (!still)
                this._frame++;
            this._anim.queue_repaint();
            this._renderActivity();
            return GLib.SOURCE_CONTINUE;
        });
        this._anim.queue_repaint();
    }

    _stopAnimating() {
        if (this._animId)
            GLib.source_remove(this._animId);
        this._animId = 0;
        this._animStyle = null;
    }

    _paintAnimation(area) {
        const cr = area.get_context();
        try {
            const style = this._settings.get_string('activity-animation');
            const info = animationInfo(style);
            const [w] = area.get_surface_size();
            const scale = w / info.width;
            cr.scale(scale, scale);
            const hex = this._ext.look().activity;
            const [r, g, b] = hex ? hexParts(hex) : colorParts(this._activity.get_theme_node().get_foreground_color());
            drawFrame(cr, style, this._frame, alpha => cr.setSourceRGBA(r, g, b, alpha));
        } catch (e) {
            console.error(`[csm] drawing the animation failed: ${e.message}`);
        } finally {
            cr.$dispose();
        }
    }

    /** "Running command  18m 43s  +2", "Background command  1m 21s" */
    _renderActivity() {
        const lead = this._lead;
        if (!lead)
            return;
        const bg = inBackground(lead);
        let text = bg ? backgroundActivity(lead) : activity(lead);
        if (this._settings.get_boolean('show-activity-time'))
            text += `  ${formatDuration(nowSec() - (bg ? backgroundSince(lead) : turnStart(lead)))}`;
        if (this._otherActive > 0)
            text += `  +${this._otherActive}`;
        if (this._activity.text !== text)
            this._activity.text = text;
    }

    // --- menu -------------------------------------------------------------------------------

    _rebuildMenu() {
        this.menu.removeAll();
        this._rows = [];
        const s = this._settings, look = this._ext.look();

        if (this._ext.hookStatus.status !== 'connected') {
            const connect = new PopupMenu.PopupImageMenuItem('Connect to Claude Code…', 'dialog-warning-symbolic');
            connect._icon.style = `color: ${badgeHex('orange', 'waiting')};`;
            connect.connect('activate', () => this._ext.connectFromMenu());
            this.menu.addMenuItem(connect);
            this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        }
        const header = new PopupMenu.PopupMenuItem('Claude Code sessions', {reactive: false});
        header.label.add_style_class_name('csm-header');
        this.menu.addMenuItem(header);

        if (this._sessions.length === 0) {
            const empty = new PopupMenu.PopupMenuItem('No running sessions', {reactive: false});
            empty.label.add_style_class_name('csm-empty');
            this.menu.addMenuItem(empty);
        }
        const shown = s.get_boolean('show-all-sessions')
            ? this._sessions
            : this._sessions.slice(0, Math.max(1, s.get_int('max-sessions')));
        for (const session of shown) {
            const row = new SessionRow(session, {
                name: this._ext.sessionName(session),
                title: this._ext.desktopTitle(session),
                tag: this._ext.surface(session),
                finished: this._isFinished(session),
                look,
            });
            row.connect('activate', () => this._ext.openSession(session));
            this.menu.addMenuItem(row);
            this._rows.push(row);
        }
        if (shown.length < this._sessions.length) {
            const more = new PopupMenu.PopupMenuItem(
                `+${this._sessions.length - shown.length} more (change in Preferences)`, {reactive: false});
            more.label.add_style_class_name('csm-empty');
            this.menu.addMenuItem(more);
        }
        const finishedCount = s.get_boolean('show-badges') ? this._finished.size : 0;
        if (finishedCount > 0) {
            this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
            const clear = new PopupMenu.PopupMenuItem(`Clear finished (${finishedCount})`);
            clear.connect('activate', () => this._ext.clearFinished());
            this.menu.addMenuItem(clear);
        }

        this.menu.addMenuItem(new PopupMenu.PopupSeparatorMenuItem());
        const mute = new PopupMenu.PopupMenuItem('Mute notifications');
        // a check mark while muted; no empty check column otherwise
        mute.setOrnament(s.get_boolean('muted') ? PopupMenu.Ornament.CHECK
            : PopupMenu.Ornament.HIDDEN ?? PopupMenu.Ornament.NONE);
        mute.connect('activate', () => s.set_boolean('muted', !s.get_boolean('muted')));
        this.menu.addMenuItem(mute);
        const prefs = new PopupMenu.PopupMenuItem('Preferences…');
        prefs.connect('activate', () => this._ext.openPreferences());
        this.menu.addMenuItem(prefs);
    }

    _startTicking() {
        this._stopTicking();
        this._tickId = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, 1, () => {
            for (const row of this._rows)
                row.refresh();
            return GLib.SOURCE_CONTINUE;
        });
    }

    _stopTicking() {
        if (this._tickId)
            GLib.source_remove(this._tickId);
        this._tickId = 0;
    }

    destroy() {
        this._stopTicking();
        this._stopAnimating();
        this._rows = [];
        this._ext = null;
        this._settings = null;
        super.destroy();
    }
});

const APPEARANCE_KEYS = new Set([
    'show-all-sessions', 'max-sessions', 'show-activity', 'show-activity-time', 'activity-animation',
    'activity-color', 'activity-custom-color', 'show-badges', 'waiting-badge-color',
    'finished-badge-color', 'panel-icon',
]);

export default class ClaudeSessionMonitorExtension extends Extension {
    enable() {
        this.settings = this.getSettings();
        this._desktop = new DesktopSessions();
        this._source = null;
        this._notifications = new Map(); // session id -> notification (a newer one replaces it)
        // sessions that went working -> idle while not on screen, with when they finished (s)
        this._finished = new Map();
        this._seenId = 0;
        this.hookStatus = Hooks.hookStatus(this.path);

        const iface = Gio.Settings.new('org.gnome.desktop.interface');
        this._iface = iface.settings_schema.has_key('accent-color') ? iface : null;
        this._ifaceId = this._iface?.connect('changed::accent-color', () => this._indicator?.refresh()) ?? 0;

        this._indicator = new Indicator(this);
        Main.panel.addToStatusArea(this.uuid, this._indicator);

        this._settingsId = this.settings.connect('changed', (_s, key) => {
            if (APPEARANCE_KEYS.has(key)) {
                this._indicator?.refresh();
                if (key === 'show-badges')
                    this._updateSeenTimer();
            } else if (key === 'test-notification') {
                this._sendTestNotification();
            }
        });
        this._motionId = St.Settings.get().connect('notify::enable-animations', () => this._indicator?.refresh());
        // switching to a session's terminal, or to the Claude app showing it, counts as seeing it
        this._focusId = global.display.connect('notify::focus-window', () => this._dropSeen());

        this._store = new SessionStore((prev, next, initial) => this._onSessionsChanged(prev, next, initial));
        this._store.start();

        this._startupId = GLib.idle_add(GLib.PRIORITY_LOW, () => {
            this._startupId = 0;
            this._setUpHooksAtStartup();
            return GLib.SOURCE_REMOVE;
        });
    }

    disable() {
        for (const id of [this._startupId, this._seenId]) {
            if (id)
                GLib.source_remove(id);
        }
        this._startupId = this._seenId = 0;
        if (this._focusId)
            global.display.disconnect(this._focusId);
        if (this._motionId)
            St.Settings.get().disconnect(this._motionId);
        if (this._settingsId)
            this.settings.disconnect(this._settingsId);
        if (this._ifaceId)
            this._iface.disconnect(this._ifaceId);
        this._focusId = this._motionId = this._settingsId = this._ifaceId = 0;
        this._iface = null;
        this._store?.stop();
        this._store = null;
        this._indicator?.destroy();
        this._indicator = null;
        this._source?.destroy();
        this._source = null;
        this._notifications = null;
        this._finished = null;
        this._desktop = null;
        this.settings = null;
    }

    // --- look ---------------------------------------------------------------------------------

    /** The chosen colors as "#RRGGBB" (activity: null = the top bar's text color). */
    look() {
        const s = this.settings;
        const ctx = {custom: s.get_string('activity-custom-color'), accent: this._iface?.get_string('accent-color')};
        return {
            activity: colorHex(s.get_string('activity-color'), ctx),
            waiting: badgeHex(s.get_string('waiting-badge-color'), 'waiting', ctx),
            finished: badgeHex(s.get_string('finished-badge-color'), 'finished', ctx),
        };
    }

    // --- desktop app / terminals ------------------------------------------------------------

    /** The environment the desktop app lists the session under, else the project folder's name. */
    sessionName(session) {
        const id = session.session_id;
        return projectName({cwd: this._desktop?.folder(id) ?? session.cwd}, this._desktop?.environmentName(id));
    }

    desktopTitle(session) {
        return this._desktop?.entry(session.session_id)?.title ?? null;
    }

    /** APP / CLI from the hook's entrypoint; for older records, the desktop app's own session
     * files, then the terminal the hook saw. */
    surface(session) {
        const tag = sourceTag(session);
        if (tag)
            return tag;
        if (this._desktop?.entry(session.session_id))
            return 'APP';
        return session.term_program ? 'CLI' : '';
    }

    /** Desktop-app sessions open in Claude at that exact session; anything else (CLI in a
     * terminal) brings its terminal window to the front. Counts as looking at it. */
    openSession(session) {
        if (this._finished?.delete(session.session_id)) {
            this._updateSeenTimer();
            this._indicator?.refresh();
        }
        if (this._desktop?.open(session.session_id))
            return;
        if (!focusSessionWindow(session))
            console.log(`[csm] no window found for ${projectName(session)} (pid ${session.pid})`);
    }

    _windowFocused(session) {
        const focused = global.display.get_focus_window();
        return focused !== null && focused === findSessionWindow(session);
    }

    /** Whether the user is looking at the session now: its terminal window is focused, and for a
     * Claude desktop session, the app shows that session (the one opened most recently there). */
    _isOnScreen(session) {
        if (!this._windowFocused(session))
            return false;
        const entry = this._desktop.entry(session.session_id);
        return !entry || this._desktop.focusedEntry()?.localId === entry.localId;
    }

    // --- finished sessions ------------------------------------------------------------------

    clearFinished() {
        this._finished.clear();
        this._updateSeenTimer();
        this._indicator?.refresh();
    }

    /** Forget finished sessions the user has looked at: on screen now, or (desktop sessions)
     * opened in the Claude app since they finished. */
    _dropSeen() {
        if (!this._finished?.size || !this._store)
            return;
        let changed = false;
        for (const [id, finishedAt] of this._finished) {
            const session = this._store.sessions.get(id);
            if (!session)
                continue;
            const focusedAt = this._desktop.entry(id)?.lastFocused ?? null;
            if ((focusedAt !== null && focusedAt > finishedAt) || this._isOnScreen(session)) {
                this._finished.delete(id);
                changed = true;
            }
        }
        if (changed) {
            this._updateSeenTimer();
            this._indicator?.refresh();
        }
    }

    /** Switching sessions inside the Claude app fires no event, so while some finished session
     * is unseen, check every 2 s. */
    _updateSeenTimer() {
        if (!this._finished?.size) {
            if (this._seenId)
                GLib.source_remove(this._seenId);
            this._seenId = 0;
        } else if (!this._seenId) {
            this._seenId = GLib.timeout_add_seconds(GLib.PRIORITY_DEFAULT, SEEN_CHECK_S, () => {
                this._dropSeen();
                return GLib.SOURCE_CONTINUE;
            });
        }
    }

    _onSessionsChanged(prev, next, initial) {
        if (!initial) {
            const now = nowSec();
            for (const session of next.values()) {
                // the user stopped an interrupted turn themselves: not "finished"
                if (session.state === 'idle' && !session.interrupted &&
                    prev.get(session.session_id)?.state === 'working' && !this._isOnScreen(session))
                    this._finished.set(session.session_id, now);
            }
            this._handleTransitions(prev, next);
        }
        // a finished session stops counting once it starts another turn or ends
        for (const id of [...this._finished.keys()]) {
            if (next.get(id)?.state !== 'idle')
                this._finished.delete(id);
        }
        this._updateSeenTimer();
        this._indicator?.update([...next.values()], this._finished);
    }

    // --- notifications ----------------------------------------------------------------------

    _handleTransitions(prev, next) {
        if (this.settings.get_boolean('muted'))
            return;
        for (const [id, session] of next) {
            const before = prev.get(id);
            if (!before || before.state === session.state)
                continue;
            if (session.state === 'waiting') {
                this._notify(session, `${this.sessionName(session)}: needs your input`,
                    session.message || readable(session.last_prompt));
            } else if (before.state === 'working' && session.state === 'idle' && !session.interrupted) {
                const took = session.state_since - (session.turn_started_at ?? before.state_since);
                if (took < this.settings.get_int('min-notify-duration'))
                    continue;
                this._notify(session, `${this.sessionName(session)}: finished in ${formatDuration(took)}`,
                    readable(session.last_prompt));
            }
        }
    }

    _notify(session, title, body) {
        if (this.settings.get_boolean('notify-only-unfocused') && this._windowFocused(session))
            return;
        this._post(title, body, session);
    }

    _sendTestNotification() {
        this._post('demo-project: finished in 6m 12s', 'This is a test notification from Claude Session Monitor.', null);
    }

    _post(title, body, session) {
        // one notification per session: a newer one replaces the older one. Destroy the old one
        // first: a source destroys itself when its last notification goes, so the new one has
        // to be created on the source that exists after that.
        if (session)
            this._notifications.get(session.session_id)?.destroy(MessageTray.NotificationDestroyedReason.REPLACED);
        const notification = new MessageTray.Notification({source: this._getSource(), title, body: body || ''});
        if (session) {
            const id = session.session_id;
            this._notifications.set(id, notification);
            notification.connect('destroy', () => {
                if (this._notifications?.get(id) === notification)
                    this._notifications.delete(id);
            });
            notification.connect('activated', () => this.openSession(session));
        }
        this._source.addNotification(notification);
        if (this.settings.get_boolean('play-sound'))
            global.display.get_sound_player().play_from_theme('message-new-instant', title, null);
    }

    _getSource() {
        if (!this._source) {
            this._source = new MessageTray.Source({
                title: 'Claude Session Monitor',
                icon: Gio.icon_new_for_string(`${this.path}/icons/csm-symbolic.svg`),
            });
            this._source.connect('destroy', () => {
                this._source = null;
            });
            Main.messageTray.add(this._source);
        }
        return this._source;
    }

    // --- Claude Code hooks ------------------------------------------------------------------

    refreshHooks() {
        const before = this.hookStatus.status;
        this.hookStatus = Hooks.hookStatus(this.path);
        return before !== this.hookStatus.status;
    }

    /** Adds (or repairs) the hooks. Returns false and shows the error on failure. */
    connectHooks() {
        try {
            if (Hooks.connect(this.path))
                console.log(`[csm] hooks installed in ${Hooks.settingsPath()}`);
            this.settings.set_boolean('hooks-declined', false);
            this.refreshHooks();
            this._indicator?.refresh();
            return true;
        } catch (e) {
            console.error(`[csm] hook install failed: ${e.message}`);
            Main.notifyError("Couldn't update Claude Code's settings", e.message);
            this.refreshHooks();
            return false;
        }
    }

    connectFromMenu() {
        if (this.hookStatus.status === 'unreadable')
            this.openPreferences();
        else
            this.connectHooks();
    }

    /** At startup: repair our hooks if they're out of date (they were added before, so that's
     * already agreed to); offer to add them if they're missing and the user hasn't said no. */
    _setUpHooksAtStartup() {
        this.refreshHooks();
        if (this.hookStatus.status === 'outdated')
            this.connectHooks();
        else if (this.hookStatus.status === 'notConnected' && !this.settings.get_boolean('hooks-declined'))
            this._askToConnect();
    }

    /** Explains what connecting does and asks first: it edits the user's Claude settings. */
    _askToConnect() {
        const notification = new MessageTray.Notification({
            source: this._getSource(),
            title: 'Connect to Claude Code?',
            body: `To see your sessions, Claude Session Monitor adds a few hooks to ${Hooks.settingsDisplayPath()}. ` +
                'Your other settings and hooks stay as they are, and a backup is saved next to the file. ' +
                'You can disconnect any time in Preferences.',
            resident: true,
        });
        notification.addAction('Connect', () => this.connectHooks());
        notification.addAction('Not Now', () => this.settings.set_boolean('hooks-declined', true));
        notification.connect('activated', () => this.openPreferences());
        this._source.addNotification(notification);
    }
}
