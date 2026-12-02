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
            guard let self, MenuBarIcon.current != self.iconChoice else { return }
            self.iconChoice = MenuBarIcon.current
            self.updateButton()
        }
    }

    func tearDown() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        stopTicking()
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

        let waiting = sessions.filter { $0.state == .waiting }.count
        let working = sessions.filter { $0.state == .working }.count
        button.toolTip = sessions.isEmpty
            ? "Claude Session Monitor — no sessions"
            : "Claude Session Monitor — \(waiting) waiting, \(working) working, \(sessions.count - waiting - working) idle"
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
        s.append(NSAttributedString(string: "   \(session.state.rawValue)", attributes: [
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
