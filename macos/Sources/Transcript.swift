// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Foundation

/// Finds turns the user interrupted (Esc, the stop button). Claude Code sends no hook event for
/// that, but writes `[Request interrupted by user]` as the last message of the transcript.
final class TranscriptReader {
    private static let tailBytes: UInt64 = 64 * 1024

    /// path -> (size and modification date, result); a transcript is read again only once it changed
    private var cache: [String: (size: UInt64, mtime: Date, interrupted: Date?)] = [:]

    /// When the user interrupted the session's turn, per its transcript; nil when not.
    func interruptedAt(path: String) -> Date? {
        guard path.hasPrefix("/"), path.hasSuffix(".jsonl"),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let mtime = attributes[.modificationDate] as? Date else { return nil }
        if let cached = cache[path], cached.size == size, cached.mtime == mtime { return cached.interrupted }
        let interrupted = Self.interruptedAt(tail: Self.tail(of: path, size: size))
        if cache.count > 100 { cache.removeAll() }
        cache[path] = (size, mtime, interrupted)
        return interrupted
    }

    private static func tail(of path: String, size: UInt64) -> Data {
        guard let file = FileHandle(forReadingAtPath: path) else { return Data() }
        defer { try? file.close() }
        if size > tailBytes { try? file.seek(toOffset: size - tailBytes) }
        return (try? file.read(upToCount: Int(tailBytes))) ?? Data()
    }

    /// From the end of a transcript (JSON lines; the first one may be cut): the time of the last
    /// message if it is the interruption marker. Subagent (sidechain) and meta entries are skipped.
    static func interruptedAt(tail: Data) -> Date? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let entry = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  let type = entry["type"] as? String, type == "user" || type == "assistant",
                  entry["isSidechain"] as? Bool != true, entry["isMeta"] as? Bool != true else { continue }
            guard type == "user", isInterruption((entry["message"] as? [String: Any])?["content"]) else { return nil }
            return (entry["timestamp"] as? String).flatMap(ISODate.parse)
        }
        return nil
    }

    private static func isInterruption(_ content: Any?) -> Bool {
        let texts: [String]
        if let text = content as? String {
            texts = [text]
        } else {
            texts = (content as? [[String: Any]] ?? [])
                .filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }
        }
        return texts.contains {
            $0.range(of: #"^\s*\[Request interrupted by user( for tool use)?\]"#, options: .regularExpression) != nil
        }
    }
}
