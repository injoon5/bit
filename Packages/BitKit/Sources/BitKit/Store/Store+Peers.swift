import Foundation
import GRDB

/// The store's side of Nearby (M9-3): state, not log.
///
/// - Every change to a page, a tombstone or a synced revision gets a local
///   change number (`peer_change`, kept by triggers). A nearby device is sent
///   what changed after the number it acknowledged last (its **watermark**,
///   kept per device id in `meta`), so a reconnect resumes where it stopped.
/// - What is sent is each changed page's synced fields with their clocks, as
///   ordinary `SyncOp`s grouped by clock (as the snapshot is applied), a
///   tombstone, or a revision. The other side applies them through the same
///   `applyRemote` path as the server's ops (`RemoteSource.peer`): per-field
///   LWW, tombstones final, bodies merged, nothing that touches `syncedBody`
///   or the outbox (except what a merge makes, as with the server).
/// - Our own outbox still goes to the server, unchanged.
extension Store {

    /// The newest local change number (0 for an empty store).
    nonisolated var peerChangeHead: Int64 {
        (try? pool.read { db in try Int64.fetchOne(db, sql: "SELECT coalesce(max(seq), 0) FROM peer_change") }) ?? 0
    }

    /// Changes for a nearby device, oldest first.
    struct PeerBatch: Sendable {
        var ops: [SyncOp]
        /// The change number this batch covers; the device acks it, and it becomes its watermark.
        var upTo: Int64
        /// More changes wait after `upTo`.
        var more: Bool
    }

    /// Field clocks the other device is known to have (it sent them on this
    /// connection), by entity id: left out, so nothing echoes back.
    typealias PeerKnown = [String: [String: String]]

    /// What changed after `after` for the device `peer`, at most about `maxBytes` of ops. Left
    /// out (M9-c): the device's own values (it has them, or newer), and what last came from the
    /// server at a seq the device has applied too (`serverSeq`, its `lastSeq`).
    nonisolated func peerChanges(after: Int64, for peer: String = "", known: PeerKnown = [:], serverSeq: Int = 0, maxBytes: Int = 400_000) -> PeerBatch {
        (try? pool.read { db -> PeerBatch in
            var ops: [SyncOp] = []
            var bytes = 0
            var upTo = after
            let rows = try Row.fetchAll(db, sql: "SELECT entity, id, seq, serverSeq FROM peer_change WHERE seq > ? ORDER BY seq LIMIT 1000",
                                        arguments: [after])
            for row in rows {
                let entity: String = row["entity"], id: String = row["id"], seq: Int64 = row["seq"]
                if let s: Int = row["serverSeq"], s <= serverSeq { upTo = seq; continue }
                let made = try Self.peerOps(entity: entity, id: id, known: known[id] ?? [:], device: deviceId, peer: peer, db: db)
                let size = made.reduce(0) { $0 + ($1.fields["body"].map { if case .string(let b) = $0 { b.utf8.count } else { 0 } } ?? 0) + 200 }
                if !ops.isEmpty, bytes + size > maxBytes { return PeerBatch(ops: ops, upTo: upTo, more: true) }
                ops += made
                bytes += size
                upTo = seq
            }
            return PeerBatch(ops: ops, upTo: upTo, more: rows.count == 1000)
        }) ?? PeerBatch(ops: [], upTo: after, more: false)
    }

