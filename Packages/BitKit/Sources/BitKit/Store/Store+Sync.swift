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
extension Store {

    public static let lastSeqKey = "lastSeq"

    // MARK: - Sending

    /// Outbox rows to push, oldest first. `includeInFlight` on (re)connect: rows
    /// sent before but never acked go again (the server dedupes by opId).
    public nonisolated func pendingOps(includeInFlight: Bool, limit: Int = 200) -> [OutboxRow] {
        (try? pool.read { db in
            try OutboxRow.fetchAll(db, sql: """
                SELECT * FROM outbox \(includeInFlight ? "" : "WHERE sentAt IS NULL") ORDER BY seq LIMIT ?
                """, arguments: [limit])
        }) ?? []
    }

    public nonisolated var outboxCount: Int {
        (try? pool.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") }) ?? 0
    }

    /// Marks rows as in flight; they are never coalesced into again (M1-2).
    public func markSent(_ opIds: [String]) async throws {
        guard !opIds.isEmpty else { return }
        try await pool.write { db in
            for id in opIds {
                try db.execute(sql: "UPDATE outbox SET sentAt = ? WHERE opId = ?", arguments: [Date(), id])
            }
        }
    }

    /// The server has these ops (or rejected them for good): drop them. A
    /// page body op that got a seq becomes the page's `syncedBody`.
    public func acknowledge(_ acks: [SyncAck]) async throws {
        guard !acks.isEmpty else { return }
        try await pool.write { db in
            for ack in acks {
                guard let row = try OutboxRow.fetchOne(db, sql: "SELECT * FROM outbox WHERE opId = ?", arguments: [ack.opId]) else { continue }
                try db.execute(sql: "DELETE FROM outbox WHERE opId = ?", arguments: [ack.opId])
                if ack.error == nil, row.entity == "page", case .string(let body)? = row.fields["body"] {
                    try db.execute(sql: "UPDATE page SET syncedBody = ? WHERE id = ?", arguments: [body, row.entityId])
                }
            }
        }
    }

    // MARK: - Meta

    /// A small local setting kept in the store (e.g. a scratch store's sync credentials).
    public nonisolated func meta(_ key: String) -> String? {
        (try? pool.read { db in try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [key]) }) ?? nil
    }

    /// Meta keys starting with `prefix`.
    public nonisolated func metaKeys(prefix: String) -> [String] {
        (try? pool.read { db in try String.fetchAll(db, sql: "SELECT key FROM meta WHERE key LIKE ? ESCAPE '\\'",
                                                         arguments: [prefix.replacingOccurrences(of: "_", with: "\\_") + "%"]) }) ?? []
    }

    public nonisolated func setMeta(_ key: String, _ value: String?) {
        try? pool.write { db in
            if let value {
                try db.execute(sql: "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [key, value])
            } else {
                try db.execute(sql: "DELETE FROM meta WHERE key = ?", arguments: [key])
            }
        }
    }

    // MARK: - Receiving

    public nonisolated var lastSeq: Int {
        (try? pool.read { db in try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [Self.lastSeqKey]) })
            .flatMap { $0 }.flatMap(Int.init) ?? 0
    }

    public struct RemoteResult: Sendable, Equatable {
        public var applied = 0
        /// Pages whose body was merged with an unsent local edit.
        public var merged: [String] = []
        /// Paragraph conflicts (each kept a losing version as a revision).
        public var conflicts = 0
        /// Pages re-created because a tombstone arrived over an unsent edit.
        public var recovered: [String] = []
        /// Pages whose parent was deleted for good (here or elsewhere): moved to the top level.
        public var rehomed: [String] = []
    }

