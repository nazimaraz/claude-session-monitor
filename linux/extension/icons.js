// Claude Session Monitor — panel icon choices (the `panel-icon` setting). No GNOME imports.
// The same choices as the macOS app's menu bar icon (macos/Sources/Preferences.swift,
// `MenuBarIcon`). linux/tools/make-icons.py draws them into icons/, each in two variants: the
// outline while nothing is active, and the "active" one (filled for some, as on macOS) while a
// session works or waits.

export const PANEL_ICONS = [
    ['code', 'Code'],
    ['sparkle', 'Sparkle'],
    ['sparkles', 'Sparkles'],
    ['text-bubble', 'Text bubble'],
    ['bubbles', 'Chat bubbles'],
    ['brain', 'Brain'],
    ['stack', 'Stack'],
    ['wand', 'Magic wand'],
    ['terminal', 'Terminal'],
];

/** Path of a panel icon inside the extension directory. */
export function panelIconPath(extensionPath, name, active = false) {
    const id = PANEL_ICONS.some(([i]) => i === name) ? name : 'code';
    return `${extensionPath}/icons/csm-${id}${active ? '-active' : ''}-symbolic.svg`;
}
