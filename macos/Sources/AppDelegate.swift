// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: SessionStore?
    private var remoteStore: RemoteSessionStore?
    /// Every session shown, on this Mac and remote, by id.
    private var shown: [String: Session] = [:]
    private var status: StatusController?
    private var notifier: Notifier?
    private var preferences: PreferencesWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // single instance
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .contains(where: { $0.processIdentifier != getpid() }) {
            csmLog("already running, exiting")
            NSApp.terminate(nil)
            return
        }

        PrefKey.registerDefaults()

        let store = SessionStore(directory: SessionStore.defaultDirectory)
        let status = StatusController()
        let notifier = Notifier()
        let preferences = PreferencesWindowController(dataDirectory: store.directory) { [weak self] in
            self?.sendTestNotification()
        }

        if Bundle.main.bundleIdentifier != nil {
            notifier.setUp()
        } else {
            csmLog("not running from an .app bundle; notifications disabled")
        }
        notifier.onClick = { sessionId, pid in Self.openSession(id: sessionId, pid: pid) }

        status.onSelectSession = { session in Self.openSession(id: session.sessionId, pid: session.pid) }
        store.displayName = Self.displayName
        status.nameProvider = Self.displayName
        status.titleProvider = { session in DesktopSessions.shared.entry(forCliSessionId: session.sessionId)?.title }
        status.isDesktopSession = { session in DesktopSessions.shared.entry(forCliSessionId: session.sessionId) != nil }
        status.onOpenPreferences = { [weak preferences] in preferences?.show() }

        let remoteStore = RemoteSessionStore()
        store.onChange = { [weak self] _, _ in self?.sessionsChanged() }
        remoteStore.onChange = { [weak self] in self?.sessionsChanged() }

        self.store = store
        self.remoteStore = remoteStore
        self.status = status
        self.notifier = notifier
        self.preferences = preferences
        store.start()
        remoteStore.start()
        csmLog("watching \(store.directory.path)")

        HookConnection.shared.onChange = { [weak status] in status?.hooksChanged() }
        // after the menu bar item is up, so an alert at first launch has the app behind it
        DispatchQueue.main.async {
            // the hooks will point at this copy, so it has to be in a permanent place first
            if AppPlacement.isTemporary { AppPlacement.offerMove(); return }
            HookConnection.shared.setUpAtLaunch()
        }
        _ = DesktopSessions.shared.entry(forCliSessionId: "") // warm the desktop-session index
    }

    func applicationWillTerminate(_ notification: Notification) {
        store?.onChange = nil
        store?.stop()
        remoteStore?.onChange = nil
        remoteStore?.stop()
        status?.tearDown()
        notifier?.tearDown()
        preferences?.close()
        store = nil; remoteStore = nil; status = nil; notifier = nil; preferences = nil
    }

    /// Sessions on this Mac or remote ones changed: show them all, and notify about those that
    /// finished or need input. A session that wasn't known before has no transition.
    private func sessionsChanged() {
        guard let store, let remoteStore else { return }
        let old = shown
        shown = Dictionary(uniqueKeysWithValues: store.sessions.map { ($0.sessionId, $0) })
        // a session on this Mac with Remote Control on is in both lists
        let here = Set(store.sessions.flatMap { session in
            (session.bridgeSessionId.map { [$0] } ?? [])
                + (DesktopSessions.shared.entry(forCliSessionId: session.sessionId)?.bridgeIds ?? [])
        }.map(RemoteSession.bareId))
        for session in remoteStore.sessions where !here.contains(RemoteSession.bareId(session.sessionId)) {
            shown[session.sessionId] = session
        }
        status?.update(sessions: SessionStore.sorted(shown.values, name: Self.displayName), old: old,
                       remote: remoteStore.status)
        handleTransitions(old: old, new: shown)
    }

    /// The desktop app environment the session was started from, else the project folder's name.
    static func displayName(of session: Session) -> String {
        if session.remote != nil { return session.project }
        return DesktopSessions.shared.environmentName(forCliSessionId: session.sessionId) ?? session.project
    }

    /// Desktop-app sessions open in Claude at that exact session; anything else
    /// (CLI in a terminal) brings its terminal to the front. Remote ones open on claude.ai.
    static func openSession(id: String?, pid: pid_t?) {
        if let id, let url = RemoteSession.url(for: id) { NSWorkspace.shared.open(url); return }
        if let id, DesktopSessions.shared.open(cliSessionId: id) { return }
        if let pid { TerminalFocus.focus(pid: pid) }
    }

    // MARK: - Notifications

    private func handleTransitions(old: [String: Session], new: [String: Session]) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: PrefKey.muteNotifications) else { return }

        for (id, session) in new {
            guard let previous = old[id], previous.state != session.state else { continue }

            if session.state == .waiting {
                notify(session, title: "\(Self.displayName(of: session)): needs your input",
                       body: session.remote != nil ? Self.remoteBody
                           : session.message?.isEmpty == false ? session.message! : Session.readable(session.lastPrompt ?? ""))
            } else if previous.state == .working && session.state == .idle && !session.interrupted {
                let start = session.turnStartedDate ?? previous.stateSinceDate
                let duration = session.stateSinceDate.timeIntervalSince(start)
                guard duration >= Double(defaults.integer(forKey: PrefKey.minWorkingSeconds)) else { continue }
                notify(session, title: "\(Self.displayName(of: session)): finished in \(DurationFormat.short(duration))",
                       body: session.remote != nil ? Self.remoteBody : Session.readable(session.lastPrompt ?? ""))
            }
        }
    }

    private static let remoteBody = "Remote Control session on another computer"

    private func notify(_ session: Session, title: String, body: String) {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: PrefKey.notifyOnlyWhenUnfocused), session.remote?.unread == false {
            csmLog("skip (open in the Claude app): \(title)")
            return
        }
        if defaults.bool(forKey: PrefKey.notifyOnlyWhenUnfocused),
           let pid = session.pid, TerminalFocus.isOwnerFrontmost(pid: pid) {
            csmLog("skip (terminal focused): \(title)")
            return
        }
        csmLog("notify: \(title)")
        notifier?.post(title: title, body: body, sound: defaults.bool(forKey: PrefKey.playSound),
                       sessionId: session.sessionId, pid: session.pid, identifier: "csm-\(session.sessionId)")
    }

    private func sendTestNotification() {
        notifier?.post(title: "demo-project: finished in 6m 12s",
                       body: "This is a test notification from Claude Session Monitor.",
                       sound: UserDefaults.standard.bool(forKey: PrefKey.playSound),
                       sessionId: nil, pid: nil, identifier: "csm-test")
    }
}
