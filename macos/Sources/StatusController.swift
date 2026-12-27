// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// The menu bar item: icon + badge, and the popup menu listing live sessions.
final class StatusController: NSObject, NSMenuDelegate {
    var onSelectSession: ((Session) -> Void)?
    var onOpenPreferences: (() -> Void)?
    /// What a session is called: its environment in the desktop app, or its project folder.
    var nameProvider: (Session) -> String = { $0.project }
    /// Optional display title for a session (e.g. the Claude desktop app's session title).
    var titleProvider: ((Session) -> String?)?
    /// Whether the Claude desktop app owns the session; used when the record has no entrypoint.
    var isDesktopSession: ((Session) -> Bool)?

    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var sessions: [Session] = []
    private var remoteStatus = RemoteSessionStore.Status.none
    private var rowItems: [(item: NSMenuItem, view: SessionRowView)] = []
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
    // menu bar activity (animation + label + clock) for the lead working session, or the lead
    // session with background tasks when none works
    private var activityLead: Session?
    private var otherActive = 0
    private var animTimer: Timer?
    private var frameIndex = 0
    private var lastActivityTitle: String?
    // sessions that went working -> idle since the user last looked, with when they finished
    private var finishedUnseen: [String: Date] = [:]
    private var seenTimer: Timer?
    private var finishedBadge = 0
    private var showBadges = UserDefaults.standard.bool(forKey: PrefKey.showBadges)
    private var badgeColors = StatusController.badgeColorKey()
    private var workspaceObserver: NSObjectProtocol?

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
            let badges = UserDefaults.standard.bool(forKey: PrefKey.showBadges)
            let badgeColors = Self.badgeColorKey()
            guard MenuBarIcon.current != self.iconChoice || show != self.showActivity
                || time != self.showActivityTime || looksChanged
                || badges != self.showBadges || badgeColors != self.badgeColors else { return }
            self.showBadges = badges
            self.badgeColors = badgeColors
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
        // switching to a session's terminal, or to the Claude app showing it, counts as seeing it
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.dropSeen()
        }
    }

    private static func badgeColorKey() -> String {
        "\(ActivityColor.badge(.waiting).rawValue)/\(ActivityColor.badge(.finished).rawValue)"
    }

    func tearDown() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        if let workspaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver) }
        workspaceObserver = nil
        seenTimer?.invalidate()
        seenTimer = nil
        stopTicking()
        stopAnimating()
        menu.delegate = nil
        menu.removeAllItems()
        rowItems.removeAll()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    /// `old` is the previous records by session id, to spot sessions that just finished.
    func update(sessions: [Session], old: [String: Session] = [:], remote: RemoteSessionStore.Status = .none) {
        let before = (self.sessions, remoteHeader, remoteStatus == .outdated)
        self.sessions = sessions
        remoteStatus = remote
        trackFinished(old: old)
        updateButton()
        // the Claude app refreshes the remote list every few seconds, mostly without changes
        if menuIsOpen, before != (sessions, remoteHeader, remote == .outdated) { rebuildMenu() }
    }

    /// A session that went working -> idle counts as finished until the user looks at it
    /// (see `isOnScreen`), opens it from its row, or uses "Clear finished". Not when it is on
    /// screen as it finishes, or when the user interrupted it. It stops counting once it starts
    /// another turn or ends.
    private func trackFinished(old: [String: Session]) {
        let now = Date()
        for session in sessions where session.state == .idle && old[session.sessionId]?.state == .working {
            if session.interrupted || isOnScreen(session) { continue }
            finishedUnseen[session.sessionId] = now
        }
        let idle = Set(sessions.filter { $0.state == .idle }.map(\.sessionId))
        finishedUnseen = finishedUnseen.filter { idle.contains($0.key) }
        updateSeenTimer()
    }

    /// Whether the user is looking at the session now. A terminal session: its terminal app is
    /// in front (which tab is unknown). A Claude desktop session: the app is in front and
    /// shows that session, i.e. it is the one opened most recently there. A remote session: it
    /// has been opened, on any device, since it last did something.
    private func isOnScreen(_ session: Session) -> Bool {
        if let remote = session.remote { return !remote.unread }
        guard let pid = session.pid, let owner = TerminalFocus.owningApp(of: pid),
              owner.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return false }
        guard let entry = DesktopSessions.shared.entry(forCliSessionId: session.sessionId) else { return true }
        return DesktopSessions.shared.focusedEntry()?.localId == entry.localId
    }

    /// Forget finished sessions the user has looked at: on screen now, or (desktop sessions)
    /// opened in the Claude app since they finished.
    private func dropSeen() {
        guard !finishedUnseen.isEmpty else { return }
        let seen = sessions.filter { session in
            guard let finishedAt = finishedUnseen[session.sessionId] else { return false }
            if let focused = DesktopSessions.shared.entry(forCliSessionId: session.sessionId)?.lastFocused,
               focused > finishedAt { return true }
            return isOnScreen(session)
        }
        guard !seen.isEmpty else { return }
        for session in seen { finishedUnseen[session.sessionId] = nil }
        updateSeenTimer()
        updateButton()
        if menuIsOpen { rebuildMenu() }
    }

    /// Switching sessions inside the Claude app fires no notification, so while some finished
    /// session is unseen, check every 2 s.
    private func updateSeenTimer() {
        if finishedUnseen.isEmpty {
            seenTimer?.invalidate()
            seenTimer = nil
        } else if seenTimer == nil {
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.dropSeen() }
            RunLoop.main.add(t, forMode: .common)
            seenTimer = t
        }
    }

    private func isFinishedUnseen(_ session: Session) -> Bool {
        showBadges && finishedUnseen[session.sessionId] != nil
    }

    // MARK: - Panel button

    private func updateButton() {
        guard let button = statusItem?.button else { return }
        let active = sessions.filter { $0.state != .idle }.count
        let anyWaiting = sessions.contains { $0.state == .waiting }
        let waiting = sessions.filter { $0.state == .waiting }.count
        let working = sessions.filter { $0.state == .working }.count
        let finished = showBadges ? finishedUnseen.count : 0
        // idle sessions that still run background tasks: shown like working ones, after them
        let busy = sessions.filter(\.isInBackground)
        let tasks = sessions.reduce(0) { $0 + $1.background.count }
        var tip = sessions.isEmpty
            ? "Claude Session Monitor — no sessions"
            : "Claude Session Monitor — \(waiting) waiting, \(working) working, \(sessions.count - waiting - working) idle"
        if tasks > 0 { tip += ", \(tasks) background task\(tasks == 1 ? "" : "s")" }
        if finished > 0 { tip += " (\(finished) finished since you last looked)" }
        button.toolTip = tip

        // A waiting session keeps the orange icon so it stands out; otherwise show what the
        // most recently started working session is doing.
        if showActivity, !anyWaiting,
           let lead = sessions.filter({ $0.state == .working }).max(by: { $0.turnOrStateDate < $1.turnOrStateDate })
            ?? busy.max(by: { $0.backgroundSinceDate < $1.backgroundSinceDate }) {
            activityLead = lead
            otherActive = active + busy.count - 1
            finishedBadge = finished
            lastActivityTitle = nil   // the badge may have changed: draw again
            button.appearsDisabled = false
            startAnimating()
            renderActivity()
            return
        }
        activityLead = nil
        lastActivityTitle = nil
        stopAnimating()

        let symbol = active + busy.count > 0 ? iconChoice.activeSymbol : iconChoice.idleSymbol
        var image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Claude sessions")
        let tint: NSColor? = anyWaiting ? ActivityColor.badgeColor(.waiting) : nil
        if let tint {
            // The menu bar renders template images monochrome and ignores contentTintColor,
            // so the accent needs a real (non-template) colored image.
            image = image?.withSymbolConfiguration(.init(paletteColors: [tint]))
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }
        button.image = image
        var attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold),
        ]
        let title = NSMutableAttributedString()
        if showBadges {
            // plain count of working sessions, then a colored pill each for waiting and finished
            let running = working + busy.count
            if running > 0 { title.append(NSAttributedString(string: " \(running)", attributes: attrs)) }
            for (count, kind) in [(waiting, BadgeKind.waiting), (finished, .finished)] where count > 0 {
                title.append(NSAttributedString(string: " ", attributes: attrs))
                title.append(MenuBarBadge.pill(count: count, kind: kind))
            }
        } else if active + busy.count > 0 {
            if let tint { attrs[.foregroundColor] = tint }
            title.append(NSAttributedString(string: " \(active + busy.count)", attributes: attrs))
        }
        if title.length > 0 { button.attributedTitle = title } else { button.title = "" }
        // dimmed when nothing is working, waiting, running in the background or newly finished
        button.appearsDisabled = active == 0 && busy.isEmpty && finished == 0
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

    /// Sprite frame + " Running command  18m 43s" or " Background command  1m 21s" (+N when
    /// other sessions are working too).
    private func renderActivity() {
        guard let button = statusItem?.button, let lead = activityLead else { return }
        let frames = animationFrames
        button.image = frames[frameIndex % frames.count]
        let background = lead.isInBackground
        var text = " \(background ? lead.backgroundActivity : lead.activity)"
        if showActivityTime {
            let since = background ? lead.backgroundSinceDate : lead.turnOrStateDate
            text += "  \(DurationFormat.short(Date().timeIntervalSince(since)))"
        }
        if otherActive > 0 { text += "  +\(otherActive)" }
        // Re-setting the title re-lays out the status item; the clock only changes once a second.
        guard text != lastActivityTitle else { return }
        lastActivityTitle = text
        let title = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular),
        ])
        if finishedBadge > 0 {
            title.append(NSAttributedString(string: "  "))
            title.append(MenuBarBadge.pill(count: finishedBadge, kind: .finished))
        }
        button.attributedTitle = title
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        HookConnection.shared.refresh()   // settings.json may have changed behind our back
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

        if !HookConnection.shared.isConnected {
            let connect = NSMenuItem(title: "Connect to Claude Code…", action: #selector(connectHooks(_:)), keyEquivalent: "")
            connect.target = self
            connect.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemOrange]))
            connect.toolTip = "The app needs its hooks in Claude Code's settings to see sessions."
            menu.addItem(connect)
            menu.addItem(.separator())
        }
        addHeader("Claude Code sessions")

        if !sessions.contains(where: { $0.remote == nil }) {
            let empty = NSMenuItem(title: "No running sessions", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        let defaults = UserDefaults.standard
        let shown = defaults.bool(forKey: PrefKey.showAllSessions)
            ? sessions
            : Array(sessions.prefix(max(1, defaults.integer(forKey: PrefKey.maxSessions))))
        let rows = shown.map {
            (session: $0, name: self.nameProvider($0), title: self.titleProvider?($0), finished: self.isFinishedUnseen($0))
        }
        let width = SessionRowView.preferredWidth(for: rows)
        func addRow(_ session: Session, _ name: String, _ title: String?, _ finished: Bool) {
            let item = NSMenuItem(title: name, action: #selector(selectRow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = session.sessionId
            let view = SessionRowView(session: session, name: name, title: title, surface: surface(of: session),
                                      finished: finished, width: width)
            view.onClick = { [weak self] in self?.open(session) }
            item.view = view
            menu.addItem(item)
            rowItems.append((item, view))
        }
        for row in rows where row.session.remote == nil { addRow(row.session, row.name, row.title, row.finished) }
        let remoteRows = rows.filter { $0.session.remote != nil }
        if !remoteRows.isEmpty || remoteStatus == .outdated {
            menu.addItem(.separator())
            addHeader(remoteHeader)
            for row in remoteRows { addRow(row.session, row.name, row.title, row.finished) }
            if remoteRows.isEmpty {
                let hint = NSMenuItem(title: "Open the Claude app to see these sessions", action: nil, keyEquivalent: "")
                hint.isEnabled = false
                menu.addItem(hint)
            }
        }
        if shown.count < sessions.count {
            let more = NSMenuItem(title: "+\(sessions.count - shown.count) more (change in Preferences)", action: nil, keyEquivalent: "")
            more.isEnabled = false
            menu.addItem(more)
        }
        let finishedCount = showBadges ? finishedUnseen.count : 0
        if finishedCount > 0 {
            let clear = NSMenuItem(title: "Clear finished (\(finishedCount))", action: #selector(clearFinished(_:)), keyEquivalent: "")
            clear.target = self
            clear.toolTip = "Stop counting these sessions as finished without opening them"
            menu.addItem(.separator())
            menu.addItem(clear)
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

    private func addHeader(_ title: String) {
        if #available(macOS 14.0, *) {
            menu.addItem(.sectionHeader(title: title))
        } else {
            let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
        }
    }

    /// Says how old the list is once the Claude app hasn't refreshed it for a minute.
    private var remoteHeader: String {
        guard case .live(let fetchedAt) = remoteStatus else { return "Remote Control" }
        let age = Date().timeIntervalSince(fetchedAt)
        return age < 60 ? "Remote Control" : "Remote Control — updated \(Int(age / 60))m ago"
    }

    /// Called every second while the menu is open: only the elapsed time changes.
    private func refreshRows() {
        for row in rowItems { row.view.refresh() }
    }

    @objc private func selectRow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let session = sessions.first(where: { $0.sessionId == id }) else { return }
        open(session)
    }

    /// Opening a session from its row counts as looking at it.
    private func open(_ session: Session) {
        if finishedUnseen.removeValue(forKey: session.sessionId) != nil {
            updateSeenTimer()
            updateButton()
        }
        onSelectSession?(session)
    }

    @objc private func clearFinished(_ sender: NSMenuItem) {
        finishedUnseen.removeAll()
        updateSeenTimer()
        updateButton()
    }

    @objc private func connectHooks(_ sender: NSMenuItem) {
        let connection = HookConnection.shared
        if case .unreadable = connection.status {
            onOpenPreferences?()
        } else if !connection.connect() {
            connection.showError()
        }
    }

    /// Hook status changed: refresh the open menu's banner.
    func hooksChanged() {
        if menuIsOpen { rebuildMenu() }
    }

    @objc private func toggleMute(_ sender: NSMenuItem) {
        let muted = !UserDefaults.standard.bool(forKey: PrefKey.muteNotifications)
        UserDefaults.standard.set(muted, forKey: PrefKey.muteNotifications)
        sender.state = muted ? .on : .off
    }

    @objc private func openPreferences(_ sender: NSMenuItem) {
        onOpenPreferences?()
    }

    // MARK: - Rows

    /// APP / CLI from the hook's entrypoint; for older records, the desktop app's own session
    /// files, then the terminal the hook saw.
    private func surface(of session: Session) -> SessionSurface? {
        if let s = session.surface { return s }
        if isDesktopSession?(session) == true { return .app }
        if let tp = session.termProgram, !tp.isEmpty { return .cli }
        return nil
    }

    /// Row views draw their own highlight; tell them which one is under the mouse/keyboard.
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        for row in rowItems { row.view.isHighlighted = row.item === item }
    }
}
