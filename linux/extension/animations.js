// Claude Session Monitor — top bar animations shown while a session works. No GNOME imports:
// each style draws one frame onto a cairo context, so it can be tested with a fake context.
// Ported from the macOS app (macos/Sources/ActivitySprite.swift): same styles, frame counts,
// speeds and drawings. macOS draws with the origin at the bottom left; here y is flipped.

const H = 16; // every style is 16 px tall

export const ANIMATIONS = [
    // id, label, seconds per frame
    ['robot', 'Robot', 0.15],
    ['mascot', 'Claude mascot', 0.16],
    ['dots', 'Bouncing dots', 0.1],
    ['bars', 'Equalizer', 0.1],
    ['spinner', 'Spinner', 0.08],
    ['pulse', 'Pulse', 0.1],
    ['sparkle', 'Sparkle', 0.1],
];

const LINE_CAP_ROUND = 1; // CAIRO_LINE_CAP_ROUND

// --- pixel art ------------------------------------------------------------------------------

const PIXEL = 1.5;

const robotAntennaLeft = ['....#.......', '.....##.....'];
const robotAntennaRight = ['.......#....', '.....##.....'];
const robotEyesOpen = '..#..##..#..';
const robotEyesShut = '..########..';
const robotBody = ['...######...', '..########..', null, '..########..', '.##########.', '#.########.#', '..########..'];
const robotStrideA = ['..##....##..', '..#......#..'];
const robotStrideB = ['...##..##...', '....#..#....'];
// (antenna leans left, eyes open, first stride): one blink every 8 frames
const ROBOT = [
    [true, true, true], [false, true, false], [true, true, true], [false, true, false],
    [true, true, true], [false, false, false], [true, true, true], [false, true, false],
].map(([left, open, a]) => [
    ...(left ? robotAntennaLeft : robotAntennaRight),
    ...robotBody.map(r => r ?? (open ? robotEyesOpen : robotEyesShut)),
    ...(a ? robotStrideA : robotStrideB),
]);

const mascotUp = [
    '...############...',
    '...############...',
    '...##.######.##...',
    '...##.######.##...',
    '.################.',
    '.################.',
    '...############...',
    '...############...',
    '....#.#....#.#....',
    '....#.#....#.#....',
];
const mascotDown = [
    '..................',
    '...############...',
    '...############...',
    '...##.######.##...',
    '...##.######.##...',
    '.################.',
    '...############...',
    '...############...',
    '...############...',
    '.....#.#..#.#.....',
];
const blink = rows => rows.map(r => (r === '...##.######.##...' ? '...############...' : r));
const MASCOT = [mascotUp, mascotDown, mascotUp, mascotDown, blink(mascotUp), mascotDown, mascotUp, mascotDown];

function pixels(cr, rows, ink) {
    const top = (H - rows.length * PIXEL) / 2;
    ink(1);
    rows.forEach((row, y) => {
        [...row].forEach((ch, x) => {
            if (ch === '#')
                cr.rectangle(x * PIXEL, top + y * PIXEL, PIXEL, PIXEL);
        });
    });
    cr.fill();
}

// --- vector styles (t runs 0..<1 over the loop; macOS coordinates, y up) -----------------

const flip = y => H - y;

function dots(cr, t, w, ink) {
    const r = 2.2;
    ink(1);
    for (let j = 0; j < 3; j++) {
        const phase = 2 * Math.PI * t - j * 0.9;
        const hop = Math.max(0, Math.sin(phase)) * 4.5;
        const x = w / 2 + (j - 1) * 6;
        const y = H / 2 - 2 + hop;
        cr.arc(x, flip(y), r, 0, 2 * Math.PI);
        cr.fill();
    }
}

function bars(cr, t, w, ink) {
    const bw = 2.5, gap = 1.5, total = 4 * bw + 3 * gap;
    const speeds = [1, 2, 1, 2], offsets = [0, 1.7, 3.1, 4.4];
    ink(1);
    for (let j = 0; j < 4; j++) {
        const level = 0.5 + 0.5 * Math.sin(2 * Math.PI * t * speeds[j] + offsets[j]);
        const h = 3 + 10 * level;
        const x = (w - total) / 2 + j * (bw + gap);
        const y = (H - 13) / 2;
        roundedRect(cr, x, flip(y + h), bw, h, 1);
        cr.fill();
    }
}

