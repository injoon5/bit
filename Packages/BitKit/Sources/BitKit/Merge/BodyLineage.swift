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
    /// newest of `versions` both include. If several are newest (each has
    /// something the others lack), the lines they share; with none, `root`
    /// (what both were made from when they were made apart: today's note
    /// from the daily template).
    static func base(_ versions: [Version], _ a: VV, _ b: VV, root: String) -> String {
        let common = versions.filter { includes(a, $0.clock) && includes(b, $0.clock) }
        let newest = common.filter { c in !common.contains { d in d.clock != c.clock && includes(d.full, c.clock) } }
            .sorted { $0.clock < $1.clock }
        guard var text = newest.first?.body else { return root }
        for v in newest.dropFirst() { text = ParagraphMerge.commonLines(text, v.body) }
        return text
    }
}
