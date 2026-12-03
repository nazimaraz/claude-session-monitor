// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// One session in the menu, drawn as a custom view so the time and the APP/CLI tag can sit
/// at the menu's right edge (a plain menu item reserves a key-equivalent column there).
///
///   ● project — title                         6m 12s  [APP]
///     running command · last prompt
///
/// A menu item with a view draws its own highlight and handles its own click.
final class SessionRowView: NSView {
    static let height: CGFloat = 42

    var onClick: (() -> Void)?
    var isHighlighted = false {
        didSet { if isHighlighted != oldValue { applyContent(); needsDisplay = true } }
    }

    private var session: Session
    private let title: String?
    private let surface: SessionSurface?
    /// Idle, but finished since the user last looked: shown as "finished" in its badge color.
    private let finished: Bool

    private let dot = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let detailField = NSTextField(labelWithString: "")
    private let timeField = NSTextField(labelWithString: "")
    private let pill = NSImageView()

    // MARK: Metrics

    private static let inset: CGFloat = 14       // left and right padding inside the menu
    private static let dotSize: CGFloat = 8
    private static let dotGap: CGFloat = 8
    private static let timeGap: CGFloat = 16      // minimum space between the name and the time
    private static let pillGap: CGFloat = 8
    private static let nameFont = NSFont.menuFont(ofSize: 0)
    private static let detailFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    private static let stateFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    private static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    /// Widest the clock gets ("59m 59s"), so ticking never shifts the column.
    private static let timeWidth = ceil(NSAttributedString(string: "59m 59s", attributes: [.font: timeFont]).size().width)
    private static var pillWidth: CGFloat { pillImage(.app, selected: false).size.width }

    /// The width that fits every row without truncating (clamped to a sensible range).
    static func preferredWidth(for rows: [(session: Session, title: String?, finished: Bool)]) -> CGFloat {
        let lead = inset + dotSize + dotGap
        let columns = timeGap + timeWidth + pillGap + pillWidth + inset
        var width: CGFloat = 320
        for row in rows {
            let name = headline(row.session, row.title, selected: false).size().width
            let detail = detailLine(row.session, finished: row.finished, selected: false).size().width
            width = max(width, lead + name + columns, lead + detail + inset)
        }
        return min(ceil(width), 620)
    }

