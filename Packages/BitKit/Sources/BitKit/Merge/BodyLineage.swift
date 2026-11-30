import Foundation

/// Which body versions a page body was made from (M9-c): a version vector.
///
/// A body version is named by its clock (an HLC; its node is the device that
/// wrote it). A body's **lineage** maps each node to the newest version of
/// that node it includes, the version itself left out (so a row coalescing
/// later keystrokes keeps it). With the version itself added it is the body's
/// *full* lineage.
///
/// One rule keeps this exact: a device never replaces its body with one that
/// doesn't include it (it merges instead), so each device's own versions
/// form a line, and "includes version v of node n" is `full[n] >= v`. The
/// server's agent writes (node `agent-<name>`) can't promise that (the
/// server takes the newest body by clock), so for them only that exact
/// version counts. Leaving a version out is always safe: the merge then
/// starts from an older common version, which can keep a deleted line, never
/// drop a typed one.
///
/// What it gives the merge: the newest bodies **both** sides are known to
/// have had, so a line counts as deleted only when the side without it had
/// seen it.
enum BodyLineage {
    typealias VV = [String: String]

    /// The op field (feature `bodyVV`): the lineage of the op's body.
    static let field = "bodyVV"

    /// At most this many nodes travel; the oldest go first (leaving one out is safe).
    static let maxNodes = 32

    static func node(_ clock: String) -> String? { HLC(clock)?.node }

    /// `vv` with the version `clock` itself.
    static func full(_ vv: VV?, _ clock: String?) -> VV {
        var f = vv ?? [:]
        if let clock, let n = node(clock), f[n].map({ $0 < clock }) ?? true { f[n] = clock }
        return f
    }

    /// The newest version of each node in either.
    static func union(_ a: VV, _ b: VV) -> VV {
        a.merging(b) { max($0, $1) }
    }

    /// Whether a body with full lineage `f` includes the version `clock`.
    static func includes(_ f: VV, _ clock: String) -> Bool {
        guard let n = node(clock), let have = f[n] else { return false }
        return n.hasPrefix(Agent.devicePrefix) ? have == clock : have >= clock
    }

    static func decode(_ v: JSONValue?) -> VV? {
        guard case .object(let o)? = v else { return nil }
        var vv: VV = [:]
        for (k, v) in o { if case .string(let s) = v, HLC(s) != nil { vv[k] = s } }
        return vv
    }

    static func encode(_ vv: VV) -> JSONValue {
        var kept = vv
        if kept.count > maxNodes {
            kept = Dictionary(uniqueKeysWithValues: vv.sorted { $0.value > $1.value }.prefix(maxNodes).map { ($0.key, $0.value) })
        }
        return .object(kept.mapValues(JSONValue.string))
    }

    /// One body a merge may start from: its clock, text and lineage (nil: unknown, an older client's).
    struct Version: Sendable {
        var clock: String
        var body: String
        var vv: VV?
        var full: VV { BodyLineage.full(vv, clock) }
    }

    /// The merge base for two bodies with full lineages `a` and `b`: the
    /// newest of `versions` both include; with none, `root` (what both were
    /// made from when they were made apart: today's note from the daily
    /// template). Several newest (criss-cross: both sides merged the same two
    /// edits): their own merge from *their* common base, as git's recursive
    /// merge does, but only when the two lineages prove this device holds every
    /// one of them (`frontier`), so every device that builds one builds the
    /// same (otherwise devices would trade their different merges forever).
    /// Else the lines they share, which keeps a paragraph they differ in as
    /// both sides' additions (side by side, nothing lost).
    static func base(_ versions: [Version], _ a: VV, _ b: VV, root: String) -> String {
        let (newest, exact) = frontier(versions, a, b)
        guard let first = newest.first else { return root }
        if newest.count == 1 { return first.body }
        if exact, let v = virtual(newest, versions, depth: 0) { return v }
        return newest.dropFirst().reduce(first.body) { ParagraphMerge.commonLines($0, $1.body) }
    }

    /// The newest common versions of every device both lineages share (at most
    /// one per device: a device's versions form a line).
    static func meet(_ a: VV, _ b: VV) -> VV {
        var m: VV = [:]
        for (n, x) in a {
            guard let y = b[n] else { continue }
            if n.hasPrefix(Agent.devicePrefix) { if x == y { m[n] = x } } else { m[n] = min(x, y) }
        }
        return m
    }

    /// The newest of `versions` both include, oldest first, and whether they are
    /// provably all of them: each has a known lineage, and each device's newest
    /// common version is in one of them. Exact, the set depends only on `a` and `b`.
    static func frontier(_ versions: [Version], _ a: VV, _ b: VV) -> (newest: [Version], exact: Bool) {
        let common = versions.filter { includes(a, $0.clock) && includes(b, $0.clock) }
        let newest = common.filter { c in !common.contains { d in d.clock != c.clock && includes(d.full, c.clock) } }
            .sorted { $0.clock < $1.clock }
        let exact = newest.allSatisfy { $0.vv != nil }
            && meet(capped(a), capped(b)).allSatisfy { n, c in newest.contains { includes($0.full, c) } }
        return (newest, exact)
    }

    /// The several newest common versions merged into one, oldest first, each step from the
    /// two's own common base; nil when any step's base isn't provably the same everywhere.
    private static func virtual(_ newest: [Version], _ versions: [Version], depth: Int) -> String? {
        guard depth < 4, var body = newest.first?.body, var full = newest.first?.full else { return nil }
        for v in newest.dropFirst() {
            let (sub, exact) = frontier(versions, full, v.full)
            guard exact else { return nil }
            let under: String
            if sub.isEmpty {
                under = ParagraphMerge.commonLines(body, v.body)
            } else if sub.count == 1 {
                under = sub[0].body
            } else {
                guard let u = virtual(sub, versions, depth: depth + 1) else { return nil }
                under = u
            }
            body = ParagraphMerge.merge(base: under, local: body, remote: v.body, winner: .remote).text
            full = union(full, v.full)
        }
        return body
    }

    /// A lineage as it travels (`encode` keeps the newest `maxNodes`).
    static func capped(_ vv: VV) -> VV {
        guard vv.count > maxNodes else { return vv }
        return Dictionary(uniqueKeysWithValues: vv.sorted { $0.value > $1.value }.prefix(maxNodes).map { ($0.key, $0.value) })
    }
}
