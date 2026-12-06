#!/usr/bin/env python3
"""Generate the panel icon choices in linux/extension/icons/ (16x16 symbolic SVGs).

Unofficial. Not affiliated with Anthropic.

The choices match the macOS app's menu bar icons (macos/Sources/Preferences.swift,
`MenuBarIcon`), including its two variants: `csm-<name>-symbolic.svg` while nothing is
active and `csm-<name>-active-symbolic.svg` while a session works or waits. As on macOS
(SF Symbols `.fill`), the active variant is filled for text-bubble, bubbles, brain, stack and
terminal, and the same drawing for the others.

GNOME Shell recolors symbolic icons by overriding `fill` only, so every line is turned into
a filled outline here instead of using `stroke`. Shapes are combined with the nonzero rule:
filled shapes go one way round, holes the other.

    python3 linux/tools/make-icons.py                      # rewrite the icons
    python3 linux/tools/make-icons.py --preview out.png    # also render a preview sheet
"""
import math
import os
import sys

W = 1.5  # line width
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'extension', 'icons')


# --- geometry -------------------------------------------------------------------------------

def area(poly):
    return sum(x1 * y2 - x2 * y1 for (x1, y1), (x2, y2) in zip(poly, poly[1:] + poly[:1])) / 2


def oriented(poly, positive=True):
    return poly if (area(poly) > 0) == positive else poly[::-1]


def hole(polys):
    """Turn filled shapes into holes (reverse every polygon)."""
    return [p[::-1] for p in polys]


def arc(cx, cy, r, a0, a1, n=None):
    n = n or max(4, int(abs(a1 - a0) * r * 4))
    return [(cx + r * math.cos(a0 + (a1 - a0) * i / n), cy + r * math.sin(a0 + (a1 - a0) * i / n))
            for i in range(n + 1)]


def bezier(p0, p1, p2, p3, n=16):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        pts.append(tuple(u ** 3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t ** 3 * d
                         for a, b, c, d in zip(p0, p1, p2, p3)))
    return pts


def dedupe(pts, closed=False):
    out = [pts[0]]
    for p in pts[1:]:
        if math.dist(p, out[-1]) > 1e-3:
            out.append(p)
    if closed and math.dist(out[0], out[-1]) <= 1e-3:
        out.pop()
    return out


def seg_normal(a, b):
    dx, dy = b[0] - a[0], b[1] - a[1]
    length = math.hypot(dx, dy) or 1
    return (-dy / length, dx / length)


def offsets(pts, closed):
    """Per-vertex offset vectors of length ~1 along the normal, with miter joins at corners."""
    n = len(pts)
    out = []
    for i in range(n):
        prev_n = seg_normal(pts[i - 1], pts[i]) if (closed or i > 0) else None
        next_n = seg_normal(pts[i], pts[(i + 1) % n]) if (closed or i < n - 1) else None
        n1, n2 = prev_n or next_n, next_n or prev_n
        mx, my = n1[0] + n2[0], n1[1] + n2[1]
        length = math.hypot(mx, my) or 1
        mx, my = mx / length, my / length
        scale = 1 / max(0.3, mx * n2[0] + my * n2[1])   # miter length, capped for very sharp turns
        out.append((mx * scale, my * scale))
    return out


def stroke(pts, w=W, closed=False):
    """Outline of a line through pts: one polygon (open, round caps) or two (closed: a ring)."""
    pts = dedupe(pts, closed)
    h = w / 2
    ns = offsets(pts, closed)
    left = [(x + nx * h, y + ny * h) for (x, y), (nx, ny) in zip(pts, ns)]
    right = [(x - nx * h, y - ny * h) for (x, y), (nx, ny) in zip(pts, ns)]
    if closed:
        outer, inner = (left, right) if abs(area(left)) > abs(area(right)) else (right, left)
        return [oriented(outer), oriented(inner, False)]
    (x1, y1), (x0, y0) = pts[-1], pts[-2]
    a_end = math.atan2(y1 - y0, x1 - x0)
    (xa, ya), (xb, yb) = pts[0], pts[1]
    a_start = math.atan2(ya - yb, xa - xb)
    cap_end = arc(x1, y1, h, a_end + math.pi / 2, a_end - math.pi / 2, 8)
    cap_start = arc(xa, ya, h, a_start + math.pi / 2, a_start - math.pi / 2, 8)
    return [oriented(left + cap_end + right[::-1] + cap_start)]


