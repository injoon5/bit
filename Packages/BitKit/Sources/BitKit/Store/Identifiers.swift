import Foundation
import CryptoKit
import Synchronization

/// Page ids (PLAN §2): UUIDv7 for normal pages, UUIDv5 for daily notes.
public enum PageID {

    /// A time-ordered UUIDv7, lowercase.
    public static func make(now: Date = Date()) -> String {
        let ms = UInt64(now.timeIntervalSince1970 * 1000)
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<6 { bytes[i] = UInt8((ms >> (8 * (5 - i))) & 0xFF) }
        if let seeded = testBytes {
            for i in 6..<16 { bytes[i] = seeded.next() }
        } else {
            var rng = SystemRandomNumberGenerator()
            for i in 6..<16 { bytes[i] = UInt8.random(in: 0...255, using: &rng) }
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x70
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return format(bytes)
    }

    /// Tests: the random part of new ids from a seeded source, so a seeded run repeats exactly.
    @TaskLocal static var testBytes: SeededBytes?

    final class SeededBytes: Sendable {
        private let state: Mutex<UInt64>
        init(seed: UInt64) { state = Mutex(seed) }
        func next() -> UInt8 {
            state.withLock { s in
                s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return UInt8(truncatingIfNeeded: s >> 33)
            }
        }
    }

    /// The daily note's id for `date` (`2026-11-29`): the same on every
    /// device, so two offline devices creating "today" make the same page.
    public static func daily(_ date: String) -> String {
        uuid5(namespace: dailyNamespace, name: "daily-\(date)")
    }

    /// The template page's id (also deterministic: one template per vault).
    public static let dailyTemplate = uuid5(namespace: dailyNamespace, name: "daily-template")

    /// A collection's row template (M6-4): derived from the collection's id,
    /// so two devices that make it make the same page.
    public static func rowTemplate(_ collectionId: String) -> String {
        uuid5(namespace: dailyNamespace, name: "row-template-\(collectionId)")
    }

    /// The uid of a merge's losing version (M9): the same on every device that keeps it.
    static func syncRevision(pageId: String, body: String) -> String {
        uuid5(namespace: dailyNamespace, name: "sync-revision\n\(pageId)\n\(body)")
    }

    private static let dailyNamespace: [UInt8] = [
        0x6b, 0x69, 0x74, 0x2e, 0x62, 0x69, 0x74, 0x2d, 0x9d, 0x61, 0x69, 0x6c, 0x79, 0x2d, 0x6e, 0x73,
    ]

    static func uuid5(namespace: [UInt8], name: String) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: namespace)
        hasher.update(data: Data(name.utf8))
        var bytes = Array(hasher.finalize().prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return format(bytes)
    }

    private static func format(_ b: [UInt8]) -> String {
        let hex = b.map { String(format: "%02x", $0) }.joined()
        let c = Array(hex)
        return String(c[0..<8]) + "-" + String(c[8..<12]) + "-" + String(c[12..<16]) + "-"
            + String(c[16..<20]) + "-" + String(c[20..<32])
    }
}

/// Fractional indexing for sibling order (PLAN §2 `sortKey`). Keys are base-62
/// strings that sort with plain byte comparison (Swift, SQLite, the server),
/// and there is always room between two keys, so a move writes one row.
public enum FractionalIndex {
    static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

    /// A key strictly between `a` and `b` (`nil` = open end). Requires `a < b`.
    public static func between(_ a: String?, _ b: String?) -> String {
        if let a, let b { precondition(a < b, "FractionalIndex.between: \(a) !< \(b)") }
        return midpoint(Array(a ?? ""), b.map(Array.init))
    }

    /// `n` increasing keys after `a` (for appending several siblings).
    public static func sequence(after a: String?, count n: Int) -> [String] {
        var keys: [String] = []
        var last = a
        for _ in 0..<n { let k = between(last, nil); keys.append(k); last = k }
        return keys
    }

    private static func index(_ c: Character) -> Int { digits.firstIndex(of: c)! }

    private static func midpoint(_ a: [Character], _ b: [Character]?) -> String {
        if let b {
            // Shared prefix (with a padded by "0").
            var n = 0
            while n < b.count, (n < a.count ? a[n] : "0") == b[n] { n += 1 }
            if n > 0 {
                return String(b[0..<n]) + midpoint(Array(a.dropFirst(min(n, a.count))), Array(b.dropFirst(n)))
            }
        }
        let da = a.isEmpty ? 0 : index(a[0])
        let db = b.map { $0.isEmpty ? digits.count : index($0[0]) } ?? digits.count
        if db - da > 1 {
            return String(digits[(da + db) / 2])
        }
        if let b, b.count > 1 { return String(b[0]) }
        return String(digits[da]) + midpoint(Array(a.dropFirst()), nil)
    }
}
