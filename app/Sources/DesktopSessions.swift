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
/// These are internal, undocumented files: if their format changes, lookups simply fail
/// and the caller falls back to focusing the terminal.
final class DesktopSessions {
    struct Entry {
        let localId: String
        let title: String?
        let cliIds: Set<String>
        let isArchived: Bool
        let lastActivity: Double
        /// When the session was last opened in the app, or nil if the file doesn't say.
        let lastFocused: Date?
    }

    static let shared = DesktopSessions()

    private let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)
    private static let localIdPattern = try! NSRegularExpression(pattern: "^local_[A-Za-z0-9-]{1,64}$")

    /// path -> (modification date, parsed entry); files are only re-parsed when they change
    private var cache: [String: (mtime: Date, entry: Entry?)] = [:]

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

    private static func parse(_ file: URL) -> Entry? {
        guard let data = try? Data(contentsOf: file),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let localId = obj["sessionId"] as? String,
              localIdPattern.firstMatch(in: localId, range: NSRange(localId.startIndex..., in: localId)) != nil
        else { return nil }
        let cliIds = Set(["cliSessionId", "lastAssistantCliSessionId"].compactMap { obj[$0] as? String })
        guard !cliIds.isEmpty else { return nil }
        let title = (obj["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return Entry(localId: localId, title: title, cliIds: cliIds,
                     isArchived: obj["isArchived"] as? Bool ?? false,
                     lastActivity: (obj["lastActivityAt"] as? NSNumber)?.doubleValue ?? 0,
                     lastFocused: (obj["lastFocusedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) })
    }
}
