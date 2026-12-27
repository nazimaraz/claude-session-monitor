// Claude Session Monitor — unofficial. Not affiliated with Anthropic.
import Foundation

/// Reads the page data the Claude desktop app saves on this Mac, which includes the list of
/// Remote Control sessions (see RemoteSessions.swift).
///
/// The app is a web page, so this is Chromium's storage: an IndexedDB database in
/// ~/Library/Application Support/Claude/IndexedDB/https_claude.ai_0.indexeddb.leveldb, holding
/// one value under the key `react-query-cache`. From the outside in:
///   - LevelDB: `.ldb` tables, never changed once written, and a `.log` with the newest writes;
///   - IndexedDB keys: database, store and index number, then the key as UTF-16;
///   - values are Snappy-compressed; those over 64 KB are in a file in `….indexeddb.blob`;
///   - V8's structured-clone format.
/// All of it is internal and undocumented. Anything unexpected makes `read` return nil, and the
/// app then shows no remote sessions. The files are only read: no lock is taken, nothing is
/// written, and no login data is touched (that is in other files).
///
/// Not thread-safe: use one instance from one queue.
final class ClaudeAppCache {
    private let database: URL
    private let blobs: URL

    /// The newest entries of each table file. Tables don't change, so each is read once.
    private var tables: [String: (size: Int, entries: Entries)] = [:]
    private var log: (stamp: String, entries: Entries)?
    private var last: (sequence: UInt64, value: NSDictionary?)?