    /// One entity's state as ops: a page's fields grouped by clock (oldest
    /// first, so its create comes first), its tombstone, or a synced revision.
    private static func peerOps(entity: String, id: String, known: [String: String], device: String, peer: String, db: Database) throws -> [SyncOp] {
        func op(_ fields: [String: JSONValue], _ clock: String, _ entity: String = "page") -> SyncOp? {
            guard let hlc = HLC(clock), entity == "revision" || hlc.node != peer else { return nil }
            return SyncOp(opId: "peer-\(device)-\(id)-\(clock)", entity: entity, id: id, fields: fields, hlc: hlc, device: device)
        }
        if entity == "revision" {
            guard known["revision"] == nil, let r = try RevisionRow.fetchOne(db, sql: "SELECT * FROM revision WHERE uid = ?", arguments: [id]) else { return [] }
            let clock = HLC(wallMs: UInt64(max(0, r.at.timeIntervalSince1970 * 1000)), counter: 0, node: device).description
            return op(RevisionFields.encode(r), clock, "revision").map { [$0] } ?? []
        }
        // The last delete first (M9-c): a tombstone with what it keeps out of sight, or the
        // floor of a page made again since (the device drops what is older).
        var ops: [SyncOp] = []
        guard let page = try Page.fetchOne(db, key: id) else {
            guard let tomb = try tombstone(id, db: db) else { return [] }
            if known["deleted"] != tomb.hlc, let o = op(["deleted": .bool(true)], tomb.hlc) { ops.append(o) }
            var byClock: [String: [String: JSONValue]] = [:]
            for (key, f) in tomb.hidden where known[key] != f.clock && key != serverBodyKey { byClock[f.clock, default: [:]][key] = f.value }
            return ops + byClock.sorted { $0.key < $1.key }.compactMap { op($0.value, $0.key) }
        }
        if let floor = page.clocks["deleted"], known["deleted"] != floor, let o = op(["deleted": .bool(true)], floor) { ops.append(o) }
        var fields = page.syncFields()
        // A removed property travels as null (its clock stays).
        for key in page.clocks.keys where key.hasPrefix(Page.propsPrefix) && fields[key] == nil { fields[key] = .null }
        var byClock: [String: [String: JSONValue]] = [:]
        for (key, value) in fields {
            guard let clock = page.clocks[key], known[key] != clock else { continue }
            byClock[clock, default: [:]][key] = value
        }
        // The body travels with its lineage (M9-c), so the device merges from a body both had.
        if let clock = page.clocks["body"], byClock[clock]?["body"] != nil, let vv = page.bodyVV {
            byClock[clock]?[BodyLineage.field] = BodyLineage.encode(vv)
        }
        return ops + byClock.sorted { $0.key < $1.key }.compactMap { op($0.value, $0.key) }
    }

    /// Bodies sent to a nearby device: merge base candidates from now on (M9-c).
    func rememberSent(_ ops: [SyncOp]) async throws {
        let bodies = ops.filter { $0.entity == "page" && $0.fields["body"] != nil }
        guard !bodies.isEmpty else { return }
        try await pool.write { db in
            for op in bodies {
                guard case .string(let body)? = op.fields["body"] else { continue }
                try Self.rememberBody(op.id, hlc: op.hlc, body: body, vv: BodyLineage.decode(op.fields[BodyLineage.field]), db: db)
            }
        }
    }

    /// The local change numbers of these pages (and tombstones), where they have one.
    nonisolated func peerSeqs(_ ids: Set<String>) -> [String: Int64] {
        guard !ids.isEmpty else { return [:] }
        return (try? pool.read { db in
            var out: [String: Int64] = [:]
            for id in ids {
                if let seq = try Int64.fetchOne(db, sql: "SELECT seq FROM peer_change WHERE entity = 'page' AND id = ?", arguments: [id]) { out[id] = seq }
            }
            return out
        }) ?? [:]
    }

    /// A page's field clocks (or its tombstone's), as `peerOps` sends them.
    nonisolated func peerClocks(_ id: String) -> [String: String] {
        (try? pool.read { db -> [String: String] in
            if let page = try Page.fetchOne(db, key: id) { return page.clocks }
            guard let tomb = try Self.tombstone(id, db: db) else { return [:] }
            var clocks = tomb.hidden.mapValues(\.clock)
            clocks.removeValue(forKey: Self.serverBodyKey)
            clocks["deleted"] = tomb.hlc
            return clocks
        }) ?? [:]
    }

    /// Applies a nearby device's ops (M9-3). `peer` is its device id.
    @discardableResult
    func applyPeer(_ ops: [SyncOp], from peer: String) async throws -> RemoteResult {
        var ops = ops
        for i in ops.indices { ops[i].device = peer }
        return try await applyRemote(ops, lastSeq: nil, from: .peer(peer))
    }

    // MARK: - Watermarks

    private static func watermarkKey(_ peer: String) -> String { "peer.wm.\(peer)" }

    /// The change number `peer` acknowledged last (0: never met).
    nonisolated func peerWatermark(_ peer: String) -> Int64 {
        meta(Self.watermarkKey(peer)).flatMap(Int64.init) ?? 0
    }

    func setPeerWatermark(_ peer: String, _ seq: Int64) async throws {
        try await pool.write { db in try Self.setMeta(Self.watermarkKey(peer), String(seq), db: db) }
    }
}
