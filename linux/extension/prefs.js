// Claude Session Monitor — preferences (Adw). Unofficial. Not affiliated with Anthropic.
// The same sections and settings as the macOS app (macos/Sources/Preferences.swift):
// Claude Code (connect / disconnect), Appearance, Notifications and Data.

import Adw from 'gi://Adw';
import Gdk from 'gi://Gdk';
import Gio from 'gi://Gio';
import GLib from 'gi://GLib';
import Gtk from 'gi://Gtk';

import {ExtensionPreferences} from 'resource:///org/gnome/Shell/Extensions/js/extensions/prefs.js';

import {PANEL_ICONS, panelIconPath} from './icons.js';
import {COLORS, BADGE_COLORS, colorHex, isHex} from './colors.js';
import {ANIMATIONS, animationInfo, drawFrame} from './animations.js';
import {formatDuration} from './activity.js';
import {sessionsDir} from './sessionStore.js';
import * as Hooks from './hookInstaller.js';

const tildePath = p => (p.startsWith(`${GLib.get_home_dir()}/`) ? `~${p.slice(GLib.get_home_dir().length)}` : p);

/** Adw.ComboRow bound to a string (enum) setting. */
function comboRow(settings, key, choices, props) {
    const row = new Adw.ComboRow({...props, model: Gtk.StringList.new(choices.map(([, label]) => label))});
    const sync = () => {
        const i = choices.findIndex(([id]) => id === settings.get_string(key));
        if (i >= 0 && row.selected !== i)
            row.selected = i;
    };
    sync();
    row.connect('notify::selected', () => {
        const id = choices[row.selected]?.[0];
        if (id && settings.get_string(key) !== id)
            settings.set_string(key, id);
    });
    const handler = settings.connect(`changed::${key}`, sync);
    row.connect('destroy', () => settings.disconnect(handler));
    return row;
}

function switchRow(settings, key, title, subtitle) {
    const row = new Adw.SwitchRow({title, subtitle: subtitle ?? ''});
    settings.bind(key, row, 'active', Gio.SettingsBindFlags.DEFAULT);
    return row;
}

function sensitiveWhen(settings, key, rows, invert = false) {
    const flags = Gio.SettingsBindFlags.GET | (invert ? Gio.SettingsBindFlags.INVERT_BOOLEAN : 0);
    for (const row of rows)
        settings.bind(key, row, 'sensitive', flags);
}

export default class ClaudeSessionMonitorPrefs extends ExtensionPreferences {
    fillPreferencesWindow(window) {
        const settings = this.getSettings();
        window._csmSettings = settings; // keep alive for the window's lifetime
        window.title = 'Claude Session Monitor Preferences';
        // The page scrolls, so the window need not hold every row: keep it inside the smallest
        // screen (minus room for the top bar and window title) instead of a fixed 820 px.
        window.set_default_size(500, this._defaultHeight());
        const css = new Gtk.CssProvider();
        css.load_from_string(`
            .csm-stepper { border-radius: 6px; background-color: alpha(currentColor, 0.1); }
            .csm-stepper button { min-height: 13px; min-width: 22px; padding: 1px 0; border-radius: 6px; }
            .csm-stepper image { -gtk-icon-size: 12px; }
            .csm-footer { padding: 12px; }
        `);
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

        const page = new Adw.PreferencesPage({title: 'General', icon_name: 'preferences-system-symbolic'});
        page.add(this._claudeCodeGroup(window, settings));
        page.add(this._appearanceGroup(window, settings));
        page.add(this._notificationsGroup(settings));
        page.add(this._dataGroup());
        page.add(this._footerGroup());
        window.add(page);
    }

    /** 640 px, or less when a monitor is too short for it. */
    _defaultHeight() {
        const preferred = 640;
        try {
            const monitors = Gdk.Display.get_default().get_monitors();
            let shortest = Infinity;
            for (let i = 0; i < monitors.get_n_items(); i++)
                shortest = Math.min(shortest, monitors.get_item(i).get_geometry().height);
            if (Number.isFinite(shortest))
                return Math.max(360, Math.min(preferred, shortest - 160));
        } catch (e) {
            console.warn(`[csm] could not read the monitor size: ${e.message}`);
        }
        return preferred;
    }