    static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["CSM_CLAUDE_CACHE_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude/IndexedDB", isDirectory: true)
    }

    init(directory: URL = ClaudeAppCache.defaultDirectory) {
        database = directory.appendingPathComponent("https_claude.ai_0.indexeddb.leveldb", isDirectory: true)
        blobs = directory.appendingPathComponent("https_claude.ai_0.indexeddb.blob", isDirectory: true)
    }

    /// The saved page data, or nil if there is none or it can't be read.
    func read() -> NSDictionary? {
        var newest = Entries()
        for entries in scan() { newest.merge(entries) }
        guard let record = newest.values.max(by: { $0.value.sequence < $1.value.sequence }) else {
            last = nil
            return nil
        }
        if let last, last.sequence == record.value.sequence { return last.value }
        let value = record.value.bytes.flatMap { bytes in
            try? decode(bytes, blob: newest.blobs[record.key]?.bytes, store: record.key)
        }
        last = (record.value.sequence, value)
        return value
    }

    // MARK: - Database files

    /// The database and object store a key belongs to.
    private struct Store: Hashable { let database: Int, store: Int }

    /// One write of the key: `bytes` is nil when it was deleted.
    private struct Write { let sequence: UInt64, bytes: [UInt8]? }

    private struct Entries {
        var values: [Store: Write] = [:]
        /// Where a value is when it is in a file of its own.
        var blobs: [Store: Write] = [:]

        mutating func add(_ write: Write, to path: WritableKeyPath<Entries, [Store: Write]>, _ store: Store) {
            if let known = self[keyPath: path][store], known.sequence >= write.sequence { return }
            self[keyPath: path][store] = write
        }

        mutating func merge(_ other: Entries) {
            for (store, write) in other.values { add(write, to: \.values, store) }
            for (store, write) in other.blobs { add(write, to: \.blobs, store) }
        }
    }

    private func scan() -> [Entries] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: database, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        var found: [Entries] = []
        var seen = Set<String>()
        for file in files {
            let name = file.lastPathComponent
            guard file.pathExtension == "ldb" || file.pathExtension == "log",
                  let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let size = attributes[.size] as? Int, size > 0 else { continue }
            if file.pathExtension == "ldb" {
                seen.insert(name)
                if let known = tables[name], known.size == size { found.append(known.entries); continue }
                guard let bytes = Self.contents(of: file) else { continue }
                let entries = Self.entries { visit in try LevelDB.table(bytes, visit) }
                tables[name] = (size, entries)
                found.append(entries)
            } else {
                let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                let stamp = "\(name) \(size) \(modified)"
                if let log, log.stamp == stamp { found.append(log.entries); continue }
                guard let bytes = Self.contents(of: file) else { continue }
                let entries = Self.entries { visit in try LevelDB.log(bytes, visit) }
                log = (stamp, entries)
                found.append(entries)
            }
        }
        tables = tables.filter { seen.contains($0.key) }
        return found
    }

    private static func contents(of file: URL) -> [UInt8]? {
        (try? Data(contentsOf: file)).map { [UInt8]($0) }
    }

    /// The newest writes of our key. A damaged or half-written file gives what came before.
    private static func entries(_ source: (LevelDB.Visitor) throws -> Void) -> Entries {
        var entries = Entries()
        try? source { key, sequence, value in
            guard let (store, index) = parse(key) else { return }
            let write = Write(sequence: sequence, bytes: value.map { [UInt8]($0) })
            switch index {
            case 1: entries.add(write, to: \.values, store)
            case 3: entries.add(write, to: \.blobs, store)
            default: break
            }
        }
        return entries
    }

    /// A string key: its type (1), its length, then UTF-16BE.
    private static let keyBytes: [UInt8] = {
        let name = "react-query-cache"
        return [1, UInt8(name.utf16.count)] + name.utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }
    }()

    /// The store and index number of an IndexedDB key, if it is ours. The first byte holds the
    /// sizes of the three numbers that follow it.
    private static func parse(_ key: ArraySlice<UInt8>) -> (Store, index: Int)? {
        guard key.count > keyBytes.count, let sizes = key.first, key.suffix(keyBytes.count) == keyBytes[...] else { return nil }
        let lengths = [Int(sizes >> 5) + 1, Int((sizes >> 2) & 7) + 1, Int(sizes & 3) + 1]
        guard key.count == 1 + lengths.reduce(0, +) + keyBytes.count else { return nil }
        var position = key.startIndex + 1
        let numbers = lengths.map { length -> Int in
            defer { position += length }
            return key[position..<position + length].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        return (Store(database: numbers[0], store: numbers[1]), numbers[2])
    }

    // MARK: - Values

    /// After the value's version number: `FF 11 02` and Snappy data, `FF 11 01` when the value
    /// is in a blob file, else the value itself.
    private func decode(_ bytes: [UInt8], blob: [UInt8]?, store: Store) throws -> NSDictionary? {
        var reader = ByteReader(bytes)
        _ = try reader.varint()
        var value = Array(bytes[reader.position...])
        if value.starts(with: [0xFF, 0x11, 0x01]) {
            guard let blob else { throw CacheError.unexpected }
            var entry = ByteReader(blob)
            guard try entry.byte() == 0 else { throw CacheError.unexpected }   // 0: a blob, not a file
            let number = try entry.varint()
            let file = blobs.appendingPathComponent(String(format: "%x/%02x/%x", store.database, (number >> 8) & 0xFF, number))
            value = [UInt8](try Data(contentsOf: file))
        }
        if value.starts(with: [0xFF, 0x11, 0x02]) { value = try Snappy.decompress(value[3...]) }
        var parser = V8Parser(value)
        return try parser.parse() as? NSDictionary
    }
}

enum CacheError: Error { case truncated, unexpected }

/// Bounds-checked reads: these files may be damaged or half-written.
struct ByteReader {
    let bytes: ArraySlice<UInt8>
    var position: Int

    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes; position = bytes.startIndex }
    init(_ bytes: [UInt8]) { self.init(bytes[...]) }

    var isAtEnd: Bool { position >= bytes.endIndex }

    mutating func byte() throws -> UInt8 {
        guard position < bytes.endIndex else { throw CacheError.truncated }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= bytes.endIndex - position else { throw CacheError.truncated }
        defer { position += count }
        return bytes[position..<position + count]
    }

    mutating func varint() throws -> Int {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while true {
            let b = try byte()
            guard shift < 63 else { throw CacheError.unexpected }
            result |= UInt64(b & 0x7F) << shift
            if b < 0x80 { break }
            shift += 7
        }
        guard result <= UInt64(Int.max) else { throw CacheError.unexpected }
        return Int(result)
    }

    /// A little-endian number of up to 8 bytes.
    mutating func number(_ size: Int) throws -> UInt64 {
        try take(size).reversed().reduce(0) { ($0 << 8) | UInt64($1) }
    }
}

/// The two LevelDB file formats, as far as listing their entries goes. Checksums aren't checked.
enum LevelDB {
    /// A nil value is a deletion.
    typealias Visitor = (_ key: ArraySlice<UInt8>, _ sequence: UInt64, _ value: ArraySlice<UInt8>?) -> Void

