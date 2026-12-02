// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// The menu bar item: icon + badge, and the popup menu listing live sessions.
final class StatusController: NSObject, NSMenuDelegate {
    var onSelectSession: ((Session) -> Void)?
    var onOpenPreferences: (() -> Void)?
    /// Optional display title for a session (e.g. the Claude desktop app's session title).
    var titleProvider: ((Session) -> String?)?

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var sessions: [Session] = []
    private var rowItems: [(item: NSMenuItem, session: Session, title: String?)] = []
    private var tickTimer: Timer?
    private var menuIsOpen = false
    private var muteItem: NSMenuItem?
    private var defaultsObserver: NSObjectProtocol?
    private var iconChoice = MenuBarIcon.current
    private var showActivity = UserDefaults.standard.bool(forKey: PrefKey.showActivity)
    private var showActivityTime = UserDefaults.standard.bool(forKey: PrefKey.showActivityTime)
    private var animation = ActivityAnimation.current
    private var animationColor = ActivityColor.current
    private var animationCustomHex = UserDefaults.standard.string(forKey: PrefKey.activityCustomColor)
    private lazy var animationFrames = animationColor.frames(for: animation)
    // menu bar activity (animation + label + clock) for the lead working session
    private var activityLead: Session?
    private var otherActive = 0
    private var animTimer: Timer?
    private var frameIndex = 0
    private var lastActivityTitle: String?