    init(session: Session, title: String?, surface: SessionSurface?, finished: Bool = false, width: CGFloat) {
        self.session = session
        self.title = title
        self.surface = surface
        self.finished = finished
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Self.height))
        autoresizingMask = [.width]   // stretch with the menu, keeping the right column at its edge

        for label in [nameField, detailField, timeField] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.drawsBackground = false
            label.isBordered = false
            label.usesSingleLineMode = true
            addSubview(label)
        }
        nameField.lineBreakMode = .byTruncatingTail
        detailField.lineBreakMode = .byTruncatingTail
        nameField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detailField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        timeField.alignment = .right
        timeField.font = Self.timeFont
        for view in [dot, pill] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.imageScaling = .scaleNone
            addSubview(view)
        }
        pill.isHidden = surface == nil

        NSLayoutConstraint.activate([
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset),
            dot.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: Self.dotSize),
            dot.heightAnchor.constraint(equalToConstant: Self.dotSize),

            nameField.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: Self.dotGap),
            nameField.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: timeField.leadingAnchor, constant: -Self.timeGap),

            detailField.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            detailField.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 1),
            detailField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.inset),

            // the right column: tag pinned to the edge, time right-aligned before it. The tag's
            // slot is kept even without a tag so every row's time lines up.
            pill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset),
            pill.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            pill.widthAnchor.constraint(equalToConstant: Self.pillWidth),
            timeField.trailingAnchor.constraint(equalTo: pill.leadingAnchor, constant: -Self.pillGap),
            timeField.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
            timeField.widthAnchor.constraint(equalToConstant: Self.timeWidth),
        ])

        toolTip = [surface.map { $0 == .app ? "Claude app" : "Terminal / editor" }, session.cwd]
            .compactMap { $0 }.joined(separator: " · ")
        applyContent()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Called every second while the menu is open.
    func refresh() {
        timeField.stringValue = Self.elapsed(session)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard isHighlighted else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    override func mouseUp(with event: NSEvent) {
        enclosingMenuItem?.menu?.cancelTracking()
        onClick?()
    }

    private func applyContent() {
        let selected = isHighlighted
        dot.image = Self.dotImage(for: session.state, finished: finished, selected: selected)
        nameField.attributedStringValue = Self.headline(session, title, selected: selected)
        detailField.attributedStringValue = Self.detailLine(session, finished: finished, selected: selected)
        timeField.textColor = selected ? .selectedMenuItemTextColor : .secondaryLabelColor
        timeField.stringValue = Self.elapsed(session)
        if let surface { pill.image = Self.pillImage(surface, selected: selected) }
    }

    // MARK: Content

    private static func elapsed(_ session: Session) -> String {
        DurationFormat.short(Date().timeIntervalSince(session.stateSinceDate))
    }

    /// "project — title"
    private static func headline(_ session: Session, _ title: String?, selected: Bool) -> NSAttributedString {
        let s = NSMutableAttributedString(string: session.project, attributes: [
            .font: nameFont,
            .foregroundColor: selected ? NSColor.selectedMenuItemTextColor : NSColor.labelColor,
        ])
        if let title, !title.isEmpty {
            s.append(NSAttributedString(string: " — " + title, attributes: [
                .font: nameFont,
                .foregroundColor: selected ? NSColor.selectedMenuItemTextColor.withAlphaComponent(0.8)
                                           : NSColor.secondaryLabelColor,
            ]))
        }
        return s
    }

    /// "running command · last prompt": the state in its color, then the prompt or message.
    private static func detailLine(_ session: Session, finished: Bool, selected: Bool) -> NSAttributedString {
        let stateText = session.state == .working
            ? session.activity.prefix(1).lowercased() + session.activity.dropFirst()
            : finished ? "finished" : session.state.rawValue
        let stateColor = finished ? ActivityColor.badgeColor(.finished)
            : session.state == .idle ? NSColor.secondaryLabelColor : color(for: session.state)
        let s = NSMutableAttributedString(string: stateText, attributes: [
            .font: stateFont,
            .foregroundColor: selected ? NSColor.selectedMenuItemTextColor : stateColor,
        ])
        let subtitle = session.subtitle
        if !subtitle.isEmpty {
            s.append(NSAttributedString(string: " · " + truncate(subtitle, to: 70), attributes: [
                .font: detailFont,
                .foregroundColor: selected ? NSColor.selectedMenuItemTextColor.withAlphaComponent(0.8)
                                           : NSColor.secondaryLabelColor,
            ]))
        }
        return s
    }

    private static func truncate(_ text: String, to max: Int) -> String {
        text.count > max ? String(text.prefix(max - 1)).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    // MARK: Images

    static func color(for state: SessionState) -> NSColor {
        switch state {
        case .waiting: return ActivityColor.badgeColor(.waiting)
        case .working: return .systemGreen
        case .idle: return .tertiaryLabelColor
        }
    }

    private static func dotImage(for state: SessionState, finished: Bool, selected: Bool) -> NSImage {
        let fill = selected ? NSColor.selectedMenuItemTextColor
            : finished ? ActivityColor.badgeColor(.finished) : color(for: state)
        let image = NSImage(size: NSSize(width: dotSize, height: dotSize), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.accessibilityDescription = finished ? "finished" : state.rawValue
        return image
    }

    private static var pillCache: [String: NSImage] = [:]

    /// A small rounded "APP" / "CLI" tag. Drawn lazily, so its colors follow the appearance.
    static func pillImage(_ surface: SessionSurface, selected: Bool) -> NSImage {
        let key = surface.rawValue + (selected ? "+" : "")
        if let cached = pillCache[key] { return cached }
        let text = surface.rawValue as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .semibold),
            .foregroundColor: selected ? NSColor.selectedMenuItemTextColor : NSColor.secondaryLabelColor,
        ]
        let textSize = text.size(withAttributes: attrs)
        let size = NSSize(width: ceil(textSize.width) + 10, height: 14)
        let image = NSImage(size: size, flipped: false) { rect in
            (selected ? NSColor.selectedMenuItemTextColor.withAlphaComponent(0.25)
                      : NSColor.secondaryLabelColor.withAlphaComponent(0.18)).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
            text.draw(at: NSPoint(x: (rect.width - textSize.width) / 2, y: (rect.height - textSize.height) / 2),
                      withAttributes: attrs)
            return true
        }
        image.accessibilityDescription = surface == .app ? "Claude app" : "Terminal"
        pillCache[key] = image
        return image
    }
}
