import Foundation
import CryptoKit
import Synchronization

/// Page ids: UUIDv7 for normal pages, UUIDv5 for daily notes.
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

    /// A collection's row template: derived from the collection's id,
    /// so two devices that make it make the same page.
    public static func rowTemplate(_ collectionId: String) -> String {
        uuid5(namespace: dailyNamespace, name: "row-template-\(collectionId)")
    }

    /// The uid of a merge's losing version: the same on every device that keeps it.
    static func syncRevision(pageId: String, body: String) -> String {
        uuid5(namespace: dailyNamespace, name: "sync-revision\n\(pageId)\n\(body)")
    }

    /// The uid of the body kept before an agent's edit: the same on every device that keeps it.
    static func agentRevision(pageId: String, body: String) -> String {
        uuid5(namespace: dailyNamespace, name: "agent-revision\n\(pageId)\n\(body)")
    }

    /// The uid of a trashed day's body kept when the day starts over (`Store.makeUnsavedDay`):
    /// the same on every device that keeps it.
    static func trashRevision(pageId: String, body: String) -> String {
        uuid5(namespace: dailyNamespace, name: "trash-revision\n\(pageId)\n\(body)")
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

/// Fractional indexing for sibling order (`sortKey`). Keys are base-62
/// strings that sort with plain byte comparison (Swift, SQLite, the server),
/// and there is always room between two keys, so a move writes one row.
///
/// Any string of these digits not ending in `0` is a key, and every key ever
/// made stays valid: old and new builds both read any key and make one
/// strictly between their bounds, so their keys interleave. Appends step a
/// key's digits after its leading `z`s (one digit with none, then two, three
/// and four as the run of `z`s grows), so a long list's keys grow with the
/// log of its length: 5,000 appends end at 5 characters (halving the room
/// left reached 834, perf audit). `Server/src/markdown.ts` is the same.
public enum FractionalIndex {
    static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz".utf8)
    private static let zero = digits[0], top = digits[digits.count - 1]

    /// A key strictly between `a` and `b` (`nil` = open end). Requires `a < b`.
    public static func between(_ a: String?, _ b: String?) -> String {
        guard let b else { return after(Array((a ?? "").utf8)) }
        if let a { precondition(a < b, "FractionalIndex.between: \(a) !< \(b)") }
        return midpoint(Array((a ?? "").utf8), Array(b.utf8))
    }

    /// `n` increasing keys after `a` (for appending several siblings).
    public static func sequence(after a: String?, count n: Int) -> [String] {
        var keys: [String] = []
        var last = a
        for _ in 0..<n { let k = between(last, nil); keys.append(k); last = k }
        return keys
    }

    private static let values: [Int] = {
        var t = [Int](repeating: -1, count: 256)
        for (i, d) in digits.enumerated() { t[Int(d)] = i }
        return t
    }()

    private static func value(_ c: UInt8) -> Int {
        let v = values[Int(c)]
        precondition(v >= 0, "FractionalIndex: not a key digit")
        return v
    }

    /// The next key after `a` at the end of a list: `a`'s leading `z`s, then
    /// its next digits (as many as the `z`s allow, see above) plus one.
    private static func after(_ a: [UInt8]) -> String {
        var h = 0
        while h < a.count, a[h] == top { h += 1 }
        let width = min(h + 1, 4)
        if h == a.count {
            // Nothing after the z's: the first key of the next width.
            if h == 0 { return "V" }
            return String(decoding: a + [UInt8](repeating: zero, count: width - 1) + [digits[1]], as: UTF8.self)
        }
        // The digits after the z's (padded with 0 or cut to `width`) plus one; the first isn't z, so it never carries out.
        var t = Array(a[h..<min(a.count, h + width)])
        while t.count < width { t.append(zero) }
        var i = t.count - 1
        while true {
            let v = value(t[i]) + 1
            if v < digits.count { t[i] = digits[v]; break }
            t[i] = zero
            i -= 1
        }
        while t.last == zero { t.removeLast() }
        return String(decoding: a[..<h] + t, as: UTF8.self)
    }

    /// The midpoint of `a` and `b` (`a < b`), one digit at a time (a loop: a
    /// long shared prefix recursed once per character).
    private static func midpoint(_ a: [UInt8], _ b: [UInt8]) -> String {
        var out: [UInt8] = []
        var ia = 0                                  // where `a` continues
        var b: ArraySlice<UInt8>? = b[...]          // nil once only `a` bounds what's left
        while true {
            if let rest = b {
                // Shared prefix (with a padded by "0").
                var n = 0
                while n < rest.count, (ia + n < a.count ? a[ia + n] : zero) == rest[rest.startIndex + n] { n += 1 }
                if n > 0 {
                    out += rest.prefix(n)
                    ia = min(ia + n, a.count)
                    b = rest.dropFirst(n)
                    continue
                }
            }
            let da = ia < a.count ? value(a[ia]) : 0
            let db = b.map { $0.isEmpty ? digits.count : value($0[$0.startIndex]) } ?? digits.count
            if db - da > 1 { out.append(digits[(da + db) / 2]); break }
            if let rest = b, rest.count > 1 { out.append(rest[rest.startIndex]); break }
            out.append(digits[da])
            ia = min(ia + 1, a.count)
            b = nil
        }
        return String(decoding: out, as: UTF8.self)
    }
}
