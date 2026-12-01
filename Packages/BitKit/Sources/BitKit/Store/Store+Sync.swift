import Foundation
import GRDB

/// The store's side of sync (PLAN §4, §17): what to send, what an ack means,
/// and how a remote op lands. All of it runs in single write transactions, so
/// a crash never leaves the outbox, a page and `lastSeq` disagreeing.
///
/// Rules:
/// - Every field but `body` is last-writer-wins by HLC against `page.clocks`.
///   A remote value that wins is also removed from our *unsent* outbox rows,
///   so a later coalesce can't send our older value with a newer HLC.
/// - `body`: if we have no unacknowledged body change, newest HLC wins. If we
///   do, it's a paragraph 3-way merge with `syncedBody` as the base (for a page
///   both devices made on their own, e.g. today's note: the daily template);
///   the newest HLC wins conflicting paragraphs, the losing version is kept as
///   a `Revision` (reason "sync"), and the merged body becomes a new local op.
/// - `syncedBody` = the last body the server is known to have: set when our
///   body op is acked and when a remote body is applied.
/// - A `deleted: true` op is a tombstone and is final. If we still have an
///   unacknowledged edit to that page, the text survives as a new page
///   ("never lose a keystroke"); the deleted id never comes back, except
///   through a newer full create (a daily note opened again).
/// - Applying remote ops never creates outbox ops, except a merge result.
/// - **Ops from a nearby device (M9-3)** take the same path, with two
///   differences: they never move `syncedBody` (that stays the server's), and
///   each body they bring is remembered (`peer_body`), so the server's later
///   copy of the same op changes nothing: no merge, no revision, no outbox op.
///   A body whose clock we already have is the same body (one clock, one value).
extension Store {

    /// Where remote ops come from: the server's log, or a nearby device (by its device id).
    enum RemoteSource: Sendable, Equatable {
        case server
        case peer(String)
    }

    static let lastSeqKey = "lastSeq"

    // MARK: - Sending

    /// Outbox rows to push, oldest first. `includeInFlight` on (re)connect: rows
    /// sent before but never acked go again (the server dedupes by opId).
    nonisolated func pendingOps(includeInFlight: Bool, limit: Int = 200) -> [OutboxRow] {
        (try? pool.read { db in
            try OutboxRow.fetchAll(db, sql: """
                SELECT * FROM outbox \(includeInFlight ? "" : "WHERE sentAt IS NULL") ORDER BY seq LIMIT ?
                """, arguments: [limit])
        }) ?? []
    }

