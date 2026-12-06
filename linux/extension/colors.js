// Claude Session Monitor — color choices. No GNOME imports (testable with node).
// The same choices as the macOS app (macos/Sources/ActivitySprite.swift, `ActivityColor`).
// Named colors use the values macOS shows on a dark menu bar, since the GNOME top bar is dark.

export const COLORS = [
    ['system', 'Top bar (black/white)'],
    ['accent', 'Accent color'],
    ['claude', 'Claude orange'],
    ['orange', 'Orange'],
    ['red', 'Red'],
    ['pink', 'Pink'],
    ['purple', 'Purple'],
    ['blue', 'Blue'],
    ['teal', 'Teal'],
    ['green', 'Green'],
    ['yellow', 'Yellow'],
    ['custom', 'Custom'],
];

/** Colors for the waiting / finished counts: fixed colors only, since a pill needs a fill. */
export const BADGE_COLORS = COLORS.filter(([id]) => id !== 'system' && id !== 'custom');

export const HEX = {
    claude: '#D97757',
    orange: '#FF9F0A',
    red: '#FF453A',
    pink: '#FF375F',
    purple: '#BF5AF2',
    blue: '#0A84FF',
    teal: '#40C8E0',
    green: '#30D158',
    yellow: '#FFD60A',
};

/** GNOME's accent colors (org.gnome.desktop.interface accent-color, GNOME 47+). */
const ACCENT_HEX = {
    blue: '#3584E4',
    teal: '#2190A4',
    green: '#3A944A',
    yellow: '#C88800',
    orange: '#ED5B00',
    red: '#E62D42',
    pink: '#D56199',
    purple: '#9141AC',
    slate: '#6F8396',
};

/** Color of a working session's dot and state text (systemGreen on macOS). */
export const WORKING_HEX = HEX.green;

export function isHex(text) {
    return /^#[0-9A-Fa-f]{6}$/.test(text ?? '');
}

/**
 * "#RRGGBB" for a choice, or null for `system` (follow the top bar's text color).
 * @param {string} id  one of COLORS
 * @param {{custom?: string, accent?: string}} ctx  the custom color and GNOME's accent name
 */
export function colorHex(id, ctx = {}) {
    if (id === 'system')
        return null;
    if (id === 'accent')
        return ACCENT_HEX[ctx.accent] ?? ACCENT_HEX.blue;
    if (id === 'custom')
        return isHex(ctx.custom) ? ctx.custom.toUpperCase() : HEX.orange;
    return HEX[id] ?? HEX.orange;
}

/** The badge color for waiting / finished, falling back like macOS when the choice is not a badge color. */
export function badgeHex(id, kind, ctx = {}) {
    const ok = BADGE_COLORS.some(([c]) => c === id);
    return colorHex(ok ? id : kind === 'waiting' ? 'orange' : 'blue', ctx);
}

export function rgb(hex) {
    const v = parseInt(hex.slice(1), 16);
    return [(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

/** White digits, or black on light fills such as yellow (same rule as macOS). */
export function textOn(hex) {
    const [r, g, b] = rgb(hex).map(c => c / 255);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.65 ? '#000000' : '#FFFFFF';
}