    // --- Claude Code ------------------------------------------------------------------------

    _claudeCodeGroup(window, settings) {
        const group = new Adw.PreferencesGroup({title: 'Claude Code'});
        const row = new Adw.ActionRow({
            use_markup: true,
            subtitle_lines: 0,
            subtitle: `Hooks in ${Hooks.settingsDisplayPath()} tell the extension what your sessions do. ` +
                'Other settings stay as they are; a backup is saved before each change.',
        });
        const icon = new Gtk.Image({pixel_size: 16, valign: Gtk.Align.CENTER});
        row.add_prefix(icon);
        const button = new Gtk.Button({valign: Gtk.Align.CENTER});
        row.add_suffix(button);
        group.add(row);
        const message = new Adw.ActionRow({visible: false, subtitle_selectable: true});
        message.add_css_class('dim-label');
        group.add(message);
        const error = new Adw.ActionRow({visible: false, subtitle_selectable: true});
        error.add_css_class('error');
        group.add(error);

        let status;
        const refresh = () => {
            status = Hooks.hookStatus(this.path);
            // the same labels, symbols and colors as macOS
            const look = {
                connected: ['Connected', 'connected', 'success', 'Disconnect'],
                notConnected: ['Not connected', 'not-connected', null, 'Connect'],
                outdated: ['Needs updating', 'outdated', 'warning', 'Connect'],
                unreadable: ["Can't read the settings", 'unreadable', 'warning', 'Try Again'],
            }[status.status];
            const color = {success: '#2EC27E', warning: '#E5A50A'}[look[2]];
            row.title = color ? `<span foreground="${color}">${look[0]}</span>` : look[0];
            icon.gicon = Gio.icon_new_for_string(`${this.path}/icons/csm-status-${look[1]}-symbolic.svg`);
            for (const c of ['success', 'warning'])
                icon.remove_css_class(c);
            if (look[2])
                icon.add_css_class(look[2]);
            button.label = look[3];
            message.visible = status.status === 'unreadable';
            message.subtitle = status.message ?? '';
        };
        const showError = e => {
            error.visible = e !== null;
            error.subtitle = e ?? '';
        };
        button.connect('clicked', () => {
            try {
                if (status.status === 'connected') {
                    Hooks.disconnect();
                    // the user chose this: don't offer to connect again at the next startup
                    settings.set_boolean('hooks-declined', true);
                } else if (status.status !== 'unreadable') {
                    Hooks.connect(this.path);
                    settings.set_boolean('hooks-declined', false);
                }
                showError(null);
            } catch (e) {
                showError(e.message);
            }
            refresh();
        });
        refresh();
        // settings.json may change behind our back
        window.connect('notify::is-active', () => {
            if (window.is_active)
                refresh();
        });
        return group;
    }

    // --- Appearance -------------------------------------------------------------------------

    _appearanceGroup(window, settings) {
        const group = new Adw.PreferencesGroup({title: 'Appearance'});

        group.add(switchRow(settings, 'show-all-sessions', 'Show all sessions in the menu'));
        const limit = new Adw.SpinRow({
            title: 'Sessions shown',
            subtitle: 'Waiting and working first, then the most recent idle ones',
            adjustment: new Gtk.Adjustment({lower: 1, upper: 999, step_increment: 1, page_increment: 10}),
        });
        settings.bind('max-sessions', limit, 'value', Gio.SettingsBindFlags.DEFAULT);
        settings.bind('show-all-sessions', limit, 'visible',
            Gio.SettingsBindFlags.GET | Gio.SettingsBindFlags.INVERT_BOOLEAN);
        group.add(limit);

        group.add(switchRow(settings, 'show-activity', 'Show activity in the top bar',
            'While a session works: an animation and what it is doing'));
        const animation = comboRow(settings, 'activity-animation', ANIMATIONS, {title: ''});
        const animationTitle = new Gtk.Box({spacing: 8, valign: Gtk.Align.CENTER});
        animationTitle.append(new Gtk.Label({label: 'Animation'}));
        animationTitle.append(this._animationPreview(window, settings));
        animation.add_prefix(animationTitle);
        group.add(animation);
        const color = comboRow(settings, 'activity-color', COLORS, {title: 'Animation color'});
        group.add(color);
        const custom = this._customColorRow(settings);
        group.add(custom);
        const time = switchRow(settings, 'show-activity-time', 'Show how long the turn has run');
        group.add(time);
        sensitiveWhen(settings, 'show-activity', [animation, color, custom, time]);

        group.add(switchRow(settings, 'show-badges', 'Show counts in the top bar',
            'Sessions waiting for you, and sessions that finished since you last looked'));
        group.add(comboRow(settings, 'waiting-badge-color', BADGE_COLORS, {title: 'Waiting color'}));
        const finished = comboRow(settings, 'finished-badge-color', BADGE_COLORS, {title: 'Finished color'});
        sensitiveWhen(settings, 'show-badges', [finished]);
        group.add(finished);

        group.add(this._iconRow(settings));
        return group;
    }