    /// A table: blocks of sorted entries, an index block that points to them, and a footer.
    static func table(_ file: [UInt8], _ visit: Visitor) throws {
        guard file.count >= 48 else { throw CacheError.truncated }
        var footer = ByteReader(file[(file.count - 48)...])
        _ = try footer.varint(); _ = try footer.varint()   // the metaindex block
        let index = try block(file, offset: footer.varint(), size: footer.varint())
        try entries(of: index) { _, handle in
            var reader = ByteReader(handle)
            let data = try block(file, offset: reader.varint(), size: reader.varint())
            try entries(of: data) { key, value in
                guard key.count >= 8 else { throw CacheError.unexpected }
                var trailer = ByteReader(key.suffix(8))
                let packed = try trailer.number(8)   // sequence number and type
                visit(key.dropLast(8), packed >> 8, packed & 0xFF == 1 ? value : nil)
            }
        }
    }

    private static func block(_ file: [UInt8], offset: Int, size: Int) throws -> [UInt8] {
        guard offset <= file.count, size < file.count - offset else { throw CacheError.truncated }
        let data = file[offset..<offset + size]
        switch file[offset + size] {
        case 0: return Array(data)
        case 1: return try Snappy.decompress(data)
        default: throw CacheError.unexpected
        }
    }

    /// Each key leaves out the start it shares with the one before.
    private static func entries(of block: [UInt8], _ body: (ArraySlice<UInt8>, ArraySlice<UInt8>) throws -> Void) throws {
        guard block.count >= 4 else { throw CacheError.truncated }
        var tail = ByteReader(block[(block.count - 4)...])
        let restarts = Int(try tail.number(4))
        let end = block.count - 4 - 4 * restarts
        guard end >= 0 else { throw CacheError.unexpected }
        var reader = ByteReader(block[..<end])
        var key: [UInt8] = []
        while !reader.isAtEnd {
            let (shared, added, length) = (try reader.varint(), try reader.varint(), try reader.varint())
            guard shared <= key.count else { throw CacheError.unexpected }
            key.removeSubrange(shared...)
            key += try reader.take(added)
            try body(key[...], reader.take(length))
        }
    }

    /// The log: 32 KB blocks of records, each a batch of writes that may span several blocks.
    static func log(_ file: [UInt8], _ visit: Visitor) throws {
        var batch: [UInt8] = []
        for start in stride(from: 0, to: file.count, by: 32_768) {
            var reader = ByteReader(file[start..<min(start + 32_768, file.count)])
            while reader.bytes.endIndex - reader.position >= 7 {
                _ = try reader.take(4)   // checksum
                let length = Int(try reader.number(2))
                let kind = try reader.byte()
                if kind == 0 { break }   // padding
                let part = try reader.take(length)
                // 1: whole, 2: first part, 3: middle, 4: last
                if kind <= 2 { batch = Array(part) } else { batch += part }
                if kind == 1 || kind == 4 { try writes(in: batch, visit) }
            }
        }
    }

    private static func writes(in batch: [UInt8], _ visit: Visitor) throws {
        var reader = ByteReader(batch)
        var sequence = try reader.number(8)
        _ = try reader.number(4)   // count
        while !reader.isAtEnd {
            let kind = try reader.byte()
            let key = try reader.take(reader.varint())
            visit(key, sequence, kind == 1 ? try reader.take(reader.varint()) : nil)
            sequence += 1
        }
    }
}

enum Snappy {
    private static let limit = 64 << 20

    static func decompress(_ data: ArraySlice<UInt8>) throws -> [UInt8] {
        var reader = ByteReader(data)
        let size = try reader.varint()
        guard size <= limit else { throw CacheError.unexpected }
        var out: [UInt8] = []
        out.reserveCapacity(size)
        while out.count < size {
            let tag = Int(try reader.byte())
            var length = (tag >> 2) + 1
            let offset: Int
            switch tag & 3 {
            case 0:   // these bytes follow as they are
                if length > 60 { length = Int(try reader.number(length - 60)) + 1 }
                out += try reader.take(length)
                continue
            case 1:
                length = ((tag >> 2) & 7) + 4
                offset = (tag >> 5) << 8 | Int(try reader.byte())
            case 2: offset = Int(try reader.number(2))
            default: offset = Int(try reader.number(4))
            }
            // repeat what came `offset` bytes ago; the two may overlap
            guard offset > 0, offset <= out.count, length <= size - out.count else { throw CacheError.unexpected }
            for _ in 0..<length { out.append(out[out.count - offset]) }
        }
        return out
    }
}

