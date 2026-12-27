// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Foundation

/// Watches the sessions directory with a kqueue vnode source and prunes records whose Claude
/// process is gone every 30 s. Two things no hook event reports are looked at every 3 s:
/// background commands ending, and the user interrupting a turn.
final class SessionStore {
    let directory: URL

    /// Live sessions, sorted waiting → working → idle.
    private(set) var sessions: [Session] = []

    /// Called on the main queue after every reload with the previous and current
    /// records keyed by session id.
    var onChange: ((_ old: [String: Session], _ new: [String: Session]) -> Void)?

    /// What a session is called, to sort ties by name.
    var displayName: (Session) -> String = { $0.project }

    private var source: DispatchSourceFileSystemObject?
    private var pruneTimer: Timer?
    private var recheckTimer: Timer?
    private let transcripts = TranscriptReader()
    private var pendingReload: DispatchWorkItem?
    private var pendingRearm: DispatchWorkItem?
    /// Live sessions as recorded, and as shown (see `derive`).
    private var records: [String: Session] = [:]
    private var byId: [String: Session] = [:]
    private var running = false

    init(directory: URL) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["CSM_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/claude-session-monitor/sessions", isDirectory: true)
    }

    func start() {
        guard !running else { return }
        running = true
        ensureDirectory()
        arm()
        reload(notify: false)
        prune()
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.prune() }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        pruneTimer = t
        let r = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.recheck() }
        r.tolerance = 0.5
        RunLoop.main.add(r, forMode: .common)
        recheckTimer = r
    }

    func stop() {
        running = false
        pendingReload?.cancel(); pendingReload = nil
        pendingRearm?.cancel(); pendingRearm = nil
        pruneTimer?.invalidate(); pruneTimer = nil
        recheckTimer?.invalidate(); recheckTimer = nil
        source?.cancel(); source = nil
    }

    deinit { stop() }

    // MARK: - Directory watching

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func arm() {
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else {
            csmLog("cannot watch \(directory.path) (errno \(errno)); retrying")
            scheduleRearm(after: 2)
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) {
                // the directory itself went away (e.g. cache cleared): watch the new one
                self.source?.cancel()
                self.source = nil
                self.scheduleRearm(after: 0.5)
            } else {
                self.scheduleReload()
            }
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    private func scheduleRearm(after delay: TimeInterval) {
        pendingRearm?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.running else { return }
            self.ensureDirectory()
            self.arm()
            self.reload(notify: true)
        }
        pendingRearm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Coalesce bursts (temp file + rename) into one reload.
    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload(notify: true) }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    // MARK: - Loading

    private func readRecords() -> [(url: URL, session: Session?)] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let decoder = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }.map { url in
            let session = (try? Data(contentsOf: url)).flatMap { try? decoder.decode(Session.self, from: $0) }
            return (url, session)
        }
    }

    func reload(notify: Bool = true) {
        guard running else { return }
        var next: [String: Session] = [:]
        for case let (_, session?) in readRecords() where Self.isAlive(session.pid) {
            next[session.sessionId] = session
        }
        records = next
        show(next.mapValues(derive), notify: notify)
    }

    /// The record as shown: an interrupted turn as idle, and the background tasks still running.
    private func derive(_ record: Session) -> Session {
        var session = record
        if session.state != .idle, let path = session.transcriptPath {
            session = session.withInterruption(at: transcripts.interruptedAt(path: path))
        }
        session.background = BackgroundTask.running(
            recorded: session.recordedTasks,
            live: TaskProcesses.liveIds(claudePid: session.pid ?? 0, sessionId: session.sessionId),
            idle: session.state == .idle)
        return session
    }

    private func recheck() {
        let next = records.mapValues(derive)
        if next != byId { show(next, notify: true) }
    }

    private func show(_ next: [String: Session], notify: Bool) {
        let previous = byId
        byId = next
        sessions = Self.sorted(next.values, name: displayName)
        // initial load: pass old == new so no transitions (and no notifications) are detected
        csmLog("reload: \(sessions.map { "\($0.project)=\($0.state.rawValue)" }.joined(separator: ", "))")
        onChange?(notify ? previous : next, next)
    }

    /// Waiting, then working, then idle; ties by name.
    static func sorted(_ sessions: some Sequence<Session>, name: (Session) -> String) -> [Session] {
        sessions.sorted { a, b in
            if a.state.sortRank != b.state.sortRank { return a.state.sortRank < b.state.sortRank }
            if a.stateSinceDate != b.stateSinceDate {
                // idle: most recent first (a session limit drops the oldest);
                // waiting / working: longest-running first
                return a.state == .idle ? a.stateSinceDate > b.stateSinceDate : a.stateSinceDate < b.stateSinceDate
            }
            return name(a).localizedCaseInsensitiveCompare(name(b)) == .orderedAscending
        }
    }

    /// SessionEnd doesn't fire when a terminal is closed, so drop records whose
    /// process no longer exists. Deleting triggers a reload via the monitor.
    func prune() {
        for (url, session) in readRecords() {
            if let session {
                if !Self.isAlive(session.pid) {
                    csmLog("prune: \(session.sessionId) (pid \(session.pid ?? 0) gone)")
                    try? FileManager.default.removeItem(at: url)
                }
            } else if let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate, mod.timeIntervalSinceNow < -86_400 {
                try? FileManager.default.removeItem(at: url) // unreadable and stale
            }
        }
    }

    static func isAlive(_ pid: Int32?) -> Bool {
        guard let pid, pid > 1 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}
