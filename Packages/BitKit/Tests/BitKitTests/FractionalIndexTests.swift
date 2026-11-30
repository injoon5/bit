import Testing
@testable import BitKit

/// Sort keys (perf audit, Mac #13): appends grow with the log of the list,
/// and keys from old and new builds interleave.
@Suite struct FractionalIndexTests {

    /// The key-making before the perf audit (appends halved the room left),
    /// standing in for an old build that syncs with this one.
    enum OldBuild {
        static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")

        static func between(_ a: String?, _ b: String?) -> String {
            midpoint(Array(a ?? ""), b.map(Array.init))
        }

        private static func index(_ c: Character) -> Int { digits.firstIndex(of: c)! }

        private static func midpoint(_ a: [Character], _ b: [Character]?) -> String {
            if let b {
                var n = 0
                while n < b.count, (n < a.count ? a[n] : "0") == b[n] { n += 1 }
                if n > 0 { return String(b[0..<n]) + midpoint(Array(a.dropFirst(min(n, a.count))), Array(b.dropFirst(n))) }
            }
            let da = a.isEmpty ? 0 : index(a[0])
            let db = b.map { $0.isEmpty ? digits.count : index($0[0]) } ?? digits.count
            if db - da > 1 { return String(digits[(da + db) / 2]) }
            if let b, b.count > 1 { return String(b[0]) }
            return String(digits[da]) + midpoint(Array(a.dropFirst()), nil)
        }
    }

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    static func isKey(_ k: String) -> Bool {
        !k.isEmpty && k.last != "0" && k.allSatisfy { OldBuild.digits.contains($0) }
    }

    @Test func appendsGrowWithTheLogOfTheList() {
        let keys = FractionalIndex.sequence(after: nil, count: 20_000)
        #expect(zip(keys, keys.dropFirst()).allSatisfy { $0 < $1 })
        #expect(keys.allSatisfy(Self.isKey))
        #expect(keys[4_999].count <= 5)
        #expect(keys.map(\.count).max()! <= 7)
        // After an old build's long keys, appends add a few characters, not one per few appends.
        let old = (0..<600).reduce(into: [String]()) { k, _ in k.append(OldBuild.between(k.last, nil)) }
        let more = FractionalIndex.sequence(after: old.last, count: 5_000)
        #expect(old.last! < more[0] && zip(more, more.dropFirst()).allSatisfy { $0 < $1 })
        #expect(more.map(\.count).max()! <= old.last!.count + 4)
    }

    /// Random inserts, appends, prepends and moves, each key made by this build
    /// or an old one: every key lands strictly between its neighbors.
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func keysStayOrderedAcrossBuilds(seed: UInt64) {
        var rng = Seeded(state: seed)
        var list: [String] = []
        for _ in 0..<6_000 {
            let byOldBuild = Int.random(in: 0..<3, using: &rng) == 0
            func make(_ a: String?, _ b: String?) -> String { byOldBuild ? OldBuild.between(a, b) : FractionalIndex.between(a, b) }
            if !list.isEmpty, Int.random(in: 0..<4, using: &rng) == 0 { list.remove(at: Int.random(in: 0..<list.count, using: &rng)) } // the move's first half
            let i = Int.random(in: 0...list.count, using: &rng)
            let at = Int.random(in: 0..<3, using: &rng) == 0 ? list.count : i  // appends often, as people do
            let lower = at > 0 ? list[at - 1] : nil
            let upper = at < list.count ? list[at] : nil
            let key = make(lower, upper)
            #expect(Self.isKey(key), "\(key)")
            #expect(lower.map { $0 < key } ?? true, "\(lower ?? "-") !< \(key)")
            #expect(upper.map { key < $0 } ?? true, "\(key) !< \(upper ?? "-")")
            list.insert(key, at: at)
        }
        #expect(list == list.sorted())
        #expect(Set(list).count == list.count)
    }
}