    override init() {
        super.init()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.imagePosition = .imageLeading
        item.button?.toolTip = "Claude Session Monitor"
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
        rebuildMenu()
        updateButton()
        // redraw when the icon is changed in Preferences
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let show = UserDefaults.standard.bool(forKey: PrefKey.showActivity)
            let time = UserDefaults.standard.bool(forKey: PrefKey.showActivityTime)
            let style = ActivityAnimation.current
            let color = ActivityColor.current
            let hex = UserDefaults.standard.string(forKey: PrefKey.activityCustomColor)
            let looksChanged = style != self.animation || color != self.animationColor
                || (color == .custom && hex != self.animationCustomHex)
            guard MenuBarIcon.current != self.iconChoice || show != self.showActivity
                || time != self.showActivityTime || looksChanged else { return }
            if looksChanged {
                if style != self.animation { self.stopAnimating() }   // restart at the new style's speed
                self.animation = style
                self.animationColor = color
                self.animationCustomHex = hex
                self.animationFrames = color.frames(for: style)
            }
            self.iconChoice = MenuBarIcon.current
            self.showActivity = show
            self.showActivityTime = time
            self.updateButton()
        }
    }

    func tearDown() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        stopTicking()
        stopAnimating()
        menu.delegate = nil
        menu.removeAllItems()
        rowItems.removeAll()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    func update(sessions: [Session]) {
        self.sessions = sessions
        updateButton()
        if menuIsOpen { rebuildMenu() }
    }

    // MARK: - Panel button

    private func updateButton() {
        guard let button = statusItem?.button else { return }
        let active = sessions.filter { $0.state != .idle }.count
        let anyWaiting = sessions.contains { $0.state == .waiting }
        let waiting = sessions.filter { $0.state == .waiting }.count
        let working = sessions.filter { $0.state == .working }.count
        button.toolTip = sessions.isEmpty
            ? "Claude Session Monitor — no sessions"
            : "Claude Session Monitor — \(waiting) waiting, \(working) working, \(sessions.count - waiting - working) idle"

        // A waiting session keeps the orange icon so it stands out; otherwise show what the
        // most recently started working session is doing.
        if showActivity, !anyWaiting,
           let lead = sessions.filter({ $0.state == .working }).max(by: { $0.turnOrStateDate < $1.turnOrStateDate }) {
            activityLead = lead
            otherActive = active - 1
            button.appearsDisabled = false
            startAnimating()
            renderActivity()
            return
        }
        activityLead = nil
        lastActivityTitle = nil
        stopAnimating()

        let symbol = active > 0 ? iconChoice.activeSymbol : iconChoice.idleSymbol
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Claude sessions")
        let tint: NSColor? = anyWaiting ? .systemOrange : nil
        if let tint {
            // The menu bar renders template images monochrome and ignores contentTintColor,
            // so the accent needs a real (non-template) colored image.
            image = image?.withSymbolConfiguration(.init(paletteColors: [tint]))
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        button.image = image
        if active > 0 {
            var attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
            ]
            if let tint { attrs[.foregroundColor] = tint }
            button.attributedTitle = NSAttributedString(string: " \(active)", attributes: attrs)
        } else {
            button.title = ""
        }
        // dimmed when nothing is working or waiting
        button.appearsDisabled = active == 0
    }

    // MARK: - Menu bar activity

    private func startAnimating() {
        guard animTimer == nil else { return }
        // Reduce Motion: hold one frame and only tick the clock.
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        frameIndex = 0
        let t = Timer(timeInterval: still ? 1 : animation.frameInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            if !still { self.frameIndex += 1 }
            self.renderActivity()
        }
        // .common so it keeps running while a menu is open
        RunLoop.main.add(t, forMode: .common)
        animTimer = t
    }

    private func stopAnimating() {
        animTimer?.invalidate()
        animTimer = nil
    }

    /// Sprite frame + " Running command  18m 43s" (+N when other sessions are working too).
    private func renderActivity() {
        guard let button = statusItem?.button, let lead = activityLead else { return }
        let frames = animationFrames
        button.image = frames[frameIndex % frames.count]
        var text = " \(lead.activity)"
        if showActivityTime {
            text += "  \(DurationFormat.short(Date().timeIntervalSince(lead.turnOrStateDate)))"
        }
        if otherActive > 0 { text += "  +\(otherActive)" }
        // Re-setting the title re-lays out the status item; the clock only changes once a second.
        guard text != lastActivityTitle else { return }
        lastActivityTitle = text
        button.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        ])
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        rebuildMenu()
        startTicking()
    }

    func menuDidClose(_ menu: NSMenu) {
        menuIsOpen = false
        stopTicking()
    }

    private func startTicking() {
        stopTicking()
        // .common so it also fires while the menu is tracking events
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshRows() }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
    }

    private func stopTicking() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        rowItems.removeAll()

        let header = NSMenuItem(title: "Claude Code sessions", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        if sessions.isEmpty {
            let empty = NSMenuItem(title: "No running sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        let defaults = UserDefaults.standard
        let shown = defaults.bool(forKey: PrefKey.showAllSessions)
            ? sessions
            : Array(sessions.prefix(max(1, defaults.integer(forKey: PrefKey.maxSessions))))
        for session in shown {
            let item = NSMenuItem(title: session.project, action: #selector(selectRow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session.sessionId
            item.image = Self.dot(for: session.state)
            item.toolTip = session.cwd
            let title = titleProvider?(session)
            item.attributedTitle = Self.rowTitle(for: session, title: title)
            menu.addItem(item)
            rowItems.append((item, session, title))
        }
        if shown.count < sessions.count {
            let more = NSMenuItem(title: "+\(sessions.count - shown.count) more (change in Preferences)", action: nil, keyEquivalent: "")
            more.isEnabled = false
            menu.addItem(more)
        }

        menu.addItem(.separator())
        let mute = NSMenuItem(title: "Mute notifications", action: #selector(toggleMute(_:)), keyEquivalent: "")
        mute.target = self
        mute.state = UserDefaults.standard.bool(forKey: PrefKey.muteNotifications) ? .on : .off
        menu.addItem(mute)
        muteItem = mute

        let prefs = NSMenuItem(title: "Preferences…", action: #selector(openPreferences(_:)), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Claude Session Monitor",
                              action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    /// Called every second while the menu is open: only the elapsed time changes.
    private func refreshRows() {
        for (item, session, title) in rowItems {
            item.attributedTitle = Self.rowTitle(for: session, title: title)
        }
    }

    @objc private func selectRow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let session = sessions.first(where: { $0.sessionId == id }) else { return }
        onSelectSession?(session)
    }

    @objc private func toggleMute(_ sender: NSMenuItem) {
        let muted = !UserDefaults.standard.bool(forKey: PrefKey.muteNotifications)
        UserDefaults.standard.set(muted, forKey: PrefKey.muteNotifications)
        sender.state = muted ? .on : .off
    }

    @objc private func openPreferences(_ sender: NSMenuItem) {
        onOpenPreferences?()
    }

    // MARK: - Row rendering

    static func color(for state: SessionState) -> NSColor {
        switch state {
        case .waiting: return .systemOrange
        case .working: return .systemGreen
        case .idle: return .tertiaryLabelColor
        }
    }

    static func dot(for state: SessionState) -> NSImage {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color(for: state).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    /// "project — title   working · 6m 12s"
    /// "last prompt (dim)"
    static func rowTitle(for session: Session, title: String?) -> NSAttributedString {
        let s = NSMutableAttributedString()
        s.append(NSAttributedString(string: session.project, attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor,
        ]))
        if let title, !title.isEmpty {
            let short = title.count > 48 ? String(title.prefix(47)) + "…" : title
            s.append(NSAttributedString(string: " — \(short)", attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        // "running command", "thinking"… while working; "waiting" / "idle" otherwise
        let stateText = session.state == .working
            ? session.activity.prefix(1).lowercased() + session.activity.dropFirst()
            : session.state.rawValue
        s.append(NSAttributedString(string: "   \(stateText)", attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium),
            .foregroundColor: session.state == .idle ? NSColor.secondaryLabelColor : color(for: session.state),
        ]))
        let elapsed = DurationFormat.short(Date().timeIntervalSince(session.stateSinceDate))
        s.append(NSAttributedString(string: " · \(elapsed)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        let subtitle = session.subtitle
        if !subtitle.isEmpty {
            s.append(NSAttributedString(string: "\n" + subtitle, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        return s
    }
}
