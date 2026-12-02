// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// The little pixel robot that walks in the menu bar while a session works.
/// Drawn from character grids as template images, so macOS paints it black or white
/// to match the menu bar. Frames are built once and cached.
enum ActivitySprite {
    /// Seconds per frame.
    static let frameInterval: TimeInterval = 0.15

    static let frames: [NSImage] = sequence.map(image)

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

    private static let pixel: CGFloat = 1.5   // points per grid cell (3 px on Retina)

    private static func image(_ rows: [String]) -> NSImage {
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