    /** The chosen animation, playing at its real speed in the chosen color. */
    _animationPreview(window, settings) {
        const area = new Gtk.DrawingArea({content_width: 28, content_height: 18, valign: Gtk.Align.CENTER});
        let frame = 0;
        area.set_draw_func((_a, cr, width, height) => {
            const style = settings.get_string('activity-animation');
            const info = animationInfo(style);
            const hex = colorHex(settings.get_string('activity-color'), {custom: settings.get_string('activity-custom-color')});
            let rgb;
            if (hex) {
                const v = parseInt(hex.slice(1), 16);
                rgb = [((v >> 16) & 255) / 255, ((v >> 8) & 255) / 255, (v & 255) / 255];
            } else {
                const c = area.get_color?.() ?? area.get_style_context().get_color();
                rgb = [c.red, c.green, c.blue];
            }
            const scale = Math.min(width / info.width, height / info.height, 1);
            cr.translate((width - info.width * scale) / 2, (height - info.height * scale) / 2);
            cr.scale(scale, scale);
            drawFrame(cr, style, frame, alpha => cr.setSourceRGBA(rgb[0], rgb[1], rgb[2], alpha));
            cr.$dispose();
        });
        let timer = 0;
        const restart = () => {
            if (timer)
                GLib.source_remove(timer);
            frame = 0;
            timer = GLib.timeout_add(GLib.PRIORITY_DEFAULT,
                Math.round(animationInfo(settings.get_string('activity-animation')).interval * 1000), () => {
                    frame++;
                    area.queue_draw();
                    return GLib.SOURCE_CONTINUE;
                });
            area.queue_draw();
        };
        restart();
        const ids = ['activity-animation', 'activity-color', 'activity-custom-color'].map(k =>
            settings.connect(`changed::${k}`, k === 'activity-animation' ? restart : () => area.queue_draw()));
        window.connect('close-request', () => {
            if (timer)
                GLib.source_remove(timer);
            timer = 0;
            ids.forEach(id => settings.disconnect(id));
            return false;
        });
        return area;
    }

    _customColorRow(settings) {
        const row = new Adw.ActionRow({title: 'Custom color'});
        const button = new Gtk.ColorDialogButton({
            dialog: new Gtk.ColorDialog({with_alpha: false}),
            valign: Gtk.Align.CENTER,
        });
        const toRgba = hex => {
            const c = new Gdk.RGBA();
            c.parse(isHex(hex) ? hex : '#D97757');
            return c;
        };
        button.rgba = toRgba(settings.get_string('activity-custom-color'));
        button.connect('notify::rgba', () => {
            const {red, green, blue} = button.rgba;
            const hex = `#${[red, green, blue].map(v => Math.round(v * 255).toString(16).padStart(2, '0')).join('')}`.toUpperCase();
            if (settings.get_string('activity-custom-color') !== hex)
                settings.set_string('activity-custom-color', hex);
        });
        row.add_suffix(button);
        row.activatable_widget = button;
        const sync = () => {
            row.visible = settings.get_string('activity-color') === 'custom';
        };
        sync();
        settings.connect('changed::activity-color', sync);
        return row;
    }