def fill(pts):
    return [oriented(dedupe(pts, True))]


def star4(cx, cy, r, pinch=0.12):
    """Four-pointed sparkle with curved sides."""
    pts = []
    tips = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
    for i in range(4):
        a, b = tips[i], tips[(i + 1) % 4]
        ctrl = (cx + (a[0] + b[0] - 2 * cx) * pinch, cy + (a[1] + b[1] - 2 * cy) * pinch)
        pts += bezier(a, ctrl, ctrl, b, 12)[:-1]
    return fill(pts)


def rounded_rect(x0, y0, x1, y1, r):
    return (arc(x1 - r, y0 + r, r, -math.pi / 2, 0) + arc(x1 - r, y1 - r, r, 0, math.pi / 2) +
            arc(x0 + r, y1 - r, r, math.pi / 2, math.pi) + arc(x0 + r, y0 + r, r, math.pi, 1.5 * math.pi))


def bubble(x0, y0, x1, y1, r, tail):
    """Rounded rect perimeter with a tail dipping below the bottom edge at tail=(xa, xb, tip)."""
    xa, xb, tip = tail
    return (arc(x1 - r, y0 + r, r, -math.pi / 2, 0) + arc(x1 - r, y1 - r, r, 0, math.pi / 2) +
            [(xb, y1), tip, (xa, y1)] +
            arc(x0 + r, y1 - r, r, math.pi / 2, math.pi) + arc(x0 + r, y0 + r, r, math.pi, 1.5 * math.pi))


# --- icons: (outline, active) ---------------------------------------------------------------

def icon_code():
    shapes = (stroke([(5, 4), (1.8, 8), (5, 12)]) + stroke([(11, 4), (14.2, 8), (11, 12)]) +
              stroke([(9.3, 2.8), (6.7, 13.2)]))
    return shapes, shapes


def icon_sparkle():
    shapes = star4(8, 8, 7)
    return shapes, shapes


def icon_sparkles():
    shapes = star4(6.2, 9.3, 5.8) + star4(12.6, 3.4, 2.9) + star4(13.2, 12.6, 1.8)
    return shapes, shapes


def icon_terminal():
    frame = (1.25, 2, 14.75, 14)
    prompt = stroke([(4.3, 5.6), (6.8, 8), (4.3, 10.4)], w=1.4) + stroke([(8.2, 10.6), (11.6, 10.6)], w=1.4)
    outline = stroke(rounded_rect(*frame, 2.2), closed=True) + prompt
    active = fill(rounded_rect(*frame, 2.2)) + hole(prompt)
    return outline, active


TEXT_BUBBLE = bubble(1.5, 1.75, 14.5, 11, 2.5, (4.2, 7.2, (4.2, 14.3)))
TEXT_LINES = [[(4.6, 5.1), (11.4, 5.1)], [(4.6, 7.8), (9, 7.8)]]


def icon_text_bubble():
    lines = [p for line in TEXT_LINES for p in stroke(line)]
    outline = stroke(TEXT_BUBBLE, closed=True) + lines
    active = fill(TEXT_BUBBLE) + hole(lines)
    return outline, active


def icon_bubbles():
    front = fill(bubble(5.8, 6, 15, 12.6, 2.2, (11, 13.6, (13.6, 15.2))))
    # back bubble, top left, minus the area behind the front bubble and a gap around it
    gx, gy = 4.4, 4.6
    back_box = (1, 1, 10.5, 8.6)
    back = rounded_rect(*back_box, 2.2)
    back += back[:1]
    runs, cur = [], []
    for p in back:
        if p[0] > gx and p[1] > gy:
            if len(cur) > 1:
                runs.append(cur)
            cur = []
        else:
            cur.append(p)
    if len(cur) > 1:
        runs.append(cur)
    if len(runs) > 1 and runs[0][0] == back[0] and runs[-1][-1] == back[-1]:
        runs[0] = runs.pop() + runs[0][1:]
    outline = front + [p for r in runs for p in stroke(r)]
    # active: the back bubble filled as an L shape (rounded outer corners)
    x0, y0, x1, y1 = back_box
    r = 2.2
    l_shape = (arc(x1 - r, y0 + r, r, -math.pi / 2, 0) + [(x1, gy - 0.75), (gx - 0.75, gy - 0.75), (gx - 0.75, y1)] +
               arc(x0 + r, y1 - r, r, math.pi / 2, math.pi) + arc(x0 + r, y0 + r, r, math.pi, 1.5 * math.pi))
    active = front + fill(l_shape)
    return outline, active


