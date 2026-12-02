// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// Menu bar animations shown while a session works. All are drawn in code as template
/// images, so macOS paints them black or white to match the menu bar (alpha carries
/// shading). Frames are built once per style and cached.
enum ActivityAnimation: String, CaseIterable, Identifiable {
    case robot, mascot, dots, bars, spinner, pulse, sparkle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .robot: return "Robot"
        case .mascot: return "Claude mascot"
        case .dots: return "Bouncing dots"
        case .bars: return "Equalizer"
        case .spinner: return "Spinner"
        case .pulse: return "Pulse"
        case .sparkle: return "Sparkle"
        }
    }

    /// Seconds per frame.
    var frameInterval: TimeInterval {
        switch self {
        case .robot: return 0.15
        case .mascot: return 0.16
        case .dots: return 0.1
        case .bars: return 0.1
        case .spinner: return 0.08
        case .pulse: return 0.1
        case .sparkle: return 0.1
        }
    }

    var frames: [NSImage] {
        if let cached = Self.cache[self] { return cached }
        let built = build()
        Self.cache[self] = built
        return built
    }

    static var current: ActivityAnimation {
        ActivityAnimation(rawValue: UserDefaults.standard.string(forKey: PrefKey.activityAnimation) ?? "") ?? .robot
    }

    private static var cache: [ActivityAnimation: [NSImage]] = [:]

    private func build() -> [NSImage] {
        switch self {
        case .robot: return Robot.frames
        case .mascot: return Mascot.frames
        case .dots: return Self.vector(count: 10, width: 18, draw: Self.dots)
        case .bars: return Self.vector(count: 12, width: 16, draw: Self.bars)
        case .spinner: return Self.vector(count: 8, width: 16, draw: Self.spinner)
        case .pulse: return Self.vector(count: 12, width: 16, draw: Self.pulse)
        case .sparkle: return Self.vector(count: 12, width: 16, draw: Self.sparkle)
        }
    }

    // MARK: - Vector styles (16 pt tall, origin bottom-left; t runs 0..<1 over the loop)

    private static let height: CGFloat = 16

    private static func vector(count: Int, width: CGFloat,
                               draw: @escaping (_ t: CGFloat, _ size: NSSize) -> Void) -> [NSImage] {
        (0..<count).map { i in
            let size = NSSize(width: width, height: height)
            let img = NSImage(size: size, flipped: false) { _ in
                draw(CGFloat(i) / CGFloat(count), size)
                return true
            }
            img.isTemplate = true
            img.accessibilityDescription = "Claude session working"
            return img
        }
    }

    /// Three dots hopping in a wave.
    private static func dots(_ t: CGFloat, _ size: NSSize) {
        let r: CGFloat = 2.2
        for j in 0..<3 {
            let phase = 2 * .pi * t - CGFloat(j) * 0.9
            let hop = max(0, sin(phase)) * 4.5
            let x = size.width / 2 + CGFloat(j - 1) * 6
            let y = size.height / 2 - 2 + hop
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
        }
    }

    /// Four bars rising and falling like a level meter.
    private static func bars(_ t: CGFloat, _ size: NSSize) {
        let w: CGFloat = 2.5, gap: CGFloat = 1.5
        let total = 4 * w + 3 * gap
        let speeds: [CGFloat] = [1, 2, 1, 2]       // whole cycles per loop, so it repeats cleanly
        let offsets: [CGFloat] = [0, 1.7, 3.1, 4.4]
        NSColor.black.setFill()
        for j in 0..<4 {
            let level = 0.5 + 0.5 * sin(2 * .pi * t * speeds[j] + offsets[j])
            let h = 3 + 10 * level
            let x = (size.width - total) / 2 + CGFloat(j) * (w + gap)
            NSBezierPath(roundedRect: NSRect(x: x, y: (size.height - 13) / 2, width: w, height: h),
                         xRadius: 1, yRadius: 1).fill()
        }
    }

    /// Eight spokes with a fading tail, turning clockwise.
    private static func spinner(_ t: CGFloat, _ size: NSSize) {
        let c = NSPoint(x: size.width / 2, y: size.height / 2)
        let head = Int((t * 8).rounded())
        for k in 0..<8 {
            let age = CGFloat((head - k + 8) % 8)            // 0 = brightest
            NSColor.black.withAlphaComponent(1 - age / 8 * 0.85).setStroke()
            let a = .pi / 2 - CGFloat(k) * .pi / 4          // clockwise from 12 o'clock
            let p = NSBezierPath()
            p.move(to: NSPoint(x: c.x + cos(a) * 3.5, y: c.y + sin(a) * 3.5))
            p.line(to: NSPoint(x: c.x + cos(a) * 7, y: c.y + sin(a) * 7))
            p.lineWidth = 1.8
            p.lineCapStyle = .round
            p.stroke()
        }
    }

    /// A dot sending out a ring that widens and fades.
    private static func pulse(_ t: CGFloat, _ size: NSSize) {
        let c = NSPoint(x: size.width / 2, y: size.height / 2)
        let core: CGFloat = 2.6 + 0.6 * sin(2 * .pi * t)
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - core, y: c.y - core, width: 2 * core, height: 2 * core)).fill()
        let r = 3.5 + 4 * t
        NSColor.black.withAlphaComponent(1 - t * 0.9).setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ring.lineWidth = 1.4
        ring.stroke()
    }

    /// A four-point star that turns and twinkles, with a small companion star.
    private static func sparkle(_ t: CGFloat, _ size: NSSize) {
        func star(center: NSPoint, radius: CGFloat, angle: CGFloat) {
            let p = NSBezierPath()
            for k in 0..<8 {
                let a = angle + CGFloat(k) * .pi / 4
                let r = k % 2 == 0 ? radius : radius * 0.3
                let pt = NSPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
                k == 0 ? p.move(to: pt) : p.line(to: pt)
            }
            p.close()
            p.fill()
        }
        let beat = 0.5 + 0.5 * sin(2 * .pi * t)
        NSColor.black.setFill()
        star(center: NSPoint(x: 7, y: 7), radius: 4.5 + 2 * beat, angle: .pi / 2 + t * .pi / 2)
        NSColor.black.withAlphaComponent(0.35 + 0.65 * (1 - beat)).setFill()
        star(center: NSPoint(x: 13.2, y: 12.8), radius: 1.5 + 1.2 * (1 - beat), angle: .pi / 2)
    }
}

