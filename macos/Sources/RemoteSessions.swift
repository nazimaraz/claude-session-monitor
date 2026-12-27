// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// A Claude Code session on another computer, as the Claude desktop app lists it. Remote
/// Control reports these to claude.ai; no hook of theirs runs on this Mac.
struct RemoteSession: Equatable {
    let id: String
    let title: String
    let state: SessionState
    /// Claude ended its turn with a question or a problem only the user can settle.
    let needsInput: Bool
    /// Something happened since the user last opened it, on any device.
    let unread: Bool
    let updatedAt: Date
    let model: String

    /// nil when a field is missing or odd, or the session isn't connected.
    init?(_ item: NSDictionary) {
        guard let id = item["id"] as? String, Self.url(for: id) != nil,
              item["environment_kind"] as? String == "bridge",       // Remote Control, not a cloud session
              item["connection_status"] as? String == "connected",
              let status = item["worker_status"] as? String ?? item["session_status"] as? String,
              let updated = (item["updated_at"] as? String).flatMap(ISODate.parse) else { return nil }
        self.id = id
        title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Remote session"
        unread = item["unread"] as? Bool ?? false
        needsInput = status == "requires_action" || item["status_bucket"] as? String == "blocked"
        updatedAt = updated
        model = (item["session_context"] as? NSDictionary)?["model"] as? String ?? ""
        switch status {
        case "running": state = .working
        case "requires_action": state = .waiting
        // A question stays open until it is answered. Once read, it no longer calls for attention.
        default: state = needsInput && unread ? .waiting : .idle
        }
    }

    /// The session's page on claude.ai, or nil if `id` isn't a remote session's.
    static func url(for id: String) -> URL? {
        guard id.range(of: "^session_[A-Za-z0-9]{8,64}$", options: .regularExpression) != nil else { return nil }
        return URL(string: "https://claude.ai/code/\(id)")
    }

    /// The part `session_…` and `cse_…`, two spellings of one id, share.
    static func bareId(_ id: String) -> String {
        id.split(separator: "_", maxSplits: 1).last.map(String.init) ?? id
    }
}

/// The session list in the Claude app's saved page data, and when the app fetched it.
struct RemoteSessionList: Equatable {
    var fetchedAt: Date
    var sessions: [RemoteSession]

    /// Only the session list is taken from the page data; the rest is dropped.
    init?(pageData: NSDictionary) {
        guard let queries = (pageData["clientState"] as? NSDictionary)?["queries"] as? [NSDictionary] else { return nil }
        let lists = queries.compactMap { query -> (at: Double, items: [NSDictionary])? in
            guard (query["queryKey"] as? [Any])?.first as? String == "sessions_api_list_sessions",
                  let state = query["state"] as? NSDictionary,
                  let at = (state["dataUpdatedAt"] as? NSNumber)?.doubleValue, at > 0,
                  let pages = (state["data"] as? NSDictionary)?["pages"] as? [NSDictionary] else { return nil }
            return (at, pages.flatMap { $0["data"] as? [NSDictionary] ?? [] })
        }
        guard let newest = lists.max(by: { $0.at < $1.at }) else { return nil }
        fetchedAt = Date(timeIntervalSince1970: newest.at / 1000)
        sessions = newest.items.compactMap(RemoteSession.init)
    }
}

/// Keeps the remote sessions up to date: looks at the Claude app's saved page data every 5 s
/// (the app writes it about every 13 s while it is in use).
final class RemoteSessionStore {
    enum Status: Equatable {
        /// Turned off, or the Claude app has saved no list.
        case none
        case live(fetchedAt: Date)
        /// There were sessions, but the list is too old to trust: the Claude app is closed or
        /// hasn't refreshed it.
        case outdated
    }

    private(set) var status = Status.none
    private(set) var sessions: [Session] = []
    /// Called on the main queue when either changed.
    var onChange: (() -> Void)?

    /// Older lists are hidden: the sessions may have done anything since.
    static let maxAge: TimeInterval = 15 * 60

    private let cache = ClaudeAppCache()
    private let queue = DispatchQueue(label: "csm.remote-sessions", qos: .utility)
    private var timer: Timer?
    private var defaultsObserver: NSObjectProtocol?
    private var isReading = false
    private var known: [String: (remote: RemoteSession, since: Date)] = [:]

    func start() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.applyPreference() }
        applyPreference()
    }

    func stop() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        timer?.invalidate()
        timer = nil
    }

    private func applyPreference() {
        let on = UserDefaults.standard.bool(forKey: PrefKey.showRemoteSessions)
        if on, timer == nil {
            let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.poll() }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
            poll()
        } else if !on, timer != nil {
            timer?.invalidate()
            timer = nil
            show(nil)
        }
    }

    private func poll() {
        guard !isReading else { return }
        isReading = true
        queue.async { [weak self] in
            guard let self else { return }
            let list = self.cache.read().flatMap(RemoteSessionList.init(pageData:))
            DispatchQueue.main.async {
                self.isReading = false
                if self.timer != nil { self.show(list) }
            }
        }
    }

    private func show(_ list: RemoteSessionList?) {
        let next: (Status, [Session])
        if let list, Self.isCurrent(list) {
            next = (.live(fetchedAt: list.fetchedAt), track(list))
        } else {
            known = [:]   // what changes meanwhile is old news: don't notify about it later
            next = (list?.sessions.isEmpty == false ? .outdated : .none, [])
        }
        guard next.0 != status || next.1 != sessions else { return }
        (status, sessions) = next
        onChange?()
    }

    private static func isCurrent(_ list: RemoteSessionList) -> Bool {
        guard Date().timeIntervalSince(list.fetchedAt) < maxAge else { return false }
        return ProcessInfo.processInfo.environment["CSM_CLAUDE_CACHE_DIR"] != nil   // test data
            || !NSRunningApplication.runningApplications(withBundleIdentifier: "com.anthropic.claudefordesktop").isEmpty
    }

    /// The list as sessions for the menu. `updated_at` is when the state changed, except that it
    /// can still be the previous change's for a few seconds: then the time the app fetched the
    /// list is closer.
    private func track(_ list: RemoteSessionList) -> [Session] {
        var next: [String: (remote: RemoteSession, since: Date)] = [:]
        for remote in list.sessions {
            var since = remote.updatedAt
            if let old = known[remote.id], old.remote.updatedAt == remote.updatedAt {
                since = old.remote.state == remote.state ? old.since : list.fetchedAt
            }
            next[remote.id] = (remote, since)
        }
        known = next
        return next.values.map { Session(remote: $0.remote, since: $0.since) }.sorted { $0.sessionId < $1.sessionId }
    }
}

extension Session {
    init(remote: RemoteSession, since: Date) {
        self.init(sessionId: remote.id, cwd: "", state: remote.state, stateSince: ISODate.string(from: since))
        self.remote = remote
    }
}