    /// Applies remote ops (seq order) and persists `lastSeq` in the same transaction.
    @discardableResult
    public func applyRemote(_ ops: [SyncOp], lastSeq: Int?) async throws -> RemoteResult {
        let result = try await pool.write { [self] db -> RemoteResult in
            var result = RemoteResult()
            for op in ops {
                guard op.entity == "page" || op.entity == "revision", let hlc = HLC(op.hlc) else { continue }
                self.clock.withLock { $0.receive(hlc) }
                if op.device == self.deviceId {
                    // Our own op, seen again (we reconnected before its ack): it is on the server.
                    if let row = try OutboxRow.fetchOne(db, sql: "SELECT * FROM outbox WHERE opId = ?", arguments: [op.opId]) {
                        try db.execute(sql: "DELETE FROM outbox WHERE opId = ?", arguments: [op.opId])
                        if case .string(let body)? = row.fields["body"] {
                            try db.execute(sql: "UPDATE page SET syncedBody = ? WHERE id = ?", arguments: [body, row.entityId])
                        }
                    }
                    continue
                }
                if op.entity == "revision" {
                    try Self.applyRevisionOp(op, db: db)
                } else {
                    try self.applyPageOp(op, hlc: hlc, db: db, result: &result)
                }
                result.applied += 1
            }
            if result.applied > 0 { result.rehomed = try self.rehomeOrphans(db: db) }
            try db.execute(sql: "INSERT INTO meta(key, value) VALUES ('hlc', ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                           arguments: [self.clock.withLock { $0.last }.description])
            if let lastSeq {
                try db.execute(sql: "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [Self.lastSeqKey, String(lastSeq)])
            }
            return result
        }
        // A merge result is a new local op: let the engine send it.
        if !result.merged.isEmpty || !result.recovered.isEmpty || !result.rehomed.isEmpty { localChangesContinuation.yield() }
        return result
    }

    /// One entity of the server snapshot: its latest fields and each field's clock.
    public struct SnapshotEntity: Codable, Sendable {
        public var entity: String
        public var id: String
        public var fields: [String: JSONValue]
        public var clocks: [String: String]
        public var deleted: Bool
    }

    /// Bootstraps from the server's snapshot (a new device, or one that fell
    /// behind compaction): each entity is applied as ops grouped by clock, so
    /// the same LWW and merge rules hold as for live ops.
    @discardableResult
    public func applySnapshot(_ entities: [SnapshotEntity], seq: Int) async throws -> RemoteResult {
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

    private nonisolated func applyPageOp(_ op: SyncOp, hlc: HLC, db: Database, result: inout RemoteResult) throws {
        let isCreate = op.fields["kind"] != nil && op.fields["createdAt"] != nil
        if let tomb = try String.fetchOne(db, sql: "SELECT hlc FROM tombstone WHERE id = ?", arguments: [op.id]) {
            // Deleted for good. Only a newer full create brings the id back (a daily note opened again).
            guard isCreate, op.hlc > tomb else { return }
            try db.execute(sql: "DELETE FROM tombstone WHERE id = ?", arguments: [op.id])
        }
        let local = try Page.fetchOne(db, key: op.id)

        if op.fields["deleted"] == .bool(true) {
            if let local {
                if try Self.hasPendingBody(op.id, db: db), local.body != (local.syncedBody ?? "") {
                    try recover(local, db: db)
                    result.recovered.append(local.id)
                }
                try Self.purge(op.id, db: db)
            }
            try db.execute(sql: "INSERT INTO tombstone(id, hlc) VALUES (?, ?) ON CONFLICT(id) DO UPDATE SET hlc = excluded.hlc",
                           arguments: [op.id, op.hlc])
            return
        }

        var page = local ?? Page(id: op.id, parentId: nil, sortKey: "", kind: .note, body: "", title: "", icon: nil,
                                  iconColor: nil, font: nil, width: nil, printTemplate: nil, pinned: false, createdAt: hlc.date, updatedAt: hlc.date,
                                  trashedAt: nil, dailyDate: nil, clocks: [:], syncedBody: nil)
        var stripped: [String] = []
        for (key, value) in op.fields where key != "body" && key != "deleted" {
            if let mine = page.clocks[key], mine >= op.hlc { continue }
            page.set(key, value)
            page.clocks[key] = op.hlc
            stripped.append(key)
        }

        var mergedBody: String?
        if case .string(let remoteBody)? = op.fields["body"] {
            let pending = local != nil ? try Self.hasPendingBody(op.id, db: db) : false
            if !pending {
                if page.clocks["body"].map({ op.hlc > $0 }) ?? true {
                    page.body = remoteBody
                    page.syncedBody = remoteBody
                    page.clocks["body"] = op.hlc
                    stripped.append("body")
                }
            } else {
                let base = try page.syncedBody ?? implicitBase(page, db: db)
                let localNewer = page.clocks["body"].map { $0 > op.hlc } ?? false
                let merge = ParagraphMerge.merge(base: base, local: page.body, remote: remoteBody, winner: localNewer ? .local : .remote)
                if merge.conflicts > 0 {
                    let tick = clock.withLock { $0.tick() }
                    try Self.keepRevision(pageId: page.id, body: localNewer ? remoteBody : page.body, reason: "sync",
                                          device: localNewer ? op.device : deviceId, tx: Tx(db: db, hlc: tick, device: deviceId, now: Date()))
                    result.conflicts += merge.conflicts
                }
                page.body = merge.text
                page.syncedBody = remoteBody
                if merge.text != remoteBody { mergedBody = merge.text } else { stripped.append("body") }
                if !localNewer { page.clocks["body"] = op.hlc }
                result.merged.append(page.id)
            }
        }
        page.title = PageText.title(fromBody: page.body)
        if page.clocks["body"] == op.hlc || local == nil { page.updatedAt = max(page.updatedAt, hlc.date) }

        if let local {
            try page.updateChanges(db, from: local)
        } else {
            try page.insert(db)
        }
        if local?.body != page.body { try Self.reindex(page, db: db) }
        try Self.strip(stripped, from: op.id, db: db)

        if let mergedBody {
            // The merge result is a new local edit, newer than both sides.
            let tick = clock.withLock { $0.tick() }
            let tx = Tx(db: db, hlc: tick, device: deviceId, now: Date())
            try Self.enqueue(entity: "page", id: page.id, fields: ["body": .string(mergedBody)], tx: tx)
            try db.execute(sql: "UPDATE page SET clocks = json_set(clocks, '$.body', ?) WHERE id = ?", arguments: [tick.description, page.id])
        }
    }

    /// A page whose parent no longer exists: one device moved it under a page
    /// another device deleted for good, so the tombstone missed it (it wasn't
    /// in that subtree there). It would dangle, invisible in every tree. Move
    /// it to the end of the top level as a normal local edit, so the server
    /// and the other devices stop pointing at the deleted parent too. Both
    /// devices may do this; per-field LWW settles on one sort key.
    private nonisolated func rehomeOrphans(db: Database) throws -> [String] {
        let orphans = try Page.fetchAll(db, sql: """
            SELECT * FROM page WHERE parentId IS NOT NULL AND parentId NOT IN (SELECT id FROM page)
            ORDER BY sortKey, id
            """)
        guard !orphans.isEmpty else { return [] }
        let tick = clock.withLock { $0.tick() }
        let tx = Tx(db: db, hlc: tick, device: deviceId, now: Date())
        for old in orphans {
            var page = old
            page.parentId = nil
            if page.kind == .note || page.kind == .collection {
                page.sortKey = FractionalIndex.between(try Self.siblingKeys(parentId: nil, excluding: page.id, db: db).last?.key, nil)
            }
            try Self.commit(&page, old: old, tx: tx)
        }
        return orphans.map(\.id)
    }

    /// A conflict's losing version from another device (M3): kept once, by uid.
    private static func applyRevisionOp(_ op: SyncOp, db: Database) throws {
        guard case .string(let pageId)? = op.fields["pageId"], case .string(let body)? = op.fields["body"] else { return }
        if try Int.fetchOne(db, sql: "SELECT 1 FROM revision WHERE uid = ?", arguments: [op.id]) != nil { return }
        var at = Date()
        if case .number(let ms)? = op.fields["at"] { at = Date(timeIntervalSince1970: ms / 1000) }
        var reason = "sync"
        if case .string(let r)? = op.fields["reason"] { reason = r }
        var device = op.device
        if case .string(let d)? = op.fields["device"] { device = d }
        var r = RevisionRow(id: nil, pageId: pageId, body: body, at: at, device: device, reason: reason, uid: op.id)
        try r.insert(db)
    }

    /// The common ancestor for a page both devices made on their own: today's
    /// note was made from the daily template on both; the template from the default.
    private nonisolated func implicitBase(_ page: Page, db: Database) throws -> String {
        switch page.kind {
        case .daily:
            guard let iso = page.dailyDate else { return "" }
            let template = try String.fetchOne(db, sql: "SELECT body FROM page WHERE id = ?", arguments: [PageID.dailyTemplate])
            return PageText.normalizedBody(DailyNotes.body(for: iso, template: template ?? DailyNotes.defaultTemplate))
        case .template:
            return DailyNotes.defaultTemplate
        default:
            return ""
        }
    }

    /// An unacknowledged (unsent or in-flight) body change for the page.
    private static func hasPendingBody(_ id: String, db: Database) throws -> Bool {
        try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox WHERE entity = 'page' AND entityId = ?", arguments: [id])
            .contains { $0.fields["body"] != nil && $0.fields["deleted"] == nil }
    }

    /// Removes fields that a newer remote value replaced from our unsent rows.
    private static func strip(_ keys: [String], from id: String, db: Database) throws {
        guard !keys.isEmpty else { return }
        for var row in try OutboxRow.fetchAll(db, sql: """
            SELECT * FROM outbox WHERE entity = 'page' AND entityId = ? AND sentAt IS NULL
            """, arguments: [id]) {
            let before = row.fields.count
            for k in keys { row.fields.removeValue(forKey: k) }
            guard row.fields.count != before else { continue }
            if row.fields.isEmpty { try row.delete(db) } else { try row.update(db) }
        }
    }

    private static func purge(_ id: String, db: Database) throws {
        for sql in ["DELETE FROM page WHERE id = ?", "DELETE FROM link WHERE sourceId = ?", "DELETE FROM task WHERE pageId = ?",
                    "DELETE FROM revision WHERE pageId = ?", "DELETE FROM outbox WHERE entity = 'page' AND entityId = ?"] {
            try db.execute(sql: sql, arguments: [id])
        }
    }

    /// A page deleted elsewhere while we still had an unsent edit: keep the
    /// text as a new top-level page (a new id, so the tombstone stays final).
    private nonisolated func recover(_ page: Page, db: Database) throws {
        let tick = clock.withLock { $0.tick() }
        let tx = Tx(db: db, hlc: tick, device: deviceId, now: Date())
        let last = try String.fetchOne(db, sql: """
            SELECT max(sortKey) FROM page WHERE parentId IS NULL AND kind IN ('note', 'collection') AND trashedAt IS NULL
            """)
        var copy = Page(id: PageID.make(now: tx.now), parentId: nil, sortKey: FractionalIndex.between(last, nil), kind: .note,
                        body: page.body, title: page.title, icon: page.icon, iconColor: page.iconColor, font: page.font,
                        width: page.width, printTemplate: page.printTemplate, pinned: false, createdAt: tx.now, updatedAt: tx.now, trashedAt: nil, dailyDate: nil,
                        clocks: [:], syncedBody: nil)
        try Self.commit(&copy, old: nil, tx: tx)
    }
}

extension HLC {
    var date: Date { Date(timeIntervalSince1970: Double(wallMs) / 1000) }
}

extension Page {
    /// Sets one synced field from its op value (`syncFields()` in reverse).
    mutating func set(_ key: String, _ value: JSONValue) {
        func str() -> String? { if case .string(let s) = value { return s }; return nil }
        func date() -> Date? { if case .number(let n) = value { return Date(timeIntervalSince1970: n / 1000) }; return nil }
        switch key {
        case "parentId": parentId = str()
        case "sortKey": sortKey = str() ?? sortKey
        case "kind": kind = str().flatMap(PageKind.init(rawValue:)) ?? kind
        case "body": body = str() ?? body
        case "icon": icon = str()
        case "iconColor": iconColor = str()
        case "font": font = str()
        case "width": width = str()
        case "printTemplate": printTemplate = str()
        case "pinned": if case .bool(let b) = value { pinned = b }
        case "createdAt": createdAt = date() ?? createdAt
        case "trashedAt": trashedAt = date()
        case "dailyDate": dailyDate = str()
        case "schema": schema = value == .null ? nil : value.decode([PropDef].self)
        case "views": views = value == .null ? nil : value.decode([CollectionView].self)
        case "share": share = str()
        case "propOrder": propOrder = value == .null ? nil : value.decode([String].self)
        default:
            if key.hasPrefix("props.") {
                let k = String(key.dropFirst(6))
                if let v = PropValue(json: value) { props[k] = v } else { props.removeValue(forKey: k) }
            }
        }
    }
}