    nonisolated var outboxCount: Int {
        (try? pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") }) ?? 0
    }

    /// Moves `keys` of an unsent row into a new unsent row of their own
    /// (same entity and clock) and returns what is left to send: fields the
    /// server would reject wait there, the rest goes now (M6).
    func holdBack(_ opId: String, keys: Set<String>) async throws -> OutboxRow? {
        try await pool.write { db -> OutboxRow? in
            guard var row = try OutboxRow.fetchOne(db, sql: "SELECT * FROM outbox WHERE opId = ?", arguments: [opId]), row.sentAt == nil else { return nil }
            var held: [String: JSONValue] = [:]
            for k in keys { held[k] = row.fields.removeValue(forKey: k) }
            guard !held.isEmpty, !row.fields.isEmpty else { return nil }
            try row.update(db)
            try OutboxRow(seq: nil, opId: UUID().uuidString.lowercased(), entity: row.entity, entityId: row.entityId, fields: held,
                          hlc: row.hlc, device: row.device, createdAt: row.createdAt, sentAt: nil).insert(db)
            return row
        }
    }

    /// How many outbox rows wait for a server feature (the Mac's App Nap
    /// hold doesn't count them: they may wait until the Worker is deployed).
    static let heldKey = "heldOps"

    /// Outbox rows not held for a server feature: what "idle" waits for.
    nonisolated var unheldOutboxCount: Int { max(0, outboxCount - (meta(Self.heldKey).flatMap(Int.init) ?? 0)) }

    nonisolated func setHeldCount(_ n: Int) {
        guard meta(Self.heldKey) != (n == 0 ? nil : String(n)) else { return }
        setMeta(Self.heldKey, n == 0 ? nil : String(n))
    }

    /// Marks rows as in flight; they are never coalesced into again (M1-2).
    func markSent(_ opIds: [String]) async throws {
        guard !opIds.isEmpty else { return }
        try await pool.write { db in
            for id in opIds {
                try db.execute(sql: "UPDATE outbox SET sentAt = ? WHERE opId = ?", arguments: [Date(), id])
            }
        }
    }

    /// The server has these ops (or rejected them for good): drop them. A
    /// page body op that got a seq becomes the page's `syncedBody`.
    func acknowledge(_ acks: [SyncAck]) async throws {
        guard !acks.isEmpty else { return }
        try await pool.write { db in
            for ack in acks { try Self.removeFromOutbox(ack.opId, onServer: ack.error == nil, db: db) }
        }
    }

    /// An op this device sent (an agent's op carries the agent's device id, M8-2).
    private static func isInOutbox(_ opId: String, db: Database) -> Bool {
        ((try? Int.fetchOne(db, sql: "SELECT 1 FROM outbox WHERE opId = ?", arguments: [opId])) ?? nil) != nil
    }

    /// Drops an outbox row. If the server has it, a page body it carried is
    /// now the page's `syncedBody`.
    private static func removeFromOutbox(_ opId: String, onServer: Bool, db: Database) throws {
        guard let row = try OutboxRow.fetchOne(db, sql: "SELECT * FROM outbox WHERE opId = ?", arguments: [opId]) else { return }
        try db.execute(sql: "DELETE FROM outbox WHERE opId = ?", arguments: [opId])
        if onServer, row.entity == "page", case .string(let body)? = row.fields["body"] {
            try db.execute(sql: "UPDATE page SET syncedBody = ?, syncedClock = ? WHERE id = ? AND (syncedClock IS NULL OR syncedClock < ?)",
                           arguments: [body, row.hlc, row.entityId, row.hlc])
            // Deleted since, but newer than the delete: the server keeps it out of sight with the page.
            if let tomb = try tombstone(row.entityId, db: db), row.hlc > tomb.hlc {
                var hidden = tomb.hidden
                noteServerBody(&hidden, .string(body), row.hlc)
                if hidden != tomb.hidden { try setTombstone(row.entityId, hlc: tomb.hlc, hidden: hidden, db: db) }
            }
            try rememberBody(row.entityId, hlc: row.hlc, body: body, vv: BodyLineage.decode(row.fields[BodyLineage.field]), db: db)
        }
    }

    // MARK: - Meta

    /// A small local setting kept in the store (e.g. a scratch store's sync credentials).
    public nonisolated func meta(_ key: String) -> String? {
        (try? pool.read { db in try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key]) }) ?? nil
    }

    nonisolated func metaKeys(prefix: String) -> [String] {
        (try? pool.read { db in try String.fetchAll(db, sql: "SELECT key FROM meta WHERE key LIKE ? ESCAPE '\\'",
                                                         arguments: [prefix.replacingOccurrences(of: "_", with: "\\_") + "%"]) }) ?? []
    }

    public nonisolated func setMeta(_ key: String, _ value: String?) {
        try? pool.write { db in try Self.setMeta(key, value, db: db) }
    }

    static func setMeta(_ key: String, _ value: String?, db: Database) throws {
        if let value {
            try db.execute(sql: "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                           arguments: [key, value])
        } else {
            try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [key])
        }
    }

    // MARK: - Receiving

    nonisolated var lastSeq: Int { meta(Self.lastSeqKey).flatMap(Int.init) ?? 0 }

    struct RemoteResult: Sendable, Equatable {
        var applied = 0
        /// Pages whose body was merged with an unsent local edit.
        var merged: [String] = []
        /// Paragraph conflicts (each kept a losing version as a revision).
        var conflicts = 0
        /// Pages re-created because a tombstone arrived over an unsent edit.
        var recovered: [String] = []
        /// Pages moved to the top level as a local edit: their parent was deleted for good (here
        /// or elsewhere), or a second page claimed their day (`claimDay`).
        var rehomed: [String] = []
        /// Ops that couldn't be read or applied: parked (`parked_op`), tried again later.
        var parked = 0
    }

    /// Applies remote ops (seq order) and persists `lastSeq` in the same transaction. An op that
    /// can't be read or applied (a constraint, a value this version can't take) is parked as it
    /// came and tried again later, never dropped, and never stops the rest (a first sync used
    /// to fail whole and retry forever). The batch applies in one savepoint; only if an op in
    /// it fails is it applied again op by op, each in its own (a savepoint per op costs about
    /// 15 % of a backlog).
    @discardableResult
    func applyRemote(_ ops: [SyncOp], lastSeq: Int?, from source: RemoteSource = .server) async throws -> RemoteResult {
        let result = try await pool.write { [self] db -> RemoteResult in
            var result = RemoteResult()
            do {
                try db.inSavepoint {
                    try self.applyAll(ops, source: source, isolated: false, db: db, result: &result)
                    return .commit
                }
            } catch where Self.parks(error) {
                result = RemoteResult()
                try self.applyAll(ops, source: source, isolated: true, db: db, result: &result)
            }
            if result.applied > 0 { try self.retryParked(db: db, result: &result) }
            if result.applied > 0 { result.rehomed += try self.rehomeOrphans(db: db) }
            let moved = Set(ops.filter { $0.entity == "page" && $0.fields["parentId"] != nil }.map(\.id))
            if !moved.isEmpty { result.rehomed += try self.breakLoops(moved, db: db) }
            try Self.setMeta("hlc", self.clock.withLock { $0.last }.description, db: db)
            if let lastSeq { try Self.setMeta(Self.lastSeqKey, String(lastSeq), db: db) }
            return result
        }
        // A merge result is a new local op: let the engine send it.
        if !result.merged.isEmpty || !result.recovered.isEmpty || !result.rehomed.isEmpty { localChangesContinuation.yield() }
        return result
    }

    private nonisolated func applyAll(_ ops: [SyncOp], source: RemoteSource, isolated: Bool, db: Database, result: inout RemoteResult) throws {
        for op in ops {
            guard op.entity == "page" || op.entity == "revision", let hlc = HLC(op.hlc) else {
                // (Throws on the fast path, so the batch goes again op by op and nothing is half done.)
                guard isolated else { throw ParkReason.unreadable }
                try Self.park(op, source: source, error: op.entity == SyncOp.unreadableEntity ? "unreadable" : "unknown entity or clock", db: db)
                result.parked += 1
                continue
            }
            let now = self.nowMs()
            self.clock.withLock { $0.receive(hlc, now: now) }
            if source == .server, op.device == self.deviceId || (op.device.hasPrefix(Agent.devicePrefix) && Self.isInOutbox(op.opId, db: db)) {
                // Our own op, seen again (we reconnected before its ack): it is on the server.
                try Self.removeFromOutbox(op.opId, onServer: true, db: db)
                continue
            }
            if !isolated {
                try applyOne(op, hlc: hlc, source: source, db: db, result: &result, track: true)
            } else if try !applyIsolated(op, hlc: hlc, source: source, db: db, result: &result) {
                result.parked += 1
            }
        }
    }

    /// One remote op in a savepoint: applied (true), or rolled back and parked (false).
    nonisolated func applyIsolated(_ op: SyncOp, hlc: HLC, source: RemoteSource, db: Database,
                                   result: inout RemoteResult, track: Bool = true) throws -> Bool {
        var r = result
        do {
            try db.inSavepoint {
                try self.applyOne(op, hlc: hlc, source: source, db: db, result: &r, track: track)
                return .commit
            }
        } catch where Self.parks(error) {
            try Self.park(op, source: source, error: String(describing: error), db: db)
            return false
        }
        result = r
        return true
    }

    private nonisolated func applyOne(_ op: SyncOp, hlc: HLC, source: RemoteSource, db: Database,
                                      result: inout RemoteResult, track: Bool) throws {
        let entity = op.entity == "revision" ? "revision" : "page"
        let before = try Self.changeNumber(entity, op.id, db: db)
        let ours = result.merged.count + result.recovered.count + result.rehomed.count
        if op.entity == "revision" {
            try Self.applyRevisionOp(op, db: db)
        } else {
            try self.applyPageOp(op, hlc: hlc, source: source, db: db, result: &result)
        }
        result.applied += 1
        // This op alone made the change (nothing of ours in it): who wrote it and from which
        // state, so peers aren't offered what they have (M9-c).
        if track, result.merged.count + result.recovered.count + result.rehomed.count == ours,
           let after = try Self.changeNumber(entity, op.id, db: db), after != before {
            let origin: String
            switch source { case .server: origin = op.device; case .peer(let p): origin = p }
            try db.cachedStatement(sql: "UPDATE peer_change SET serverSeq = ?, origin = ?, prevSeq = ? WHERE entity = ? AND id = ?")
                .execute(arguments: [source == .server ? op.seq : nil, origin, before, entity, op.id])
        }
    }

    static func changeNumber(_ entity: String, _ id: String, db: Database) throws -> Int64? {
        try Int64.fetchOne(db.cachedStatement(sql: "SELECT seq FROM peer_change WHERE entity = ? AND id = ?"), arguments: [entity, id])
    }

    /// How far this device has applied the server's log (acks of our own ops
    /// advance it too). 0: the next connect bootstraps from the snapshot.
    func setLastSeq(_ seq: Int) async throws {
        try await pool.write { db in try Self.setMeta(Self.lastSeqKey, String(seq), db: db) }
    }

    /// Bootstraps from the server's snapshot (a new device, or one that fell
    /// behind compaction): each entity is applied as ops grouped by clock, so
    /// the same LWW and merge rules hold as for live ops.
    @discardableResult
    func applySnapshot(_ entities: [SyncSnapshot.Entity], seq: Int, unreadable: [JSONValue] = []) async throws -> RemoteResult {
        // An entity this version couldn't read is parked, and the rest bootstraps.
        var ops = unreadable.map(SyncOp.init(unreadable:))
        for e in entities {
            // A page's last delete (M9-c): the tombstone, or the floor of a page made again since.
            // Fields newer than it follow (kept out of sight under a tombstone).
            if e.deleted || e.clocks["deleted"] != nil {
                let hlc = e.clocks["deleted"].flatMap(HLC.init) ?? HLC(wallMs: 0, counter: 0, node: "snapshot")
                ops.append(SyncOp(opId: "snap-\(e.id)-deleted", entity: e.entity, id: e.id, fields: ["deleted": .bool(true)], hlc: hlc, device: "snapshot"))
            }
            let byClock = Dictionary(grouping: e.fields.keys) { e.clocks[$0] ?? "" }
            for (clock, keys) in byClock.sorted(by: { $0.key < $1.key }) {
                guard let hlc = HLC(clock) else { continue }
                ops.append(SyncOp(opId: "snap-\(e.id)-\(clock)", entity: e.entity, id: e.id,
                                  fields: Dictionary(uniqueKeysWithValues: keys.map { ($0, e.fields[$0]!) }), hlc: hlc, device: "snapshot"))
            }
        }
        // Creates first (ops carrying `kind`), so a page exists before its later field ops (a
        // delete before what is newer than it).
        // (Revision entities sort among them by clock; they don't need their page.)
        ops.sort { $0.hlc < $1.hlc }
        return try await applyRemote(ops, lastSeq: seq)
    }

    private nonisolated func applyPageOp(_ op: SyncOp, hlc: HLC, source: RemoteSource, db: Database, result: inout RemoteResult) throws {
        let isCreate = op.fields["kind"] != nil && op.fields["createdAt"] != nil
        if op.fields["deleted"] == .bool(true) {
            try applyDelete(op, db: db, result: &result)
            return
        }
        // Deleted for good (M9-c, the server's rule too): what is older than the delete is gone,
        // what is newer is kept out of sight, and a create newer than the delete brings the
        // page back with it (today's note opened again), whatever order they arrive in.
        var revived: Page?
        if let tomb = try Self.tombstone(op.id, db: db) {
            guard op.hlc > tomb.hlc else { return }
            guard isCreate else {
                var hidden = tomb.hidden
                for (key, value) in op.fields where key != Page.bodyBaseField {
                    if let have = hidden[key], have.clock >= op.hlc { continue }
                    hidden[key] = HiddenField(value: value, clock: op.hlc)
                }
                if source == .server, let body = op.fields["body"] { Self.noteServerBody(&hidden, body, op.hlc) }
                if hidden != tomb.hidden { try Self.setTombstone(op.id, hlc: tomb.hlc, hidden: hidden, db: db) }
                return
            }
            try db.execute(sql: "DELETE FROM tombstone WHERE id = ?", arguments: [op.id])
            var page = Page(id: op.id, sortKey: "", kind: .note, createdAt: hlc.date)
            page.clocks["deleted"] = tomb.hlc
            for (key, f) in tomb.hidden where key != BodyLineage.field && key != Self.serverBodyKey {
                page.set(key, f.value)
                page.clocks[key] = f.clock
            }
            if let synced = tomb.hidden[Self.serverBodyKey], case .string(let b) = synced.value {
                page.syncedBody = b
                page.syncedClock = synced.clock
            }
            if let body = tomb.hidden["body"], let vv = tomb.hidden[BodyLineage.field], vv.clock == body.clock {
                page.bodyVV = BodyLineage.decode(vv.value)
            }
            revived = page
        }
        let local = try Page.fetchOne(db, key: op.id)
        // Older than the page's last delete (it was made again since): gone, as on the server.
        if let floor = local?.clocks["deleted"], op.hlc < floor { return }

        var page = local ?? revived ?? Page(id: op.id, sortKey: "", kind: .note, createdAt: hlc.date)
        var stripped: [String] = []
        for (key, value) in op.fields where key != "body" && key != "deleted" && key != Page.bodyBaseField && key != BodyLineage.field {
            if let mine = page.clocks[key], mine >= op.hlc { continue }
            page.set(key, value)
            page.clocks[key] = op.hlc
            stripped.append(key)
        }

        var mergedBody: (text: String, lineage: BodyLineage.VV)?
        if case .string(let remoteBody)? = op.fields["body"] {
            let fromPeer = source != .server
            let remoteVV = BodyLineage.decode(op.fields[BodyLineage.field])
            defer { try? Self.rememberBody(op.id, hlc: op.hlc, body: remoteBody, vv: remoteVV, db: db) }
            let mine = page.clocks["body"]
            let mineFull = BodyLineage.full(page.bodyVV, mine)
            let theirsFull = BodyLineage.full(remoteVV, op.hlc)
            func take() {
                page.body = remoteBody
                page.clocks["body"] = op.hlc
                page.bodyVV = remoteVV
                if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
                stripped.append("body")
            }
            if mine == nil {
                take()
            } else if let mine, mine == op.hlc || BodyLineage.includes(mineFull, op.hlc) {
                // This body, or one made from it, is here already (the server's copy of what a
                // nearby device gave us, or a stale copy passed along): nothing to merge.
                if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
            } else if let mine, remoteVV != nil, BodyLineage.includes(theirsFull, mine) {
                // Made from ours, so from everything we have (our unsent edits too): it replaces ours.
                take()
            } else if let mine {
                // Made apart from ours: a paragraph 3-way merge from the newest body both had.
                let root = try implicitBase(page, db: db)
                let exact = remoteVV != nil && page.bodyVV != nil
                let base = exact
                    ? BodyLineage.base(try Self.history(op.id, db: db), mineFull, theirsFull, root: root)
                    : try legacyBase(op, isCreate: isCreate, page: page, root: root, db: db)
                let localNewer = mine > op.hlc
                let merge = ParagraphMerge.merge(base: base, local: page.body, remote: remoteBody, winner: localNewer ? .local : .remote)
                let localBody = page.body
                if merge.conflicts > 0 {
                    try Self.keepRevision(pageId: page.id, body: localNewer ? remoteBody : localBody, reason: .sync,
                                          device: localNewer ? op.device : deviceId, tx: tx(db))
                    result.conflicts += merge.conflicts
                }
                if !exact, merge.conflicts == 0 || localNewer, Self.dropsLines(of: localBody, in: merge.text) {
                    // A base we had to guess (an older client's op): what ours had that the result
                    // lacks may be lines the other side never saw. Kept as a version, never lost,
                    // also when ours won a conflict elsewhere in the page (the version kept for
                    // that is theirs; seed 3339).
                    try Self.keepRevision(pageId: page.id, body: localBody, reason: .sync, device: deviceId, tx: tx(db))
                }
                // Both bodies are in the result.
                let lineage = BodyLineage.union(mineFull, theirsFull)
                if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
                if merge.text == remoteBody, !localNewer, try !Self.hasInFlightBody(op.id, newerThan: op.hlc, db: db) {
                    // Nothing of ours is left over and theirs is newer: take it, with its clock. (Of
                    // two devices that merged to the same text, the newer keeps its op.)
                    page.body = remoteBody
                    page.clocks["body"] = op.hlc
                    page.bodyVV = lineage
                    stripped.append("body")
                } else if merge.text == localBody, localNewer {
                    // Ours already has all of theirs and is newer: on the server already, or on its way.
                    page.bodyVV = lineage
                    try Self.noteLineage(op.id, body: localBody, theirs: theirsFull, db: db)
                } else {
                    // A new body: it goes out as a new local edit, newer than both.
                    mergedBody = (merge.text, lineage)
                    page.body = merge.text
                    page.bodyVV = lineage
                }
                result.merged.append(page.id)
            }
        }
        page.title = PageText.title(fromBody: page.body)
        if page.clocks["body"] == op.hlc || local == nil { page.updatedAt = max(page.updatedAt, hlc.date) }

        // A day another page has (the day is unique): one of them becomes a note.
        let claimed = page.dailyDate
        let givesUpDay = try claimDay(&page, old: local, db: db, result: &result)
        if let local {
            try page.updateChanges(db, from: local)
        } else {
            try page.insert(db)
        }
        try Self.reindexAfterChange(page, old: local, db: db)
        try Self.strip(stripped, from: op.id, db: db)
        if givesUpDay, let claimed { try giveUpDay(page, claimed: claimed, db: db, result: &result) }

        if let mergedBody {
            // The merge result is a new local edit, newer than both sides.
            let tx = try self.tx(db)
            try Self.enqueue(entity: "page", id: page.id, fields: ["body": .string(mergedBody.text), Page.bodyBaseField: .string(op.hlc),
                                                                  BodyLineage.field: BodyLineage.encode(mergedBody.lineage)], tx: tx)
            try db.execute(sql: "UPDATE page SET clocks = json_set(clocks, '$.body', ?) WHERE id = ?", arguments: [tx.hlc.description, page.id])
        }
    }

    /// A delete for good (M9-c). It is a floor: what is older than it goes. A page made (again)
    /// after it stays (today's note opened again), losing only properties older than the delete;
    /// any other page goes, with what is newer than the delete kept out of sight under the
    /// tombstone, as the server keeps it. Our unsent edit to it survives as a new page.
    private nonisolated func applyDelete(_ op: SyncOp, db: Database, result: inout RemoteResult) throws {
        if let tomb = try Self.tombstone(op.id, db: db) {
            guard op.hlc > tomb.hlc else { return }
            try Self.dropUnsent(op.id, olderThan: op.hlc, db: db)
            try Self.setTombstone(op.id, hlc: op.hlc, hidden: tomb.hidden.filter { $0.value.clock > op.hlc }, db: db)
            return
        }
        guard var page = try Page.fetchOne(db, key: op.id) else {
            try Self.dropUnsent(op.id, olderThan: op.hlc, db: db)
            try Self.setTombstone(op.id, hlc: op.hlc, db: db)
            return
        }
        if let floor = page.clocks["deleted"], floor >= op.hlc { return }
        if let created = page.clocks["createdAt"], created > op.hlc {
            try Self.dropUnsent(op.id, olderThan: op.hlc, db: db)
            let old = page
            for key in page.clocks.keys where key.hasPrefix(Page.propsPrefix) && page.clocks[key]! < op.hlc {
                page.props.removeValue(forKey: String(key.dropFirst(Page.propsPrefix.count)))
                page.clocks.removeValue(forKey: key)
            }
            page.clocks["deleted"] = op.hlc
            try page.updateChanges(db, from: old)
            try Self.reindexAfterChange(page, old: old, db: db)
            return
        }
        let hidden = try Self.hiddenFields(page, after: op.hlc, db: db)
        if try Self.hasPendingBody(op.id, db: db), page.body != (page.syncedBody ?? "") {
            try recover(page, db: db)
            result.recovered.append(page.id)
        }
        try Self.purge(op.id, db: db)
        try Self.dropUnsent(op.id, olderThan: op.hlc, db: db)
        try Self.setTombstone(op.id, hlc: op.hlc, hidden: hidden, db: db)
    }

    /// Our unsent rows for a page that are older than a delete that just arrived: the server drops
    /// them (the delete is a floor), and left in the outbox a later edit would coalesce into one
    /// and send its old values again with a new clock, a value the page itself no longer has
    /// (seed 5107: a property set before the delete came back on the server only).
    private static func dropUnsent(_ id: String, olderThan hlc: String, db: Database) throws {
        try db.execute(sql: "DELETE FROM outbox WHERE entity = 'page' AND entityId = ? AND sentAt IS NULL AND hlc < ?", arguments: [id, hlc])
    }

    /// What of `page` is newer than a delete at `d`, as the server will have it (our outbox rows
    /// still go to it).
    static func hiddenFields(_ page: Page, after d: String, db: Database) throws -> [String: HiddenField] {
        var fields = page.syncFields()
        for key in page.clocks.keys where key.hasPrefix(Page.propsPrefix) && fields[key] == nil { fields[key] = .null }
        var hidden: [String: HiddenField] = [:]
        for (key, value) in fields { if let c = page.clocks[key], c > d { hidden[key] = HiddenField(value: value, clock: c) } }
        if let body = hidden["body"], let vv = page.bodyVV { hidden[BodyLineage.field] = HiddenField(value: BodyLineage.encode(vv), clock: body.clock) }
        // The body the server has, if it outlives the delete (it brings it back with the page).
        if let clock = page.syncedClock, clock > d, let body = page.syncedBody { hidden[serverBodyKey] = HiddenField(value: .string(body), clock: clock) }
        let rows = try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? ORDER BY seq", arguments: [page.id])
        for row in rows where row.hlc > d && row.fields["deleted"] == nil {
            for (key, value) in row.fields where key != Page.bodyBaseField {
                if let have = hidden[key], have.clock >= row.hlc { continue }
                hidden[key] = HiddenField(value: value, clock: row.hlc)
            }
        }
        return hidden
    }

    /// Under a tombstone, not a field: the body the server has (`syncedBody`), kept with what
    /// the page comes back with.
    static let serverBodyKey = "_serverBody"

    static func noteServerBody(_ hidden: inout [String: HiddenField], _ body: JSONValue, _ clock: String) {
        guard hidden[serverBodyKey].map({ clock > $0.clock }) ?? true else { return }
        hidden[serverBodyKey] = HiddenField(value: body, clock: clock)
    }

    /// A page whose parent no longer exists: one device moved it under a page
    /// another device deleted for good, so the tombstone missed it (it wasn't
    /// in that subtree there). It would dangle, invisible in every tree. Move
    /// it to the end of the top level as a normal local edit, so the server
    /// and the other devices stop pointing at the deleted parent too. Both
    /// devices may do this; per-field LWW settles on one sort key.
    private nonisolated func rehomeOrphans(db: Database) throws -> [String] {
        // Only a parent deleted for good: a parent we just haven't seen yet (a nearby device
        // made it, or its ops come in a later batch) will still arrive (M9).
        let orphans = try Page.fetchAll(db, sql: """
            SELECT * FROM page WHERE parentId IS NOT NULL AND parentId IN (SELECT id FROM tombstone)
              AND parentId NOT IN (SELECT id FROM page)
            ORDER BY sortKey, id
            """)
        guard !orphans.isEmpty else { return [] }
        let tx = try self.tx(db)
        for old in orphans {
            var page = old
            page.parentId = nil
            if page.kind == .note || page.kind == .collection {
                page.sortKey = try Self.endOfTopLevel(excluding: page.id, db: db)
            }
            try Self.commit(&page, old: old, tx: tx)
        }
        return orphans.map(\.id)
    }

    /// Two devices moved pages under each other at once (A into B here, B into A there): each
    /// move was fine where it was made, together they loop, and the pages fall out of every tree
    /// (M9-c, found by the fuzz). The move that closed the loop (newest `parentId` clock) is
    /// undone to the top level as a local edit; every device picks the same page.
    private nonisolated func breakLoops(_ moved: Set<String>, db: Database) throws -> [String] {
        var broken: [String] = []
        for start in moved.sorted() {
            var chain: [Page] = []
            var seen = Set<String>()
            var cur = try Page.fetchOne(db, key: start)
            while let p = cur, seen.insert(p.id).inserted {
                chain.append(p)
                cur = try p.parentId.flatMap { try Page.fetchOne(db, key: $0) }
            }
            guard let back = cur, let at = chain.firstIndex(where: { $0.id == back.id }) else { continue }
            let loop = chain[at...]
            guard let last = loop.max(by: { ($0.clocks["parentId"] ?? "", $0.id) < ($1.clocks["parentId"] ?? "", $1.id) }) else { continue }
            var page = last
            page.parentId = nil
            if page.kind == .note || page.kind == .collection { page.sortKey = try Self.endOfTopLevel(excluding: page.id, db: db) }
            try Self.commit(&page, old: last, tx: try self.tx(db))
            broken.append(page.id)
        }
        return broken
    }

    /// A conflict's losing version from another device (M3): kept once, by uid.
    private static func applyRevisionOp(_ op: SyncOp, db: Database) throws {
        guard try Int.fetchOne(db, sql: "SELECT 1 FROM revision WHERE uid = ?", arguments: [op.id]) == nil else { return }
        guard var r = RevisionFields.decode(op) else { throw ParkReason.unreadable }
        try r.insert(db)
    }

    /// The common ancestor for a page both devices made on their own: today's
    /// note was made from the daily template on both; the template from the default.
    private nonisolated func implicitBase(_ page: Page, db: Database) throws -> String {
        switch page.kind {
        case .daily:
            guard let iso = page.dailyDate else { return "" }
            return try Self.dailyBody(iso, db: db)
        case .template:
            return page.id == PageID.dailyTemplate ? DailyNotes.defaultTemplate : Self.rowTemplateBody
        default:
            return ""
        }
    }

    /// An unacknowledged (unsent or in-flight) body change for the page.
    private static func hasPendingBody(_ id: String, db: Database) throws -> Bool {
        try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ?", arguments: [id])
            .contains { $0.fields["body"] != nil && $0.fields["deleted"] == nil }
    }

    /// A body of ours that the server will get (sent, not acked yet) and that is newer than `hlc`.
    private static func hasInFlightBody(_ id: String, newerThan hlc: String, db: Database) throws -> Bool {
        try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND sentAt IS NOT NULL AND hlc > ?",
                               arguments: [id, hlc])
            .contains { $0.fields["body"] != nil }
    }

    /// Keeps a body another device may have (a merge base candidate) with its lineage, the last 64 per page.
    static func rememberBody(_ id: String, hlc: String, body: String, vv: BodyLineage.VV?, db: Database) throws {
        let lineage = try vv.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        try db.execute(sql: "INSERT OR IGNORE INTO body_history(pageId, hlc, body, vv) VALUES (?, ?, ?, ?)", arguments: [id, hlc, body, lineage])
        // (A range on the primary key: the 65th newest and older.)
        try db.execute(sql: """
            DELETE FROM body_history WHERE pageId = ? AND hlc <= (SELECT hlc FROM body_history WHERE pageId = ? ORDER BY hlc DESC LIMIT 1 OFFSET 64)
            """, arguments: [id, id])
    }

    /// The bodies another device may have had, with their lineage: merge base candidates.
    static func history(_ id: String, db: Database) throws -> [BodyLineage.Version] {
        try Row.fetchAll(db, sql: "SELECT hlc, body, vv FROM body_history WHERE pageId = ?", arguments: [id]).map { row in
            let vv = (row["vv"] as String?).flatMap { try? JSONDecoder().decode(BodyLineage.VV.self, from: Data($0.utf8)) }
            return BodyLineage.Version(clock: row["hlc"], body: row["body"], vv: vv)
        }
    }

    /// The base for an op whose lineage is unknown (an older client's, or a body made before
    /// M9-c): the body it says it started from if we have it, else a guess from the bodies other
    /// devices had **before** it (a newer one can't be what it was made from); a line counts as
    /// deleted only if our pending edit's own base had it too.
    private nonisolated func legacyBase(_ op: SyncOp, isCreate: Bool, page: Page, root: String, db: Database) throws -> String {
        // A create's only ancestor is what both made it from (today's note: the template).
        if isCreate { return root }
        let fallback = page.syncedClock.map { $0 < op.hlc.description } == true ? page.syncedBody ?? root : root
        guard case .string(let remote)? = op.fields["body"] else { return root }
        var base = try Self.historyBody(op.id, hlc: op.fields[Page.bodyBaseField], db: db)
            ?? Self.mergeBase(op.id, remote: remote, before: op.hlc.description, fallback: fallback, db: db)
        if let mine = try Self.ownBase(op.id, db: db), mine != base {
            base = ParagraphMerge.commonLines(base, mine)
        }
        return base
    }

    /// Whether `merged` lacks a non-blank line `body` has.
    static func dropsLines(of body: String, in merged: String) -> Bool {
        let kept = Set(merged.split(separator: "\n"))
        return body.split(separator: "\n").contains { !kept.contains($0) && !$0.allSatisfy(\.isWhitespace) }
    }

    /// Ours already has `theirs` merged in: our newest unsent body says so too.
    private static func noteLineage(_ id: String, body: String, theirs: BodyLineage.VV, db: Database) throws {
        guard var row = try newestPendingRow(id, db: db), row.sentAt == nil, row.fields["body"] == .string(body) else { return }
        row.fields[BodyLineage.field] = BodyLineage.encode(BodyLineage.union(BodyLineage.decode(row.fields[BodyLineage.field]) ?? [:], theirs))
        try row.update(db)
    }

    /// The base for merging `remote` into our pending edit: of the bodies
    /// other devices are known to have had (and `fallback`, the last server
    /// body), the one with the most lines in common with `remote`, the one it was most likely made
    /// from. `syncedBody` alone can be newer than what the remote's device had
    /// seen (three devices, or a nearby one passing text along), and the merge
    /// would then read lines it never saw as lines it deleted.
    /// The body with that clock, if another device was known to have it (the op's own base, M9).
    static func historyBody(_ id: String, hlc: JSONValue?, db: Database) throws -> String? {
        guard case .string(let clock)? = hlc else { return nil }
        return try String.fetchOne(db, sql: "SELECT body FROM body_history WHERE pageId = ? AND hlc = ?", arguments: [id, clock])
    }

    static func mergeBase(_ id: String, remote: String, before: String, fallback: String, db: Database) throws -> String {
        let history = try String.fetchAll(db, sql: "SELECT body FROM body_history WHERE pageId = ? AND hlc < ? ORDER BY hlc DESC", arguments: [id, before])
        let r = remote.split(separator: "\n", omittingEmptySubsequences: false)
        // Lines in common with `remote` (a line diff): the most wins; on a tie the one that
        // would have `remote` delete the fewest lines; then the newest.
        func score(_ b: String) -> (common: Int, removed: Int) {
            let lines = b.split(separator: "\n", omittingEmptySubsequences: false)
            let removed = ParagraphMerge.lineChanges(lines, r).removed.count
            return (lines.count - removed, removed)
        }
        // A candidate that *is* the remote body would make it "unchanged" and our side win
        // every conflict, though the remote is the newer (two devices would trade their own
        // versions forever): not a base.
        var best = fallback, bestScore = fallback == remote ? (common: -1, removed: Int.max) : score(fallback)
        for candidate in history where candidate != best && candidate != remote {
            let c = score(candidate)
            if c.common > bestScore.common || (c.common == bestScore.common && c.removed < bestScore.removed) {
                best = candidate
                bestScore = c
            }
        }
        return best
    }

    /// The body our pending edit started from: known to others (history), or one of our own
    /// ops still on its way (a create keeps its clock until acked).
    private static func ownBase(_ id: String, db: Database) throws -> String? {
        guard case .string(let clock)? = try newestPendingRow(id, db: db)?.fields[Page.bodyBaseField] else { return nil }
        if let b = try historyBody(id, hlc: .string(clock), db: db) { return b }
        let row = try OutboxRow.fetchOne(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND hlc = ?", arguments: [id, clock])
        if case .string(let b)? = row?.fields["body"] { return b }
        return nil
    }

    /// Our newest unacknowledged op that carries a body.
    private static func newestPendingRow(_ id: String, db: Database) throws -> OutboxRow? {
        try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? ORDER BY seq DESC", arguments: [id])
            .first { $0.fields["body"] != nil }
    }

    /// The body of our newest unacknowledged op that carries one.
    private static func newestPendingBody(_ id: String, db: Database) throws -> String? {
        guard case .string(let b)? = try newestPendingRow(id, db: db)?.fields["body"] else { return nil }
        return b
    }

    /// Removes fields that a newer remote value replaced from our unsent rows.
    private static func strip(_ keys: [String], from id: String, db: Database) throws {
        guard !keys.isEmpty else { return }
        for var row in try OutboxRow.fetchAll(db, sql: """
            SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND sentAt IS NULL
            """, arguments: [id]) {
            // A create keeps its fields: its clock is when the page was made (creates never
            // coalesce), so its older values lose on the server anyway, and a create stripped of
            // `kind` would no longer bring a deleted id back (today's note made again, M2-15).
            if row.fields["kind"] != nil, row.fields["createdAt"] != nil { continue }
            let before = row.fields.count
            for k in keys { row.fields.removeValue(forKey: k) }
            guard row.fields.count != before else { continue }
            if row.fields["body"] == nil {
                row.fields.removeValue(forKey: Page.bodyBaseField)
                row.fields.removeValue(forKey: BodyLineage.field)
            }
            if row.fields.isEmpty { try row.delete(db) } else { try row.update(db) }
        }
    }

    /// The page's rows go; its outbox rows stay and are sent (M9-c): what is newer than the
    /// delete is kept out of sight by the server and every device alike (a nearby device may
    /// have it already), and comes back with a newer create.
    private static func purge(_ id: String, db: Database) throws {
        try deletePageRows(id, db: db)
    }

    /// A page deleted elsewhere while we still had an unsent edit: keep it
    /// (text, icon, settings, properties) as a new top-level note with a new
    /// id, so the tombstone stays final. Its share link stays with the old id.
    private nonisolated func recover(_ page: Page, db: Database) throws {
        let tx = try self.tx(db)
        var copy = page
        try Self.moveProps(&copy, toParent: nil, db: db)
        copy.id = PageID.make(now: tx.now)
        copy.parentId = nil
        copy.sortKey = try Self.endOfTopLevel(excluding: nil, db: db)
        copy.kind = .note
        copy.pinned = false
        copy.createdAt = tx.now
        copy.updatedAt = tx.now
        copy.trashedAt = nil
        copy.dailyDate = nil
        copy.share = nil
        copy.clocks = [:]
        copy.syncedBody = nil
        copy.syncedClock = nil
        try Self.commit(&copy, old: nil, tx: tx)
    }
}

extension Page {
    /// The server has this body (it sent it): it is `syncedBody` if no newer one is known.
    mutating func noteServerBody(_ body: String, _ hlc: String) {
        guard syncedClock.map({ hlc > $0 }) ?? true else { return }
        syncedBody = body
        syncedClock = hlc
    }
}

extension HLC {
    var date: Date { Date(timeIntervalSince1970: Double(wallMs) / 1000) }
}