    /** "Top bar icon": a drop-down of the icons with their names. */
    _iconRow(settings) {
        const row = comboRow(settings, 'panel-icon', PANEL_ICONS, {title: 'Top bar icon'});
        const factory = new Gtk.SignalListItemFactory();
        factory.connect('setup', (_f, item) => {
            const box = new Gtk.Box({spacing: 8});
            box.append(new Gtk.Image({pixel_size: 16}));
            box.append(new Gtk.Label({xalign: 0}));
            item.set_child(box);
        });
        factory.connect('bind', (_f, item) => {
            const [id, label] = PANEL_ICONS[item.get_position()];
            const box = item.get_child();
            box.get_first_child().gicon = Gio.icon_new_for_string(panelIconPath(this.path, id));
            box.get_last_child().label = label;
        });
        row.factory = factory;
        return row;
    }

    // --- Notifications ----------------------------------------------------------------------

    _notificationsGroup(settings) {
        const group = new Adw.PreferencesGroup({title: 'Notifications'});
        group.add(switchRow(settings, 'muted', 'Mute all notifications'));

        // "Notify when finished after at least  10s" with an up/down stepper, as on macOS
        const min = new Adw.ActionRow();
        const stepper = new Gtk.Box({
            orientation: Gtk.Orientation.VERTICAL,
            css_classes: ['csm-stepper'],
            valign: Gtk.Align.CENTER,
        });
        const step = delta => () => {
            const v = Math.min(3600, Math.max(0, settings.get_int('min-notify-duration') + delta));
            settings.set_int('min-notify-duration', v);
        };
        for (const [iconName, delta] of [['pan-up-symbolic', 5], ['pan-down-symbolic', -5]]) {
            const b = new Gtk.Button({icon_name: iconName, css_classes: ['flat']});
            b.connect('clicked', step(delta));
            stepper.append(b);
        }
        const sync = () => {
            min.title = `Notify when finished after at least   ${formatDuration(settings.get_int('min-notify-duration'))}`;
        };
        sync();
        settings.connect('changed::min-notify-duration', sync);
        min.add_suffix(stepper);
        group.add(min);

        const unfocused = switchRow(settings, 'notify-only-unfocused', "Only when the session's terminal is not focused");
        const sound = switchRow(settings, 'play-sound', 'Play sound');
        group.add(unfocused);
        group.add(sound);
        sensitiveWhen(settings, 'muted', [min, unfocused, sound], true);

        const buttons = new Adw.ActionRow();
        const test = new Gtk.Button({label: 'Send test notification', valign: Gtk.Align.CENTER});
        test.connect('clicked', () => settings.set_int('test-notification', settings.get_int('test-notification') + 1));
        const system = new Gtk.Button({label: 'Notification settings…', valign: Gtk.Align.CENTER});
        system.connect('clicked', () => {
            try {
                GLib.spawn_command_line_async('gnome-control-center notifications');
            } catch (e) {
                console.warn(`[csm] could not open notification settings: ${e.message}`);
            }
        });
        buttons.add_prefix(test);
        buttons.add_suffix(system);
        group.add(buttons);
        return group;
    }

    _footerGroup() {
        const group = new Adw.PreferencesGroup();
        const label = new Gtk.Label({
            label: 'Unofficial. Not affiliated with Anthropic.',
            xalign: 0,
            css_classes: ['dim-label', 'caption', 'csm-footer'],
        });
        group.add(new Adw.PreferencesRow({child: label, activatable: false}));
        return group;
    }

    // --- Data -------------------------------------------------------------------------------

    _dataGroup() {
        const group = new Adw.PreferencesGroup({title: 'Data'});
        const dir = sessionsDir();
        const row = new Adw.ActionRow({title: 'Sessions folder'});
        const link = new Gtk.LinkButton({label: tildePath(dir), uri: GLib.filename_to_uri(dir, null), valign: Gtk.Align.CENTER});
        row.add_suffix(link);
        group.add(row);
        return group;
    }
}
