// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import AppKit

/// Maps Claude Code CLI session ids to sessions of the Claude desktop app (Code tab), so a
/// click can open that exact session with the app's `claude://code/continue?session=local_…`
/// deep link.
///
/// The desktop app keeps one metadata file per session at
/// ~/Library/Application Support/Claude/claude-code-sessions/<account>/<org>/local_<id>.json
/// with `sessionId` (local_…), `cliSessionId`, `title`, `isArchived`, `lastActivityAt` and
/// `lastFocusedAt` (ms since 1970: when the session was last opened in the app).
/// `startedFromEnvironmentId` is the environment picked for the session; the names are in
/// ~/Library/Application Support/Claude/ccd-session-presets.json. Without one, `envScopeId` is
/// `builtin_local`: "This computer".
/// These are internal, undocumented files: if their format changes, lookups simply fail
/// and the caller falls back to focusing the terminal and to the project folder's name.
final class DesktopSessions {
    struct Entry {
        let localId: String
        let title: String?
        let environmentId: String?
        let cliIds: Set<String>
        /// The session's ids in Remote Control, now or earlier (`session_…`).
        let bridgeIds: [String]
        let isArchived: Bool
        let lastActivity: Double
        /// When the session was last opened in the app, or nil if the file doesn't say.
        let lastFocused: Date?
    }

    static let shared = DesktopSessions()

    /// The desktop app's built-in environment, which its presets file doesn't name.
    static let thisComputer = (id: "builtin_local", name: "This computer")

    private static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    private let root = support.appendingPathComponent("claude-code-sessions", isDirectory: true)
    private let presets = support.appendingPathComponent("ccd-session-presets.json")
    private static let localIdPattern = try! NSRegularExpression(pattern: "^local_[A-Za-z0-9-]{1,64}$")

    /// path -> (modification date, parsed entry); files are only re-parsed when they change
    private var cache: [String: (mtime: Date, entry: Entry?)] = [:]
    /// environment id -> name, read again when the presets file changes
    private var environments: (mtime: Date?, names: [String: String]) = (nil, environmentNames(nil))
    private var lastRefresh: TimeInterval = 0

    /// The desktop session for a CLI session id, if the desktop app owns one.
    func entry(forCliSessionId id: String) -> Entry? {
        refresh()
        return cache.values.compactMap(\.entry)
            .filter { $0.cliIds.contains(id) }
            .sorted { a, b in
                if a.isArchived != b.isArchived { return !a.isArchived }
                return a.lastActivity > b.lastActivity
            }
            .first
    }

    /// The name of the environment the session was started from in the desktop app. nil: not a
    /// desktop session, only a folder picked, or the environment was deleted since.
    func environmentName(forCliSessionId id: String) -> String? {
        entry(forCliSessionId: id)?.environmentId.flatMap { environments.names[$0] }
    }

    /// The session the app shows now (or showed last): the one opened most recently.
    /// nil if no file records `lastFocusedAt`.
    func focusedEntry() -> Entry? {
        refresh()
        return cache.values.compactMap(\.entry)
            .filter { !$0.isArchived && $0.lastFocused != nil }
            .max { $0.lastFocused! < $1.lastFocused! }
    }

    /// Opens the session in the Claude desktop app. Returns false if there is none.
    @discardableResult
    func open(cliSessionId id: String) -> Bool {
        guard let entry = entry(forCliSessionId: id),
              let url = URL(string: "claude://code/continue?session=\(entry.localId)") else { return false }
        csmLog("opening desktop session \(entry.localId) for \(id)")
        return NSWorkspace.shared.open(url)
    }

    private func refresh() {
        // several lookups per menu row: scan the files at most once a second
        let now = ProcessInfo.processInfo.systemUptime
        guard lastRefresh == 0 || now - lastRefresh >= 1 else { return }
        lastRefresh = now
        refreshEnvironments()

        let fm = FileManager.default
        var seen = Set<String>()
        let level = { (url: URL) in
            (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        }
        for account in level(root) {
            for org in level(account) {
                for file in level(org) where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("local_") {
                    let path = file.path
                    seen.insert(path)
                    guard let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate else { continue }
                    if let cached = cache[path], cached.mtime == mtime { continue }
                    cache[path] = (mtime, Self.parse(file))
                }
            }
        }
        cache = cache.filter { seen.contains($0.key) }
    }

    private func refreshEnvironments() {
        let attributes = try? FileManager.default.attributesOfItem(atPath: presets.path)
        let mtime = attributes?[.modificationDate] as? Date
        guard mtime != environments.mtime else { return }
        let json = (try? Data(contentsOf: presets)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        environments = (mtime, Self.environmentNames(json))
    }

    /// Environment id -> name: the built-in one and those in the app's presets file
    /// (`byAccount.<account>.presets[]`). Anything unexpected is skipped.
    static func environmentNames(_ presets: Any?) -> [String: String] {
        var names = [thisComputer.id: thisComputer.name]
        for account in ((presets as? [String: Any])?["byAccount"] as? [String: Any] ?? [:]).values {
            for case let preset as [String: Any] in (account as? [String: Any])?["presets"] as? [Any] ?? [] {
                let name = (preset["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, let id = preset["id"] as? String { names[id] = name }
            }
        }
        return names
    }

    /// The environment a session is called after: the one it was started from, or "This computer"
    /// when no environment and no folder were picked (it then runs in a generated
    /// `…/scratch-workspaces/…/scratch-<date>-<hex>` folder, whose name says nothing). nil: the
    /// project folder's name is the better one.
    static func environmentId(_ file: [String: Any]) -> String? {
        if let id = file["startedFromEnvironmentId"] as? String { return id }
        let scratch = (file["cwd"] as? String ?? "").contains("/scratch-workspaces/")
        return scratch && file["envScopeId"] as? String == thisComputer.id ? thisComputer.id : nil
    }

    private static func parse(_ file: URL) -> Entry? {
        guard let data = try? Data(contentsOf: file),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let localId = obj["sessionId"] as? String,
              localIdPattern.firstMatch(in: localId, range: NSRange(localId.startIndex..., in: localId)) != nil
        else { return nil }
        let cliIds = Set(["cliSessionId", "lastAssistantCliSessionId"].compactMap { obj[$0] as? String })
        guard !cliIds.isEmpty else { return nil }
        let title = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Entry(localId: localId, title: title, environmentId: environmentId(obj), cliIds: cliIds,
                     bridgeIds: obj["bridgeSessionIds"] as? [String] ?? [],
                     isArchived: obj["isArchived"] as? Bool ?? false,
                     lastActivity: (obj["lastActivityAt"] as? NSNumber)?.doubleValue ?? 0,
                     lastFocused: (obj["lastFocusedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) })
    }
}