/// Claude Code's pixel mascot, as in the terminal's welcome logo: drawn from our own grid at
/// twice the logo's vertical resolution, so the eyes are tall slits. It walks with a bob, its
/// arms dip on the down step, and it blinks now and then.
private enum Mascot {
    static var frames: [NSImage] { sequence.map { PixelArt.image($0, pixel: 1.5) } }

    // 18 × 10 grid; "#" is ink.
    private static let up = [
        "...############...",
        "...############...",
        "...##.######.##...",
        "...##.######.##...",
        ".################.",
        ".################.",
        "...############...",
        "...############...",
        "....#.#....#.#....",
        "....#.#....#.#....",
    ]
    private static let down = [
        "..................",
        "...############...",
        "...############...",
        "...##.######.##...",
        "...##.######.##...",
        ".################.",
        "...############...",
        "...############...",
        "...############...",
        ".....#.#..#.#.....",
    ]
    private static func blink(_ rows: [String]) -> [String] {
        rows.map { $0 == "...##.######.##..." ? "...############..." : $0 }
    }

    private static let sequence = [up, down, up, down, blink(up), down, up, down]
}

/// Character grid -> template image; "#" is ink, anything else is transparent.
enum PixelArt {
    static func image(_ rows: [String], pixel: CGFloat) -> NSImage {
        let cols = rows.map(\.count).max() ?? 0
        let size = NSSize(width: CGFloat(cols) * pixel, height: CGFloat(rows.count) * pixel)
        let img = NSImage(size: size, flipped: true) { _ in
            NSColor.black.setFill()
            for (y, row) in rows.enumerated() {
                for (x, ch) in row.enumerated() where ch == "#" {
                    NSRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: pixel, height: pixel).fill()
                }
            }
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "Claude session working"
        return img
    }
}

/// The little pixel robot: walks, wiggles its antenna and blinks now and then.
private enum Robot {
    static var frames: [NSImage] { sequence.map { PixelArt.image($0, pixel: 1.5) } }

    // 12 × 11 grid; "#" is ink, anything else is transparent.
    private static let antennaLeft = ["....#.......",
                                      ".....##....."]
    private static let antennaRight = [".......#....",
                                       ".....##....."]
    private static let eyesOpen = "..#..##..#.."
    private static let eyesShut = "..########.."
    private static let body = ["...######...",
                               "..########..",
                               nil,                // eyes
                               "..########..",
                               ".##########.",
                               "#.########.#",
                               "..########.."]
    private static let strideA = ["..##....##..",
                                  "..#......#.."]
    private static let strideB = ["...##..##...",
                                  "....#..#...."]

    /// (antenna leans left, eyes open, first stride) — one blink every 8 frames.
    private static let sequence: [[String]] = [
        (true, true, true), (false, true, false), (true, true, true), (false, true, false),
        (true, true, true), (false, false, false), (true, true, true), (false, true, false),
    ].map { left, open, a in
        (left ? antennaLeft : antennaRight)
            + body.map { $0 ?? (open ? eyesOpen : eyesShut) }
            + (a ? strideA : strideB)
    }
}

/// Color of the menu bar animation. `.system` keeps the template look (black or white to
/// match the menu bar); the others paint the frames in a fixed color.
enum ActivityColor: String, CaseIterable, Identifiable {
    case system, accent, claude, orange, red, pink, purple, blue, teal, green, yellow, custom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Menu bar (black/white)"
        case .accent: return "Accent color"
        case .claude: return "Claude orange"
        case .custom: return "Custom"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// nil for `.system`. System colors are dynamic, so they adapt to light/dark menu bars.
    var color: NSColor? {
        switch self {
        case .system: return nil
        case .accent: return .controlAccentColor
        case .claude: return NSColor(srgbRed: 0xD9 / 255, green: 0x77 / 255, blue: 0x57 / 255, alpha: 1)
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .pink: return .systemPink
        case .purple: return .systemPurple
        case .blue: return .systemBlue
        case .teal: return .systemTeal
        case .green: return .systemGreen
        case .yellow: return .systemYellow
        case .custom: return NSColor(hex: UserDefaults.standard.string(forKey: PrefKey.activityCustomColor) ?? "")
            ?? .systemOrange
        }
    }

    static var current: ActivityColor {
        ActivityColor(rawValue: UserDefaults.standard.string(forKey: PrefKey.activityColor) ?? "") ?? .system
    }

    /// The style's frames in this color (the template frames themselves for `.system`).
    func frames(for style: ActivityAnimation) -> [NSImage] {
        guard let color else { return style.frames }
        return style.frames.map { src in
            let img = NSImage(size: src.size, flipped: false) { rect in
                src.draw(in: rect)
                color.set()
                rect.fill(using: .sourceAtop)   // keep the frame's alpha, replace its color
                return true
            }
            img.isTemplate = false
            img.accessibilityDescription = src.accessibilityDescription
            return img
        }
    }
}

extension NSColor {
    /// "#RRGGBB" -> color (sRGB).
    convenience init?(hex: String) {
        let s = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// color -> "#RRGGBB" (sRGB).
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}