def brain_half(right):
    d = math.radians
    pts = ([(8, 2.3)] + arc(5.7, 4.4, 2.4, d(-60), d(-200)) + arc(3.9, 8.0, 2.3, d(-125), d(-235)) +
           arc(5.6, 11.4, 2.4, d(150), d(55)) + [(8, 13.7)])
    return [(16 - x, y) for x, y in pts] if right else pts


def mirror(pts, right):
    return [(16 - x, y) for x, y in pts] if right else pts


def icon_brain():
    fold = bezier((8, 7.2), (6.9, 7.1), (6.0, 7.6), (5.6, 8.6), 10)
    outline = []
    for right in (False, True):
        outline += stroke(brain_half(right), w=1.4) + stroke(mirror(fold, right), w=1.3)
    outline += stroke([(8, 2.3), (8, 13.7)], w=1.4)
    # active: both halves filled up to the outline's outer edge, with the middle line and a
    # fold per side left open
    active = []
    inner_fold = bezier((6.9, 6.9), (6.3, 7.0), (5.6, 7.5), (5.0, 8.6), 10)
    for right in (False, True):
        edge = outward(brain_half(right), 0.7)
        cut = 8.65 if right else 7.35   # half of the middle line's width
        active += fill([(cut, edge[0][1])] + edge[1:-1] + [(cut, edge[-1][1])])
        active += hole(stroke(mirror(inner_fold, right), w=1.2))
    return outline, active


def outward(pts, h, center=(8, 8)):
    """The side of a line's outline that faces away from `center`."""
    pts = dedupe(pts)
    ns = offsets(pts, False)
    a = [(x + nx * h, y + ny * h) for (x, y), (nx, ny) in zip(pts, ns)]
    b = [(x - nx * h, y - ny * h) for (x, y), (nx, ny) in zip(pts, ns)]
    spread = lambda side: sum(math.dist(p, center) for p in side)
    return a if spread(a) > spread(b) else b


def icon_stack():
    top = [(8, 1.6), (14.4, 5), (8, 8.4), (1.6, 5)]
    layers = stroke([(1.8, 8), (8, 11.3), (14.2, 8)]) + stroke([(1.8, 11), (8, 14.3), (14.2, 11)])
    outline = stroke(top, closed=True) + layers
    active = [stroke(top, closed=True)[0]] + layers   # the top layer's outer edge, filled
    return outline, active


def icon_wand():
    shapes = (stroke([(2.2, 13.8), (9.6, 6.4)], w=1.9) +
              star4(12.2, 3.8, 3.2, 0.14) + star4(4.6, 3.6, 1.7, 0.14) + star4(13.4, 10.6, 1.5, 0.14))
    return shapes, shapes


ICONS = {
    'code': icon_code,
    'sparkle': icon_sparkle,
    'sparkles': icon_sparkles,
    'text-bubble': icon_text_bubble,
    'bubbles': icon_bubbles,
    'brain': icon_brain,
    'stack': icon_stack,
    'wand': icon_wand,
    'terminal': icon_terminal,
}


# --- status icons for Preferences › Claude Code (SF Symbols on macOS) ----------------------

def circle(cx, cy, r):
    return arc(cx, cy, r, 0, 2 * math.pi, 48)[:-1]


def status_connected():          # checkmark.circle.fill
    return fill(circle(8, 8, 7)) + hole(stroke([(4.8, 8.2), (7, 10.4), (11.2, 5.9)], w=1.6))


def status_not_connected():      # circle.dashed
    shapes = []
    for k in range(10):
        a0 = 2 * math.pi * k / 10 + 0.12
        shapes += stroke(arc(8, 8, 6.3, a0, a0 + 2 * math.pi / 10 * 0.55, 6), w=1.4)
    return shapes


