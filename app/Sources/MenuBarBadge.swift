// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// What a colored count in the menu bar stands for.
enum BadgeKind {
    /// Sessions waiting for you (a permission prompt or a question).
    case waiting
    /// Sessions that finished a turn since you last looked.
    case finished
}

extension ActivityColor {
    /// The colors offered for badges: fixed colors only, since a pill needs a fill.
    static let badgeChoices: [ActivityColor] = allCases.filter { $0 != .system && $0 != .custom }

    /// The color chosen in Preferences for this kind of badge.
    static func badge(_ kind: BadgeKind) -> ActivityColor {
        let key = kind == .waiting ? PrefKey.waitingBadgeColor : PrefKey.finishedBadgeColor
        let fallback: ActivityColor = kind == .waiting ? .orange : .blue
        guard let c = ActivityColor(rawValue: UserDefaults.standard.string(forKey: key) ?? ""),
              badgeChoices.contains(c) else { return fallback }
        return c
    }

    static func badgeColor(_ kind: BadgeKind) -> NSColor {
        badge(kind).color ?? (kind == .waiting ? .systemOrange : .systemBlue)
    }
}

/// A rounded, colored pill with a count, laid into the status item's title.
enum MenuBarBadge {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
    private static let height: CGFloat = 15

    static func pill(count: Int, kind: BadgeKind) -> NSAttributedString {
        let fill = ActivityColor.badgeColor(kind)
        let text = "\(count)" as NSString
        let textSize = text.size(withAttributes: [.font: font])
        let size = NSSize(width: max(height, ceil(textSize.width) + 9), height: height)
        // Drawn lazily, so dynamic system colors follow the menu bar's light/dark appearance.
        let image = NSImage(size: size, flipped: false) { rect in
            fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
            text.draw(at: NSPoint(x: (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2),
                      withAttributes: [.font: font, .foregroundColor: textColor(on: fill)])
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = kind == .waiting ? "\(count) waiting" : "\(count) finished"
        let attachment = NSTextAttachment()
        attachment.image = image
        // centre the pill on the title's cap height
        let titleFont = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        attachment.bounds = NSRect(x: 0, y: (titleFont.capHeight - size.height) / 2,
                                   width: size.width, height: size.height)
        return NSAttributedString(attachment: attachment)
    }

    /// White digits, or black on light fills such as yellow.
    private static func textColor(on fill: NSColor) -> NSColor {
        guard let c = fill.usingColorSpace(.sRGB) else { return .white }
        let luminance = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return luminance > 0.65 ? .black : .white
    }
}
