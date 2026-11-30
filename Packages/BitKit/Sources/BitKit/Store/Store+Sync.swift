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
        if onServer, row.entity == "page", row.fields["kind"] != nil, row.fields["createdAt"] != nil {
            // The server has our create: an older tombstone of this id is gone there too.
            try db.execute(sql: "DELETE FROM tombstone WHERE id = ? AND hlc < ?", arguments: [row.entityId, row.hlc])
        }
        if onServer, row.entity == "page", case .string(let body)? = row.fields["body"] {
            try db.execute(sql: "UPDATE page SET syncedBody = ?, syncedClock = ? WHERE id = ? AND (syncedClock IS NULL OR syncedClock < ?)",
                           arguments: [body, row.hlc, row.entityId, row.hlc])
            try rememberBody(row.entityId, hlc: row.hlc, body: body, db: db)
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
        /// Pages whose parent was deleted for good (here or elsewhere): moved to the top level.
        var rehomed: [String] = []
    }

    /// Applies remote ops (seq order) and persists `lastSeq` in the same transaction.
    @discardableResult
    func applyRemote(_ ops: [SyncOp], lastSeq: Int?, from source: RemoteSource = .server) async throws -> RemoteResult {
        let result = try await pool.write { [self] db -> RemoteResult in
            var result = RemoteResult()
            for op in ops {
                guard op.entity == "page" || op.entity == "revision", let hlc = HLC(op.hlc) else { continue }
                let now = self.nowMs()
                self.clock.withLock { $0.receive(hlc, now: now) }
                if source == .server, op.device == self.deviceId || (op.device.hasPrefix(Agent.devicePrefix) && Self.isInOutbox(op.opId, db: db)) {
                    // Our own op, seen again (we reconnected before its ack): it is on the server.
                    try Self.removeFromOutbox(op.opId, onServer: true, db: db)
                    continue
                }
                if op.entity == "revision" {
                    try Self.applyRevisionOp(op, db: db)
                } else {
                    try self.applyPageOp(op, hlc: hlc, source: source, db: db, result: &result)
                }
                result.applied += 1
            }
            if result.applied > 0 { result.rehomed = try self.rehomeOrphans(db: db) }
            try Self.setMeta("hlc", self.clock.withLock { $0.last }.description, db: db)
            if let lastSeq { try Self.setMeta(Self.lastSeqKey, String(lastSeq), db: db) }
            return result
        }
        // A merge result is a new local op: let the engine send it.
        if !result.merged.isEmpty || !result.recovered.isEmpty || !result.rehomed.isEmpty { localChangesContinuation.yield() }
        return result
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
    func applySnapshot(_ entities: [SyncSnapshot.Entity], seq: Int) async throws -> RemoteResult {
        var ops: [SyncOp] = []
        for e in entities {
            if e.deleted {
                let hlc = e.clocks["deleted"].flatMap(HLC.init) ?? HLC(wallMs: 0, counter: 0, node: "snapshot")
                ops.append(SyncOp(opId: "snap-\(e.id)-deleted", entity: e.entity, id: e.id, fields: ["deleted": .bool(true)], hlc: hlc, device: "snapshot"))
                continue
            }
            let byClock = Dictionary(grouping: e.fields.keys) { e.clocks[$0] ?? "" }
            for (clock, keys) in byClock.sorted(by: { $0.key < $1.key }) {
                guard let hlc = HLC(clock) else { continue }
                ops.append(SyncOp(opId: "snap-\(e.id)-\(clock)", entity: e.entity, id: e.id,
                                  fields: Dictionary(uniqueKeysWithValues: keys.map { ($0, e.fields[$0]!) }), hlc: hlc, device: "snapshot"))
            }
        }
        // Creates first (ops carrying `kind`), so a page exists before its later field ops.
        // (Revision entities sort among them by clock; they don't need their page.)
        ops.sort { $0.hlc < $1.hlc }
        return try await applyRemote(ops, lastSeq: seq)
    }

    private nonisolated func applyPageOp(_ op: SyncOp, hlc: HLC, source: RemoteSource, db: Database, result: inout RemoteResult) throws {
        let isCreate = op.fields["kind"] != nil && op.fields["createdAt"] != nil
        var resurrected = false
        if let tomb = try String.fetchOne(db, sql: "SELECT hlc FROM tombstone WHERE id = ?", arguments: [op.id]) {
            // Deleted for good. Only a newer full create brings the id back (a daily note opened again).
            // (Not while our own tombstone is on its way: the server applies it after this create.)
            guard isCreate, op.hlc > tomb, !Self.hasPendingTombstone(op.id, db: db) else { return }
            try db.execute(sql: "DELETE FROM tombstone WHERE id = ?", arguments: [op.id])
            resurrected = true
        }
        let local = try Page.fetchOne(db, key: op.id)

        if op.fields["deleted"] == .bool(true) {
            // Older than the page's create (today's note made again after this delete): the
            // newer of the two wins, whichever arrives first (the server does the same).
            if let created = local?.clocks["createdAt"], op.hlc < created { return }
            // Our own create of this id, newer and not acked yet (today's note made again): the
            // server applies it after this tombstone and brings the page back, so keep it (M2-15).
            if local != nil, let create = try Self.pendingCreate(op.id, newerThan: op.hlc, db: db) {
                // As the server will have it: the tombstone (later ops for the old page are
                // ignored there, so here too), then our create, which starts the page over.
                try Self.setTombstone(op.id, hlc: op.hlc, db: db)
                try Self.deletePageRows(op.id, db: db)
                var page = Page(id: op.id, sortKey: "", kind: .note, createdAt: hlc.date)
                try Self.reapplyPending(&page, after: create.hlc, including: true, db: db)
                page.title = PageText.title(fromBody: page.body)
                // What we typed into the old page before making it again survives (M2-15).
                if let local, Set(local.body.split(separator: "\n")).subtracting(page.body.split(separator: "\n")).contains(where: { !$0.allSatisfy(\.isWhitespace) }) {
                    try recover(local, db: db)
                    result.recovered.append(local.id)
                }
                try page.insert(db)
                try Self.reindex(page, db: db)
                return
            }
            if let local {
                if try Self.hasPendingBody(op.id, db: db), local.body != (local.syncedBody ?? "") {
                    try recover(local, db: db)
                    result.recovered.append(local.id)
                }
                try Self.purge(op.id, db: db)
            }
            try Self.setTombstone(op.id, hlc: op.hlc, db: db)
            return
        }

        var page = local ?? Page(id: op.id, sortKey: "", kind: .note, createdAt: hlc.date)
        if resurrected, let local {
            // The server starts the page over from this create (its fields reset), so do we; a
            // page here under its tombstone is our own create waiting for its ack. Our body is
            // kept for the merge below: the server takes the newer body, we merge and send.
            page = Page(id: op.id, sortKey: "", kind: .note, createdAt: hlc.date)
            page.body = local.body
            page.clocks["body"] = local.clocks["body"]
            page.syncedBody = local.syncedBody
            page.syncedClock = local.syncedClock
        }
        var stripped: [String] = []
        for (key, value) in op.fields where key != "body" && key != "deleted" && key != Page.bodyBaseField {
            if let mine = page.clocks[key], mine >= op.hlc { continue }
            page.set(key, value)
            page.clocks[key] = op.hlc
            stripped.append(key)
        }

        var mergedBody: String?
        if case .string(let remoteBody)? = op.fields["body"] {
            let fromPeer = source != .server
            defer { try? Self.rememberBody(op.id, hlc: op.hlc, body: remoteBody, db: db) }
            // The server's copy of a body a peer already gave us (M9-3).
            let seen = try !fromPeer && local != nil && Self.peerBodySeen(op.id, hlc: op.hlc, db: db)
            // A body we had before (that clock is in our history, or is one of our own) that a
            // nearby device passes along late: we already merged or replaced it.
            let stale = try fromPeer && local != nil && page.clocks["body"].map({ op.hlc < $0 }) == true
                && (HLC(op.hlc)?.node == deviceId || Self.historyBody(op.id, hlc: .string(op.hlc), db: db) != nil)
            if stale { /* nothing */ } else if page.clocks["body"] == op.hlc || seen {
                // This very body is here already: nothing to merge. The server has it now.
                if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
                if seen { try db.execute(sql: "DELETE FROM peer_body WHERE pageId = ? AND hlc = ?", arguments: [op.id, op.hlc]) }
            } else {
                let pending = local != nil ? try Self.hasPendingBody(op.id, db: db) : false
                if !pending {
                    if page.clocks["body"].map({ op.hlc > $0 }) ?? true {
                        page.body = remoteBody
                        if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
                        page.clocks["body"] = op.hlc
                        stripped.append("body")
                        if fromPeer { try Self.rememberPeerBody(op.id, hlc: op.hlc, db: db) }
                    }
                } else {
                    // A create's only ancestor is what both made it from (today's note: the template).
                    var base = try isCreate ? implicitBase(page, db: db)
                        : Self.historyBody(op.id, hlc: op.fields[Page.bodyBaseField], db: db)
                        ?? Self.mergeBase(op.id, remote: remoteBody, fallback: page.syncedBody ?? implicitBase(page, db: db), db: db)
                    // A line counts as deleted only if both sides had seen it: with our pending
                    // edit's own base known too, the base is what the two bases share.
                    if !isCreate, let mine = try Self.ownBase(op.id, db: db),
                       mine != base {
                        base = ParagraphMerge.commonLines(base, mine)
                    }
                    let localNewer = page.clocks["body"].map { $0 > op.hlc } ?? false
                    let merge = ParagraphMerge.merge(base: base, local: page.body, remote: remoteBody, winner: localNewer ? .local : .remote)
                    if merge.conflicts > 0 {
                        try Self.keepRevision(pageId: page.id, body: localNewer ? remoteBody : page.body, reason: .sync,
                                              device: localNewer ? op.device : deviceId, tx: tx(db))
                        result.conflicts += merge.conflicts
                    }
                    let localBody = page.body
                    page.body = merge.text
                    if !fromPeer { page.noteServerBody(remoteBody, op.hlc) }
                    if merge.text == remoteBody, !localNewer, try !Self.hasInFlightBody(op.id, newerThan: op.hlc, db: db) {
                        // Nothing of ours is left over and the remote is newer: take it, with its clock.
                        // (The newer side keeps its op, so of two devices that merged to the same
                        // text, exactly one still sends it.)
                        stripped.append("body")
                        page.clocks["body"] = op.hlc
                    } else if localNewer, merge.text == localBody, try Self.newestPendingBody(op.id, db: db) == localBody {
                        // Ours already has everything, and our newer op says so: nothing new to send.
                    } else {
                        // Ours is still in the result (or an in-flight body of ours would replace it
                        // on the server): the result goes out as a new local edit.
                        mergedBody = merge.text
                        if !localNewer { page.clocks["body"] = op.hlc }
                    }
                    result.merged.append(page.id)
                    if fromPeer { try Self.rememberPeerBody(op.id, hlc: op.hlc, db: db) }
                }
            }
        }
        if resurrected {
            // Our edits on their way to the server, newer than this create, land on the page there.
            try Self.reapplyPending(&page, after: op.hlc, including: false, db: db)
        }
        page.title = PageText.title(fromBody: page.body)
        if page.clocks["body"] == op.hlc || local == nil { page.updatedAt = max(page.updatedAt, hlc.date) }

        if let local {
            try page.updateChanges(db, from: local)
        } else {
            try page.insert(db)
        }
        try Self.reindexAfterChange(page, old: local, db: db)
        try Self.strip(stripped, from: op.id, db: db)

        if let mergedBody {
            // The merge result is a new local edit, newer than both sides.
            let tx = try self.tx(db)
            try Self.enqueue(entity: "page", id: page.id, fields: ["body": .string(mergedBody), Page.bodyBaseField: .string(op.hlc)], tx: tx)
            try db.execute(sql: "UPDATE page SET clocks = json_set(clocks, '$.body', ?) WHERE id = ?", arguments: [tx.hlc.description, page.id])
        }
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

    /// A conflict's losing version from another device (M3): kept once, by uid.
    private static func applyRevisionOp(_ op: SyncOp, db: Database) throws {
        guard var r = RevisionFields.decode(op),
              try Int.fetchOne(db, sql: "SELECT 1 FROM revision WHERE uid = ?", arguments: [op.id]) == nil else { return }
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

    /// Keeps a body another device is known to have had (a merge base candidate), the last 64 per page.
    static func rememberBody(_ id: String, hlc: String, body: String, db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO body_history(pageId, hlc, body) VALUES (?, ?, ?)", arguments: [id, hlc, body])
        try db.execute(sql: """
            DELETE FROM body_history WHERE pageId = ? AND hlc NOT IN (SELECT hlc FROM body_history WHERE pageId = ? ORDER BY hlc DESC LIMIT 64)
            """, arguments: [id, id])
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

    static func mergeBase(_ id: String, remote: String, fallback: String, db: Database) throws -> String {
        let history = try String.fetchAll(db, sql: "SELECT body FROM body_history WHERE pageId = ? ORDER BY hlc DESC", arguments: [id])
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

    private static func pendingCreate(_ id: String, newerThan hlc: String, db: Database) throws -> OutboxRow? {
        try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND hlc > ? ORDER BY seq", arguments: [id, hlc])
            .first { $0.fields["kind"] != nil && $0.fields["createdAt"] != nil }
    }

    /// Our unacked rows for a page, from `after` on (`including` it), applied per field by clock.
    private static func reapplyPending(_ page: inout Page, after hlc: String, including: Bool, db: Database) throws {
        for row in try OutboxRow.fetchAll(db, sql: """
            SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND hlc \(including ? ">=" : ">") ? ORDER BY seq
            """, arguments: [page.id, hlc]) {
            for (key, value) in row.fields where key != "deleted" && key != Page.bodyBaseField {
                guard page.clocks[key].map({ row.hlc > $0 }) ?? true else { continue }
                page.set(key, value)
                page.clocks[key] = row.hlc
            }
        }
    }

    private static func hasPendingTombstone(_ id: String, db: Database) -> Bool {
        ((try? OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ?", arguments: [id])) ?? [])
            .contains { $0.fields["deleted"] == .bool(true) }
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

    /// A body a nearby device gave us (M9-3), so the server's later copy is a no-op.
    static func rememberPeerBody(_ id: String, hlc: String, db: Database) throws {
        try db.execute(sql: "INSERT OR IGNORE INTO peer_body(pageId, hlc, at) VALUES (?, ?, ?)", arguments: [id, hlc, Date()])
    }

    private static func peerBodySeen(_ id: String, hlc: String, db: Database) throws -> Bool {
        try Int.fetchOne(db, sql: "SELECT 1 FROM peer_body WHERE pageId = ? AND hlc = ?", arguments: [id, hlc]) != nil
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
            if row.fields["body"] == nil { row.fields.removeValue(forKey: Page.bodyBaseField) }
            if row.fields.isEmpty { try row.delete(db) } else { try row.update(db) }
        }
    }

    private static func purge(_ id: String, db: Database) throws {
        try deletePageRows(id, db: db)
        // Sent rows stay until acked: if the page comes back (a newer create), the server
        // applies them after it, and so does `applyPageOp`.
        try db.execute(sql: "DELETE FROM outbox WHERE entity = 'page' AND entityId = ? AND sentAt IS NULL", arguments: [id])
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