def status_outdated():           # arrow.triangle.2.circlepath
    shapes = []
    for a0 in (math.radians(200), math.radians(20)):
        pts = arc(8, 8, 5.6, a0, a0 + math.radians(130), 20)
        shapes += stroke(pts, w=1.5)
        (x, y), (px, py) = pts[-1], pts[-2]
        d = math.atan2(y - py, x - px)
        tip = (x + 2.2 * math.cos(d), y + 2.2 * math.sin(d))
        side = lambda s: (x + 2.0 * math.cos(d + s * math.pi / 2), y + 2.0 * math.sin(d + s * math.pi / 2))
        shapes += fill([tip, side(1), side(-1)])
    return shapes


def status_unreadable():         # exclamationmark.triangle.fill
    tri = fill([(8, 1.3), (15.2, 14.2), (0.8, 14.2)])
    return tri + hole(stroke([(8, 5.6), (8, 9.4)], w=1.6)) + hole(fill(circle(8, 11.8, 0.95)))


STATUS = {
    'connected': status_connected,
    'not-connected': status_not_connected,
    'outdated': status_outdated,
    'unreadable': status_unreadable,
}


def to_svg(shapes):
    d = ' '.join('M' + ' L'.join(f'{x:.2f} {y:.2f}' for x, y in poly) + ' Z' for poly in shapes)
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">\n'
            f'  <path fill="#2e3436" fill-rule="nonzero" d="{d}"/>\n</svg>\n')


def path_of(name, active):
    return os.path.join(OUT, f'csm-{name}{"-active" if active else ""}-symbolic.svg')


def preview(out):
    import gi
    gi.require_version('Rsvg', '2.0')
    from gi.repository import Rsvg
    import cairo
    size, pad = 48, 12
    rows = [(False, (0.12, 0.12, 0.12), '#ffffff'), (True, (0.12, 0.12, 0.12), '#ffffff'),
            (False, (0.96, 0.96, 0.96), '#2e3436'), (True, (0.96, 0.96, 0.96), '#2e3436')]
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, (size + pad) * len(ICONS) + pad, (size + pad) * (len(rows) + 1) + pad)
    cr = cairo.Context(surf)
    for r, (active, bg, fg) in enumerate(rows):
        cr.set_source_rgb(*bg)
        cr.rectangle(0, r * (size + pad), surf.get_width(), size + 2 * pad)
        cr.fill()
        for i, name in enumerate(ICONS):
            svg = open(path_of(name, active)).read().replace('#2e3436', fg)
            h = Rsvg.Handle.new_from_data(svg.encode())
            vp = Rsvg.Rectangle()
            vp.x, vp.y, vp.width, vp.height = pad + i * (size + pad), pad + r * (size + pad), size, size
            h.render_document(cr, vp)
    for i, name in enumerate(STATUS):   # status icons along the bottom, on dark
        cr.set_source_rgb(0.12, 0.12, 0.12)
        cr.rectangle(pad + i * (size + pad) - pad, len(rows) * (size + pad), size + 2 * pad, size + 2 * pad)
        cr.fill()
        svg = open(os.path.join(OUT, f'csm-status-{name}-symbolic.svg')).read().replace('#2e3436', '#ffffff')
        h = Rsvg.Handle.new_from_data(svg.encode())
        vp = Rsvg.Rectangle()
        vp.x, vp.y, vp.width, vp.height = pad + i * (size + pad), pad + len(rows) * (size + pad), size, size
        h.render_document(cr, vp)
    surf.write_to_png(out)


def main():
    for name, make in ICONS.items():
        outline, active = make()
        for is_active, shapes in ((False, outline), (True, active)):
            with open(path_of(name, is_active), 'w') as f:
                f.write(to_svg(shapes))
    for name, make in STATUS.items():
        with open(os.path.join(OUT, f'csm-status-{name}-symbolic.svg'), 'w') as f:
            f.write(to_svg(make()))
    print(f'wrote {2 * len(ICONS) + len(STATUS)} icons to {os.path.normpath(OUT)}')
    if len(sys.argv) == 3 and sys.argv[1] == '--preview':
        preview(sys.argv[2])
        print(f'preview: {sys.argv[2]}')


if __name__ == '__main__':
    main()