/// V8's structured-clone format, for the kinds of values JSON-like data has: objects become
/// `NSMutableDictionary`, arrays `NSMutableArray`, null and undefined `NSNull`.
struct V8Parser {
    private var reader: ByteReader
    /// Objects in the order they start: later ones refer back to them by number.
    private var objects: [Any] = []
    private var depth = 0

    init(_ bytes: [UInt8]) { reader = ByteReader(bytes) }

    mutating func parse() throws -> Any {
        // Chromium's header (FF, version, and from version 21 FE with 12 bytes), then V8's
        while !reader.isAtEnd, reader.bytes[reader.position] == 0xFF {
            _ = try reader.byte()
            _ = try reader.varint()
            if !reader.isAtEnd, reader.bytes[reader.position] == 0xFE { _ = try reader.take(13) }
        }
        return try value()
    }

    private mutating func tag() throws -> Character {
        var b = try reader.byte()
        while b == 0 { b = try reader.byte() }   // alignment
        return Character(UnicodeScalar(b))
    }

    private mutating func value() throws -> Any { try value(tag()) }

    private mutating func value(_ tag: Character) throws -> Any {
        depth += 1
        defer { depth -= 1 }
        guard depth < 200 else { throw CacheError.unexpected }
        switch tag {
        case "_", "0", "-": return NSNull()   // undefined, null, a hole in an array
        case "T": return true
        case "F": return false
        case "I":
            let n = try reader.varint()
            return (n >> 1) ^ -(n & 1)
        case "U": return try reader.varint()
        case "N": return try double()
        case "Z":
            _ = try reader.take(reader.varint() >> 1)
            return NSNull()   // a BigInt: not needed
        case "\"", "c", "S": return try string(tag)
        case "D", "n": return add(try double())
        case "y", "x": return add(tag == "y")
        case "s": return add(try value())
        case "^":
            let id = try reader.varint()
            guard id < objects.count else { throw CacheError.unexpected }
            return objects[id]
        case "o":
            let object = NSMutableDictionary()
            objects.append(object)
            try properties(until: "{") { object[$0] = $1 }
            _ = try reader.varint()
            return object
        case "A":
            let array = NSMutableArray()
            objects.append(array)
            for _ in 0..<(try reader.varint()) { array.add(try value()) }
            try properties(until: "$") { _, _ in }
            _ = try reader.varint(); _ = try reader.varint()
            return array
        case "a":   // an array with holes: only its values matter here
            let array = NSMutableArray()
            objects.append(array)
            _ = try reader.varint()
            try properties(until: "@") { array.add($1) }
            _ = try reader.varint(); _ = try reader.varint()
            return array
        case ";":   // a Map
            let object = NSMutableDictionary()
            objects.append(object)
            try properties(until: ":") { object[$0] = $1 }
            _ = try reader.varint()
            return object
        case "'":   // a Set
            let array = NSMutableArray()
            objects.append(array)
            var next = try self.tag()
            while next != "," { array.add(try value(next)); next = try self.tag() }
            _ = try reader.varint()
            return array
        default: throw CacheError.unexpected
        }
    }

    private mutating func add(_ value: Any) -> Any {
        objects.append(value)
        return value
    }

    private mutating func properties(until end: Character, _ body: (String, Any) -> Void) throws {
        var next = try tag()
        while next != end {
            let key = try value(next)
            body(key as? String ?? "\(key)", try value())
            next = try tag()
        }
    }

    private mutating func double() throws -> Double { Double(bitPattern: try reader.number(8)) }

    private mutating func string(_ tag: Character) throws -> String {
        let bytes = try reader.take(reader.varint())
        let encoding: String.Encoding = tag == "\"" ? .isoLatin1 : tag == "c" ? .utf16LittleEndian : .utf8
        guard let string = String(bytes: bytes, encoding: encoding) else { throw CacheError.unexpected }
        return string
    }
}