function spinner(cr, t, w, ink) {
    const cx = w / 2, cy = H / 2;
    const head = Math.round(t * 8);
    cr.setLineWidth(1.8);
    cr.setLineCap(LINE_CAP_ROUND);
    for (let k = 0; k < 8; k++) {
        const age = (head - k + 8) % 8;
        ink(1 - age / 8 * 0.85);
        const a = Math.PI / 2 - k * Math.PI / 4;   // clockwise from 12 o'clock
        cr.moveTo(cx + Math.cos(a) * 3.5, flip(cy + Math.sin(a) * 3.5));
        cr.lineTo(cx + Math.cos(a) * 7, flip(cy + Math.sin(a) * 7));
        cr.stroke();
    }
}

function pulse(cr, t, w, ink) {
    const cx = w / 2, cy = H / 2;
    const core = 2.6 + 0.6 * Math.sin(2 * Math.PI * t);
    ink(1);
    cr.arc(cx, flip(cy), core, 0, 2 * Math.PI);
    cr.fill();
    ink(1 - t * 0.9);
    cr.setLineWidth(1.4);
    cr.arc(cx, flip(cy), 3.5 + 4 * t, 0, 2 * Math.PI);
    cr.stroke();
}

function sparkle(cr, t, w, ink) {
    const star = (x, y, radius, angle) => {
        for (let k = 0; k < 8; k++) {
            const a = angle + k * Math.PI / 4;
            const r = k % 2 === 0 ? radius : radius * 0.3;
            const px = x + Math.cos(a) * r, py = flip(y + Math.sin(a) * r);
            if (k === 0)
                cr.moveTo(px, py);
            else
                cr.lineTo(px, py);
        }
        cr.closePath();
        cr.fill();
    };
    const beat = 0.5 + 0.5 * Math.sin(2 * Math.PI * t);
    ink(1);
    star(7, 7, 4.5 + 2 * beat, Math.PI / 2 + t * Math.PI / 2);
    ink(0.35 + 0.65 * (1 - beat));
    star(13.2, 12.8, 1.5 + 1.2 * (1 - beat), Math.PI / 2);
}

function roundedRect(cr, x, y, w, h, r) {
    cr.newSubPath();
    cr.arc(x + w - r, y + r, r, -Math.PI / 2, 0);
    cr.arc(x + w - r, y + h - r, r, 0, Math.PI / 2);
    cr.arc(x + r, y + h - r, r, Math.PI / 2, Math.PI);
    cr.arc(x + r, y + r, r, Math.PI, 1.5 * Math.PI);
    cr.closePath();
}

const VECTOR = {
    dots: {count: 10, width: 18, draw: dots},
    bars: {count: 12, width: 16, draw: bars},
    spinner: {count: 8, width: 16, draw: spinner},
    pulse: {count: 12, width: 16, draw: pulse},
    sparkle: {count: 12, width: 16, draw: sparkle},
};

/** Size in logical pixels, frame count and seconds per frame of a style. */
export function animationInfo(id) {
    const entry = ANIMATIONS.find(([a]) => a === id) ?? ANIMATIONS[0];
    const style = entry[0];
    let width, count;
    if (style === 'robot') {
        width = 12 * PIXEL;
        count = ROBOT.length;
    } else if (style === 'mascot') {
        width = 18 * PIXEL;
        count = MASCOT.length;
    } else {
        ({width, count} = VECTOR[style]);
    }
    return {style, width, height: H, count, interval: entry[2]};
}

/**
 * Draw frame `index` of a style in logical pixels (the caller scales the context).
 * @param {object} cr  a cairo context
 * @param {(alpha: number) => void} ink  sets the source color with this alpha
 */
export function drawFrame(cr, id, index, ink) {
    const {style, width, count} = animationInfo(id);
    const i = ((index % count) + count) % count;
    if (style === 'robot')
        pixels(cr, ROBOT[i], ink);
    else if (style === 'mascot')
        pixels(cr, MASCOT[i], ink);
    else
        VECTOR[style].draw(cr, i / count, width, ink);
}
