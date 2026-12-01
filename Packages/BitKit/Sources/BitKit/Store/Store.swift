import Foundation
import GRDB
import Synchronization

public enum StoreError: Error, Sendable {
    case notFound
    case invalidMove
}

/// The local database (PLAN §16.1): GRDB on SQLite in WAL mode.
///
/// - Every mutation writes the page **and** an `outbox` op in the same
///   transaction (PLAN §4), so M2 only has to send the outbox.
/// - Writes are async and never block the UI. Reads are synchronous and safe
///   from the main thread (WAL readers never wait for the writer).
/// - The UI listens with `ValueObservation` (`observe…` methods), delivered on
///   the main actor.
public actor Store {

    nonisolated let pool: DatabasePool
    /// This device's node id in HLCs and ops.
    public nonisolated let deviceId: String
    nonisolated let clock: Mutex<HybridClock>
    /// Milliseconds since 1970 for HLCs (a test can make the clock deterministic).
    nonisolated let nowMs: @Sendable () -> UInt64
    /// Yields after every local write (the sync engine sends the outbox).
    /// Each read is a stream of its own: the engine's loop is cancelled on
    /// every `stop()`, and cancelling an `AsyncStream`'s consumer finishes the
    /// stream for good, so one shared stream went quiet after the iPhone's
    /// first trip to the background.
    nonisolated var localChanges: AsyncStream<Void> { localChangesContinuation.stream() }
    nonisolated let localChangesContinuation = LocalChanges()
    /// The body clock each page's last agent body write left (asks-3): a burst goes on while it's still the page's.
    nonisolated let agentBodies = AgentBodies()

    public init(url: URL) throws {
        try self.init(url: url, device: nil, nowMs: nil)
    }

    /// `device` and `nowMs` are for tests: a fixed node id and a simulated
    /// clock make a seeded run reproducible.
    init(url: URL, device fixedDevice: String?, nowMs: (@Sendable () -> UInt64)?) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var config = Configuration()
        config.foreignKeysEnabled = false
        pool = try DatabasePool(path: url.path, configuration: config)
        try Schema.migrator.migrate(pool)
        let (device, last) = try pool.write { db -> (String, String?) in
            let device: String
            if let d = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'device'") {
                device = d
            } else {
                device = fixedDevice ?? String(UUID().uuidString.prefix(8)).lowercased()
                try db.execute(sql: "INSERT INTO meta(key, value) VALUES ('device', ?)", arguments: [device])
            }
            return (device, try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'hlc'"))
        }
        deviceId = device
        let now = nowMs ?? { UInt64(Date().timeIntervalSince1970 * 1000) }
        self.nowMs = now
        var c = HybridClock(node: device)
        // A clock that went backwards (or a restore) must not reorder our own edits.
        if let last, let hlc = HLC(last) { c.receive(hlc, now: now()) }
        clock = Mutex(c)
    }

    /// Opens an existing database for reading only (the `bit` command line
    /// tool while the app isn't running, M8-1): no migration, no writes; WAL
    /// lets it read while the app writes. Writing through it throws.
    public init(readOnlyURL url: URL) throws {
        var config = Configuration()
        config.readonly = true
        config.foreignKeysEnabled = false
        pool = try DatabasePool(path: url.path, configuration: config)
        let device = try pool.read { db in try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'device'") } ?? "readonly"
        deviceId = device
        nowMs = { UInt64(Date().timeIntervalSince1970 * 1000) }
        clock = Mutex(HybridClock(node: device))
    }

    /// The database file this store opened.
    public nonisolated var url: URL { URL(fileURLWithPath: pool.path) }

    /// `~/Library/Application Support/bit/bit.sqlite` (the app's container on iOS).
    public static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("bit", isDirectory: true).appendingPathComponent("bit.sqlite")
    }

    // MARK: - Transactions

    /// One write transaction with a fresh HLC. The tick happens inside the
    /// transaction, so HLC order equals commit order.
    struct Tx {
        let db: Database
        let hlc: HLC
        let device: String
        let now: Date
        let agentBodies: AgentBodies
        /// Written by an agent (M8-2): its ops carry `agent-<name>`.
        var isAgent: Bool { device.hasPrefix(Agent.devicePrefix) }
    }

    /// The agent whose writes run in this task (M8-2): every store write
    /// inside `Store.$agent.withValue("claude-code") { … }` is an op with the
    /// device id `agent-claude-code`, and keeps a revision (reason `agent`)
    /// before it changes a body.
    @TaskLocal public static var agent: String?

    func write<T: Sendable>(_ body: @escaping @Sendable (Tx) throws -> T) async throws -> T {
        let device = Self.agent.map(Agent.deviceId) ?? deviceId
        let result = try await pool.write { [self] db in try body(self.tx(db, device: device)) }
        localChangesContinuation.yield()
        return result
    }

    /// A `Tx` inside an open write transaction: the HLC ticks here and is
    /// persisted with it (M1-1).
    nonisolated func tx(_ db: Database, device: String? = nil) throws -> Tx {
        let now = nowMs()
        let hlc = clock.withLock { $0.tick(now: now) }
        try Self.setMeta("hlc", hlc.description, db: db)
        return Tx(db: db, hlc: hlc, device: device ?? deviceId, now: Date(timeIntervalSince1970: Double(now) / 1000), agentBodies: agentBodies)
    }

    /// Saves `page` (new or changed from `old`), stamps the changed fields'
    /// clocks, appends the op to the outbox and reindexes a changed body.
    static func commit(_ page: inout Page, old: Page?, tx: Tx) throws {
        let after = page.syncFields()
        let before = old?.syncFields() ?? [:]
        var changed = after.filter { before[$0.key] != $0.value }
        // A property removed: `props.<key>: null` (its clock stays, so an older set loses).
        for key in before.keys where after[key] == nil { changed[key] = .null }
        guard !changed.isEmpty else { return }
        // An agent's change to a body keeps the body before it (M8-2), so Revert To undoes it;
        // a burst of its changes keeps one, the body from before the burst (asks-3).
        if tx.isAgent, let old, old.body != page.body {
            if !old.body.isEmpty, try !continuesAgentBurst(old, tx: tx) {
                try keepRevision(pageId: page.id, body: old.body, reason: .agent, device: tx.device, tx: tx)
            }
            tx.agentBodies.wrote(page.id, device: tx.device, clock: tx.hlc.description)
        }
        if changed["body"] != nil {
            // The body this edit started from (M9) and its lineage (M9-c): other devices merge from
            // the newest body both had. A new page's body was made from nothing.
            let lineage = old.map { BodyLineage.full($0.bodyVV, $0.clocks["body"]) } ?? [:]
            page.bodyVV = lineage
            changed[BodyLineage.field] = BodyLineage.encode(lineage)
            if let base = old?.clocks["body"] { changed[Page.bodyBaseField] = .string(base) }
        }
        for key in changed.keys where key != BodyLineage.field && key != Page.bodyBaseField { page.clocks[key] = tx.hlc.description }
        if let old {
            try page.updateChanges(tx.db, from: old)
        } else {
            try page.insert(tx.db)
        }
        try enqueue(entity: "page", id: page.id, fields: changed, tx: tx)
        try reindexAfterChange(page, old: old, db: tx.db)
    }

    /// Appends an op, merging it into the newest unsent op for the same entity
    /// (body saves while typing would otherwise pile up). Merged fields take the
    /// newer HLC, which only makes our own latest write a little later. An
    /// agent's op never merges with yours (or yours with its): each says who wrote it.
    /// A page row of ours older than the page's last delete (a page made again since).
    private static func olderThanDelete(_ row: OutboxRow, db: Database) throws -> Bool {
        guard row.entity == "page",
              let floor = try String.fetchOne(db.cachedStatement(sql: "SELECT json_extract(clocks, '$.deleted') FROM page WHERE id = ?"),
                                              arguments: [row.entityId]) else { return false }
        return row.hlc < floor
    }

    static func enqueue(entity: String, id: String, fields: [String: JSONValue], tx: Tx) throws {
        if var last = try OutboxRow.fetchOne(tx.db, sql: """
            SELECT * FROM outbox WHERE entity = ? AND entityId = ? ORDER BY seq DESC LIMIT 1
            """, arguments: [entity, id]), last.sentAt == nil, last.device == tx.device, last.fields["deleted"] == nil,
            !(last.fields["kind"] != nil && last.fields["createdAt"] != nil), !(fields["kind"] != nil && fields["createdAt"] != nil),
            try !olderThanDelete(last, db: tx.db) {
            // Never into a tombstone or a create, and a create never into another row: a create
            // keeps the clock of when the page was made (a newer one brings a deleted id back,
            // M2-15), and a page made again after a delete (today's note opened again) must reach
            // the server as a create of its own, not inside the delete. Nor into a row older than
            // the page's last delete: its values are gone from the page, and a newer clock would
            // send them again (seed 5107).
            // A body's base stays the first edit's (the row's body grew from it).
            let base = last.fields["body"] != nil ? last.fields[Page.bodyBaseField] : fields[Page.bodyBaseField]
            // The coalesced body includes everything either row's body was made from.
            let lineage = [last.fields[BodyLineage.field], fields[BodyLineage.field]].compactMap(BodyLineage.decode)
            last.fields.merge(fields) { _, new in new }
            last.fields[Page.bodyBaseField] = base
            if !lineage.isEmpty { last.fields[BodyLineage.field] = BodyLineage.encode(lineage.reduce([:], BodyLineage.union)) }
            last.hlc = tx.hlc.description
            last.createdAt = tx.now
            try last.update(tx.db)
            if entity == "page" {
                // Keep the page's clocks equal to the op that will carry them.
                try fixClocks(id: id, keys: last.fields.keys.filter { $0 != Page.bodyBaseField && $0 != BodyLineage.field }, hlc: tx.hlc, db: tx.db)
            }
            return
        }
        try OutboxRow(seq: nil, opId: UUID().uuidString.lowercased(), entity: entity, entityId: id, fields: fields,
                      hlc: tx.hlc.description, device: tx.device, createdAt: tx.now, sentAt: nil).insert(tx.db)
    }

    private static func fixClocks(id: String, keys: [String], hlc: HLC, db: Database) throws {
        guard var page = try Page.fetchOne(db, key: id) else { return }
        let old = page
        for k in keys { page.clocks[k] = hlc.description }
        try page.updateChanges(db, from: old)
    }

    static func reindex(_ page: Page, db: Database) throws {
        // Korean search forms (delete + insert, so the FTS triggers see both).
        if let rowid = try Int64.fetchOne(db, sql: "SELECT rowid FROM page WHERE id = ?", arguments: [page.id]) {
            let forms = PageText.searchForms(page.body)
            try db.execute(sql: "DELETE FROM page_search WHERE rowid = ?", arguments: [rowid])
            try db.execute(sql: "INSERT INTO page_search(rowid, noSpace, choseong) VALUES (?, ?, ?)",
                           arguments: [rowid, forms.noSpace, forms.choseong])
        }
        try db.execute(sql: "DELETE FROM task WHERE pageId = ?", arguments: [page.id])
        let (links, tasks) = PageText.index(page.body)
        try writeLinks(page, bodyLinks: links, db: db)
        for t in tasks {
            try db.execute(sql: "INSERT INTO task(pageId, line, text, due, checked, repeats) VALUES (?, ?, ?, ?, ?, ?)",
                           arguments: [page.id, t.line, t.text, t.due, t.checked, t.repeats])
        }
    }

    /// What a saved change needs indexed again: a new body everything; new
    /// properties the links they make (page links, Tags, M6-5/M6-6); a
    /// collection's renamed or retyped link or Tags column its rows' links.
    static func reindexAfterChange(_ page: Page, old: Page?, db: Database) throws {
        if old?.body != page.body {
            try reindex(page, db: db)
        } else if let old, old.props != page.props, mayLink(old.props) || mayLink(page.props) {
            try reindexLinks(page, db: db)
        }
        if page.kind == .collection, let old, linkColumns(old.schema) != linkColumns(page.schema) {
            for row in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE parentId = ? AND props != '{}'", arguments: [page.id]) {
                try reindexLinks(row, db: db)
            }
        }
    }

    /// The link index of one page (body and properties), without the rest.
    static func reindexLinks(_ page: Page, db: Database) throws {
        try writeLinks(page, bodyLinks: PageText.index(page.body).links, db: db)
    }

    private static func writeLinks(_ page: Page, bodyLinks: [PageText.LinkRef], db: Database) throws {
        try db.execute(sql: "DELETE FROM link WHERE sourceId = ?", arguments: [page.id])
        var schema: [PropDef]?
        if !page.props.isEmpty, let parent = page.parentId,
           let row = try Row.fetchOne(db, sql: "SELECT kind, schema FROM page WHERE id = ?", arguments: [parent]),
           row["kind"] as String? == PageKind.collection.rawValue {
            schema = (row["schema"] as String?).flatMap { try? JSONDecoder().decode([PropDef].self, from: Data($0.utf8)) } ?? []
        }
        for l in bodyLinks + propertyLinks(page.props, schema: schema) {
            try db.execute(sql: "INSERT INTO link(sourceId, target, kind, line, context) VALUES (?, ?, ?, ?, ?)",
                           arguments: [page.id, l.target, l.kind.rawValue, l.line, l.context])
        }
    }

    /// Links a page's properties make: each page a page-link property points
    /// to (kind `page`, a negative line, the property's name as context, so
    /// backlinks can say which), and each Tags value (kind `tag`). `schema`:
    /// a row's columns (values read as their type, named by them).
    static func propertyLinks(_ props: [String: PropValue], schema: [PropDef]?) -> [PageText.LinkRef] {
        var out: [PageText.LinkRef] = []
        var line = -1
        let defs = schema.map { Dictionary($0.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
        for (key, stored) in props.sorted(by: { $0.key < $1.key }) {
            let def = defs?[key]
            if defs != nil && def == nil { continue }     // a value the schema doesn't show
            let name = def?.name ?? key
            let v = def.map { stored.coerced(to: $0.type) } ?? stored
            if v.type == .page {
                var seen = Set<String>()
                for ref in v.pageRefs where seen.insert(ref.id).inserted {
                    out.append(.init(target: ref.id, kind: .page, line: line, context: name))
                }
                line -= 1
            } else if PageTags.isTagsProperty(name) {
                var seen = Set<String>()
                for t in PageTags.values(v) where seen.insert(t.lowercased()).inserted {
                    out.append(.init(target: t.lowercased(), kind: .tag, line: -1, context: t))
                }
            }
        }
        return out
    }

    /// Properties that may make links (a page link, a multi-select that may be Tags).
    private static func mayLink(_ props: [String: PropValue]) -> Bool {
        props.contains { $0.value.type == .page || $0.value.type == .multiSelect || PageTags.isTagsProperty($0.key) }
    }

    /// A schema's columns that make links, as what matters for the index.
    private static func linkColumns(_ schema: [PropDef]?) -> [String] {
        (schema ?? []).filter { $0.type == .page || PageTags.isTagsProperty($0.name) }.map { "\($0.key)\u{0}\($0.name)\u{0}\($0.type.rawValue)" }
    }

    static func fetch(_ id: String, _ db: Database) throws -> Page {
        guard let p = try Page.fetchOne(db, key: id) else { throw StoreError.notFound }
        return p
    }

    @discardableResult
    func modify(_ id: String, _ change: @escaping @Sendable (inout Page, Tx) throws -> Void) async throws -> Page {
        try await write { tx in
            let old = try Self.fetch(id, tx.db)
            var page = old
            try change(&page, tx)
            try Self.commit(&page, old: old, tx: tx)
            return page
        }
    }

    // MARK: - Creating

    /// Creates a page at the end of `parentId`'s children (or right after `afterId`).
    @discardableResult
    public func createPage(title: String = "", body: String? = nil, parentId: String? = nil,
                           after afterId: String? = nil, kind: PageKind = .note) async throws -> Page {
        try await write { tx in
            let siblings = try Self.siblingKeys(parentId: parentId, excluding: nil, db: tx.db)
            let key: String
            if let afterId, let i = siblings.firstIndex(where: { $0.id == afterId }) {
                key = FractionalIndex.between(siblings[i].key, i + 1 < siblings.count ? siblings[i + 1].key : nil)
            } else {
                key = FractionalIndex.between(siblings.last?.key, nil)
            }
            let text = PageText.normalizedBody(body ?? (title.isEmpty ? "" : "# \(title)\n"))
            var page = Page(id: PageID.make(now: tx.now), parentId: parentId, sortKey: key, kind: kind, body: text, createdAt: tx.now)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// File ▸ Duplicate: a copy of a page (or a collection's definition) right
    /// after it, titled "<title> copy", with its properties, icon and Aa
    /// settings. Not its subpages or rows, not its pin, share link or history.
    /// Daily notes and the template can't be duplicated (nil).
    @discardableResult
    public func duplicate(_ id: String) async throws -> Page? {
        try await write { tx in
            let original = try Self.fetch(id, tx.db)
            guard original.kind == .note || original.kind == .collection else { return nil }
            let siblings = try Self.siblingKeys(parentId: original.parentId, excluding: nil, db: tx.db)
            let i = siblings.firstIndex { $0.id == id }
            let key = FractionalIndex.between(i.map { siblings[$0].key } ?? siblings.last?.key,
                                              i.flatMap { $0 + 1 < siblings.count ? siblings[$0 + 1].key : nil })
            let title = original.title.isEmpty ? "" : original.title + " copy"
            let body = PageText.normalizedBody(PageText.body(original.body, withTitle: title))
            var page = Page(id: PageID.make(now: tx.now), parentId: original.parentId, sortKey: key, kind: original.kind,
                            body: body, createdAt: tx.now)
            page.icon = original.icon
            page.iconColor = original.iconColor
            page.font = original.font
            page.width = original.width
            page.printTemplate = original.printTemplate
            page.props = original.props
            page.propOrder = original.propOrder
            page.schema = original.schema
            page.views = original.views
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    // MARK: - Editing

    /// Saves an edited body (debounced by the editor). Derives the title,
    /// restores the title's `#`, reindexes, and keeps a revision at most every
    /// 30 minutes of editing (a safety net, PLAN §2).
    @discardableResult
    public func updateBody(_ id: String, body: String) async throws -> Page {
        try await modify(id) { page, tx in
            let previous = page.body
            guard page.setBody(body, now: tx.now), !tx.isAgent else { return }
            let lastRevision = try Date.fetchOne(tx.db, sql: "SELECT max(at) FROM revision WHERE pageId = ?", arguments: [page.id])
            if !previous.isEmpty, lastRevision.map({ tx.now.timeIntervalSince($0) > 30 * 60 }) ?? true {
                var r = RevisionRow(id: nil, pageId: page.id, body: previous, at: tx.now, device: tx.device, reason: Revision.Reason.edit.rawValue)
                try r.insert(tx.db)
            }
        }
    }

    /// Keeps a version that lost a merge (PLAN §4) or is about to be replaced.
    /// A conflict's loser also goes to the other devices (M3).
    public func addRevision(_ id: String, body: String, reason: Revision.Reason) async throws {
        try await write { tx in try Self.keepRevision(pageId: id, body: body, reason: reason, device: tx.device, tx: tx) }
    }

    /// How long an agent's burst of body changes keeps one revision (asks-3).
    static let agentBurst: TimeInterval = 10 * 60

    /// An agent's body change that continues its burst (asks-3, the Worker's `Writer.setBody`
    /// does the same): the page's newest revision is this agent's, under `agentBurst` old, and
    /// nobody else changed the body since the agent last did (its body clock is still the
    /// agent's last write here). That revision already holds the body from before the burst.
    static func continuesAgentBurst(_ old: Page, tx: Tx) throws -> Bool {
        guard let clock = old.clocks["body"], tx.agentBodies.lastWrite(old.id, device: tx.device) == clock,
              let newest = try RevisionRow.fetchOne(tx.db, sql: "SELECT * FROM revision WHERE pageId = ? ORDER BY at DESC, id DESC LIMIT 1",
                                                    arguments: [old.id]) else { return false }
        return newest.reason == Revision.Reason.agent.rawValue && newest.device == tx.device
            && tx.now.timeIntervalSince(newest.at) < agentBurst
    }

    static func keepRevision(pageId: String, body: String, reason: Revision.Reason, device: String, tx: Tx) throws {
        var r = RevisionRow(id: nil, pageId: pageId, body: body, at: tx.now, device: device, reason: reason.rawValue)
        if reason.syncs {
            // A merge's loser is named by its text (M9): two devices that both merge the same
            // two versions (a nearby device and the server) keep one revision, not two. So is
            // the body before an agent's edit (soak): agents on two devices editing the same
            // version kept it twice, two identical entries in Revert To.
            let named = reason == .sync || reason == .agent
            let uid = reason == .sync ? PageID.syncRevision(pageId: pageId, body: body)
                : reason == .agent ? PageID.agentRevision(pageId: pageId, body: body) : UUID().uuidString.lowercased()
            if named, try Int.fetchOne(tx.db, sql: "SELECT 1 FROM revision WHERE uid = ?", arguments: [uid]) != nil { return }
            r.uid = uid
            try OutboxRow(seq: nil, opId: UUID().uuidString.lowercased(), entity: "revision", entityId: uid,
                          fields: RevisionFields.encode(r),
                          hlc: tx.hlc.description, device: tx.device, createdAt: tx.now, sentAt: nil).insert(tx.db)
        }
        try r.insert(tx.db)
    }

    /// Restores a revision as the current body (the current body becomes a revision first).
    public func restoreRevision(_ pageId: String, revision: Int64) async throws {
        try await modify(pageId) { page, tx in
            guard let rev = try RevisionRow.fetchOne(tx.db, key: revision) else { return }
            var keep = RevisionRow(id: nil, pageId: page.id, body: page.body, at: tx.now, device: tx.device, reason: Revision.Reason.restore.rawValue)
            try keep.insert(tx.db)
            page.setBody(rev.body, now: tx.now)
        }
    }

    /// Renames a page by rewriting its first line (the title *is* the first line).
    public func rename(_ id: String, to title: String) async throws {
        try await modify(id) { page, tx in page.setBody(PageText.body(page.body, withTitle: title), now: tx.now) }
    }

    /// Ticks or unticks the task on `line` (0-based) of a page's body.
    public func toggleTask(_ id: String, line: Int) async throws {
        try await modify(id) { page, tx in
            guard let edit = EditCommands.toggleTask(in: page.body, line: line) else { return }
            page.setBody(edit, now: tx.now)
        }
    }

    public func setPinned(_ id: String, _ pinned: Bool) async throws {
        try await modify(id) { page, _ in page.pinned = pinned }
    }

    /// Icon symbol and color (Q-P). `nil` resets to the default.
    public func setIcon(_ id: String, symbol: String?, color: String?) async throws {
        try await modify(id) { page, _ in
            page.icon = symbol
            page.iconColor = color
        }
    }

    /// Per-page "Aa" settings, one at a time (nil = the default), so a change
    /// synced in meanwhile to the other one isn't written back over.
    public func setFont(_ id: String, _ font: String?) async throws {
        try await modify(id) { page, _ in page.font = font }
    }

    public func setWidth(_ id: String, _ width: String?) async throws {
        try await modify(id) { page, _ in page.width = width }
    }

    /// The print template (M3); nil = the default for the page's kind.
    public func setPrintTemplate(_ id: String, _ template: String?) async throws {
        try await modify(id) { page, _ in page.printTemplate = template }
    }

    // MARK: - Tree

    struct SiblingKey: Sendable { let id: String; let key: String }

    static func siblingKeys(parentId: String?, excluding: String?, db: Database) throws -> [SiblingKey] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, sortKey FROM page WHERE parentId IS ? AND trashedAt IS NULL
              AND kind IN ('note', 'collection') AND id IS NOT ? ORDER BY sortKey, id
            """, arguments: [parentId, excluding])
        return rows.map { SiblingKey(id: $0["id"], key: $0["sortKey"]) }
    }

    /// Moves a page under `parentId` (nil = top level) at `index` among its new siblings.
    public func move(_ id: String, toParent parentId: String?, index: Int) async throws {
        try await modify(id) { page, tx in
            // No cycles: the new parent can't be the page or one of its descendants.
            if let parentId {
                let descendants = try Self.subtree(id, db: tx.db)
                if descendants.contains(parentId) { throw StoreError.invalidMove }
            }
            let siblings = try Self.siblingKeys(parentId: parentId, excluding: id, db: tx.db)
            let i = max(0, min(index, siblings.count))
            var lower = i > 0 ? siblings[i - 1].key : nil
            var upper = i < siblings.count ? siblings[i].key : nil
            if let l = lower, let u = upper, l >= u {
                // Equal keys (two offline creates): fall back to appending after the lower one.
                upper = nil
                lower = siblings.last?.key
            }
            try Self.moveProps(&page, toParent: parentId, db: tx.db)
            page.parentId = parentId
            page.sortKey = FractionalIndex.between(lower, upper)
        }
    }

    /// Properties follow a move (your OK): a row keys its values by its
    /// collection's columns, a loose page by name. Out of a collection,
    /// column keys become names; into one, names become its columns.
    static func moveProps(_ page: inout Page, toParent parentId: String?, db: Database) throws {
        guard page.parentId != parentId else { return }
        func schema(_ pid: String?) throws -> [PropDef]? {
            guard let pid, let p = try Page.fetchOne(db, key: pid), p.kind == .collection else { return nil }
            return p.schema ?? []
        }
        let old = try schema(page.parentId)
        let new = try schema(parentId)
        page.props = rekey(page.props, from: old, to: new)
        // Out of a collection: the columns' order becomes the page's own (3-2).
        if let old, new == nil {
            let names = old.map(\.name).filter { page.props[$0] != nil }
            page.propOrder = names.isEmpty ? nil : names
        }
    }

    /// Property keys when a page leaves one collection and/or joins another.
    static func rekey(_ props: [String: PropValue], from old: [PropDef]?, to new: [PropDef]?) -> [String: PropValue] {
        var props = props
        for def in old ?? [] {
            guard let v = props.removeValue(forKey: def.key) else { continue }
            if props[def.name] == nil { props[def.name] = v.coerced(to: def.type) }
        }
        for def in new ?? [] where props[def.key] == nil {
            guard let k = props.keys.first(where: { $0.caseInsensitiveCompare(def.name) == .orderedSame }) else { continue }
            props[def.key] = props.removeValue(forKey: k)!.coerced(to: def.type)
        }
        return props
    }

    /// A sort key after every live top-level page.
    static func endOfTopLevel(excluding id: String?, db: Database) throws -> String {
        FractionalIndex.between(try siblingKeys(parentId: nil, excluding: id, db: db).last?.key, nil)
    }

    /// The page and all its descendants (ids), trashed or not. (`UNION`: it ends even if moves
    /// made on two devices at once left a loop, which sync breaks, M9-c.)
    static func subtree(_ id: String, db: Database) throws -> [String] {
        try String.fetchAll(db, sql: """
            WITH RECURSIVE t(id) AS (SELECT ? UNION SELECT page.id FROM page JOIN t ON page.parentId = t.id)
            SELECT id FROM t
            """, arguments: [id])
    }

    /// Moves a page and its children to the Trash (30 days, Q26). The whole
    /// subtree gets the same `trashedAt`, so Restore brings back exactly it.
    public func trash(_ id: String) async throws {
        try await write { tx in
            let stamp = tx.now
            for pid in try Self.subtree(id, db: tx.db) {
                let old = try Self.fetch(pid, tx.db)
                guard old.trashedAt == nil else { continue }
                var page = old
                page.trashedAt = stamp
                try Self.commit(&page, old: old, tx: tx)
            }
        }
    }

    public func restore(_ id: String) async throws {
        try await write { tx in
            let top = try Self.fetch(id, tx.db)
            guard let stamp = top.trashedAt else { return }
            for pid in try Self.subtree(id, db: tx.db) {
                let old = try Self.fetch(pid, tx.db)
                guard let t = old.trashedAt, abs(t.timeIntervalSince(stamp)) < 0.001 else { continue }
                var page = old
                page.trashedAt = nil
                // A parent that is still in the Trash: come back at the top level.
                if pid == id, let parent = page.parentId,
                   try Page.fetchOne(tx.db, key: parent).map({ $0.trashedAt != nil }) ?? true {
                    page.parentId = nil
                    page.sortKey = try Self.endOfTopLevel(excluding: id, db: tx.db)
                }
                try Self.commit(&page, old: old, tx: tx)
            }
        }
    }

    /// Deletes a trashed subtree for good. The op is a tombstone (`deleted: true`).
    public func deleteForever(_ id: String) async throws {
        try await write { tx in
            for pid in try Self.subtree(id, db: tx.db) {
                try Self.deletePageRows(pid, db: tx.db)
                try Self.enqueue(entity: "page", id: pid, fields: ["deleted": .bool(true)], tx: tx)
                try Self.setTombstone(pid, hlc: tx.hlc.description, db: tx.db)
            }
        }
    }

    /// A page and what is derived from it or kept for it (links, tasks, revisions).
    static func deletePageRows(_ id: String, db: Database) throws {
        for sql in ["DELETE FROM page WHERE id = ?", "DELETE FROM link WHERE sourceId = ?", "DELETE FROM task WHERE pageId = ?",
                    // Synced versions stay (hidden), as on the server: every device keeps the same set,
                    // and today's note made again after a delete has them, as a new device would (M9).
                    "DELETE FROM revision WHERE pageId = ? AND uid IS NULL", "DELETE FROM body_history WHERE pageId = ?",
                    "DELETE FROM peer_body WHERE pageId = ?"] {
            try db.execute(sql: sql, arguments: [id])
        }
    }

    /// A field kept out of sight under a tombstone: its value and clock (M9-c).
    struct HiddenField: Codable, Sendable, Equatable {
        var value: JSONValue
        var clock: String
    }

    /// Deleted for good at `hlc` (M2-15). The delete is a **floor** (M9-c, the same rule as the
    /// server's): every field older than it is gone; fields newer than it (`hidden`) are kept
    /// out of sight, and a create newer than the delete brings the page back with them.
    static func setTombstone(_ id: String, hlc: String, hidden: [String: HiddenField] = [:], db: Database) throws {
        let json = hidden.isEmpty ? nil : String(decoding: try JSONEncoder().encode(hidden), as: UTF8.self)
        // (Not an upsert: its conflict clause would override the peer trigger's own.)
        try db.execute(sql: "UPDATE tombstone SET hlc = ?, hidden = ? WHERE id = ?", arguments: [hlc, json, id])
        if db.changesCount == 0 {
            try db.execute(sql: "INSERT INTO tombstone(id, hlc, hidden) VALUES (?, ?, ?)", arguments: [id, hlc, json])
        }
    }

    /// The tombstone of `id`: its clock and what it keeps out of sight.
    static func tombstone(_ id: String, db: Database) throws -> (hlc: String, hidden: [String: HiddenField])? {
        guard let row = try Row.fetchOne(db, sql: "SELECT hlc, hidden FROM tombstone WHERE id = ?", arguments: [id]) else { return nil }
        let hidden = (row["hidden"] as String?).flatMap { try? JSONDecoder().decode([String: HiddenField].self, from: Data($0.utf8)) } ?? [:]
        return (row["hlc"], hidden)
    }

    /// Making `page` (a fixed id: today's note, a row template) again after it was deleted for
    /// good: the delete stays its floor, and what the tombstone kept comes back as the server
    /// keeps it (a create carries every field but properties, so those).
    static func reviving(_ page: inout Page, db: Database) throws {
        guard let tomb = try tombstone(page.id, db: db) else { return }
        try db.execute(sql: "DELETE FROM tombstone WHERE id = ?", arguments: [page.id])
        page.clocks["deleted"] = tomb.hlc
        for (key, f) in tomb.hidden where key.hasPrefix(Page.propsPrefix) { page.set(key, f.value) }
    }

    public func purgeTrash(olderThan days: Int) async throws {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        let ids = try await pool.read { db in
            try String.fetchAll(db, sql: """
                SELECT id FROM page WHERE trashedAt IS NOT NULL AND trashedAt < ?
                  AND (parentId IS NULL OR parentId NOT IN (SELECT id FROM page WHERE trashedAt IS NOT NULL))
                """, arguments: [cutoff])
        }
        for id in ids { try await deleteForever(id) }
    }

    // MARK: - Daily notes

    /// Today's (or any day's) note, created from the template if it doesn't exist.
    /// Its id is derived from the date, so creating it on two devices is a no-op merge.
    @discardableResult
    public func dailyPage(_ iso: String, locale: Locale = DailyNotes.titleLocale) async throws -> Page {
        let id = PageID.daily(iso)
        if let p = page(id), p.trashedAt == nil { return p }
        return try await write { tx in
            if let existing = try Page.fetchOne(tx.db, key: id) {
                guard existing.trashedAt != nil else { return existing }
                var page = existing
                page.trashedAt = nil
                try Self.commit(&page, old: existing, tx: tx)
                return page
            }
            // Opened again after being deleted for good: a newer full create brings the id back.
            var page = Page(id: id, sortKey: iso, kind: .daily, body: try Self.dailyBody(iso, locale: locale, db: tx.db),
                            createdAt: tx.now, dailyDate: iso)
            try Self.reviving(&page, db: tx.db)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// The daily template page (D17), created on first use.
    public func dailyTemplate() async throws -> Page {
        if let p = page(PageID.dailyTemplate) { return p }
        return try await write { tx in
            if let p = try Page.fetchOne(tx.db, key: PageID.dailyTemplate) { return p }
            var page = Page(id: PageID.dailyTemplate, sortKey: "0", kind: .template, body: DailyNotes.defaultTemplate, createdAt: tx.now)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// The daily template's body (D17), when this device has the template page.
    static func templateBody(_ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT body FROM page WHERE id = ?", arguments: [PageID.dailyTemplate])
    }

    /// A new daily note's body. Two devices that make the same day on their
    /// own write the same text, the base of their merge (`implicitBase`).
    static func dailyBody(_ iso: String, locale: Locale = DailyNotes.titleLocale, db: Database) throws -> String {
        PageText.normalizedBody(DailyNotes.body(for: iso, template: try templateBody(db) ?? DailyNotes.defaultTemplate, locale: locale))
    }

    // MARK: - Reads (synchronous, any thread)

    public nonisolated func page(_ id: String) -> Page? {
        try? pool.read { db in try Page.fetchOne(db, key: id) }
    }

    public nonisolated func summary(_ id: String) -> PageSummary? {
        try? pool.read { db in
            try PageSummary.fetchOne(db, sql: "SELECT \(PageSummary.columns) FROM page WHERE id = ?", arguments: [id])
        }
    }

    /// Every live page except the template, in sibling order.
    public nonisolated func summaries() -> [PageSummary] {
        (try? pool.read { db in try Self.fetchSummaries(db) }) ?? []
    }

    static func fetchSummaries(_ db: Database) throws -> [PageSummary] {
        try PageSummary.fetchAll(db, sql: """
            SELECT \(PageSummary.columns) FROM page WHERE trashedAt IS NULL AND kind != 'template'
            ORDER BY sortKey, id
            """)
    }

    /// Live pages and their parents, for building paths ("Essays › On writing slowly").
    public nonisolated func ancestors(of id: String) -> [PageSummary] {
        (try? pool.read { db -> [PageSummary] in
            var result: [PageSummary] = []
            var current = try PageSummary.fetchOne(db, sql: "SELECT \(PageSummary.columns) FROM page WHERE id = ?", arguments: [id])
            var guardCount = 0
            while let parent = current?.parentId, guardCount < 64 {
                current = try PageSummary.fetchOne(db, sql: "SELECT \(PageSummary.columns) FROM page WHERE id = ?", arguments: [parent])
                if let c = current { result.insert(c, at: 0) }
                guardCount += 1
            }
            return result
        }) ?? []
    }

    public nonisolated func pagesForExport() -> [Page] {
        (try? pool.read { db in
            try Page.fetchAll(db, sql: "SELECT * FROM page WHERE trashedAt IS NULL AND kind NOT IN ('template', 'search') ORDER BY sortKey, id")
        }) ?? []
    }

    public nonisolated func revisions(_ id: String) -> [Revision] {
        (try? pool.read { db in
            try RevisionRow.fetchAll(db, sql: "SELECT * FROM revision WHERE pageId = ? ORDER BY at DESC LIMIT 50", arguments: [id])
                .map { Revision(id: $0.id ?? 0, body: $0.body, at: $0.at, reason: .init(rawValue: $0.reason), device: $0.device) }
        }) ?? []
    }

    nonisolated func outbox() -> [OutboxRow] {
        (try? pool.read { db in try OutboxRow.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY seq") }) ?? []
    }

    /// Search for quick open (PLAN §16.1): FTS5 trigram for terms of 3+
    /// characters, a plain LIKE for shorter ones (trigram can't index them;
    /// 2-syllable Korean words are common). Korean (M3-2): a term with Hangul
    /// ignores spacing (할수있다 finds 할 수 있다) and a 초성 term (ㄷㅋ) matches
    /// syllable initials, both through the `page_search` shadow index.
    /// Title hits first, then recent.
    public nonisolated func search(_ query: String, limit: Int = 50) -> [SearchResult] {
        (try? pool.read { db in try Self.search(query, limit: limit, db: db) }) ?? []
    }

    /// `search` in one read (a saved search's live results observe it, M6-8).
    static func search(_ query: String, limit: Int, db: Database) throws -> [SearchResult] {
        let all = PageText.nfc(query).split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        // `#tag` (M6-6): the inline tag or a Tags property value (any case; `#a` also finds `#a/b`).
        let tags = all.filter { $0.hasPrefix("#") && $0.count > 1 }.map { String($0.dropFirst()).lowercased() }
        let terms = all.filter { !$0.hasPrefix("#") }
        guard !terms.isEmpty || !tags.isEmpty else { return [] }
        func like(_ t: String) -> String {
            "%" + t.lowercased().replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_") + "%"
        }
        var long: [String] = []
        var conditions = ["page.trashedAt IS NULL", "page.kind NOT IN ('template', 'search')"]
        var args: [any DatabaseValueConvertible] = []
        var tagConditions: [String] = []
        var tagArgs: [any DatabaseValueConvertible] = []
        for t in tags {
            tagConditions.append("page.id IN (SELECT sourceId FROM link WHERE kind = 'tag' AND (target = ? OR substr(target, 1, ?) = ?))")
            tagArgs += [t, t.unicodeScalars.count + 1, t + "/"]
        }
        conditions += tagConditions
        args += tagArgs
        for t in terms {
            if PageText.isChoseong(t) {
                conditions.append("page.rowid IN (SELECT rowid FROM page_search_fts WHERE choseong LIKE ?)")
                args.append("%" + t + "%")
            } else if PageText.hasHangul(t) {
                // (FTS5's LIKE takes no ESCAPE: drop the wildcards instead.)
                conditions.append("page.rowid IN (SELECT rowid FROM page_search_fts WHERE noSpace LIKE ?)")
                args.append("%" + t.lowercased().filter { $0 != "%" && $0 != "_" } + "%")
            } else if t.count >= 3 {
                long.append(t)
            } else {
                conditions.append("(page.title LIKE ? ESCAPE '\\' OR page.body LIKE ? ESCAPE '\\')")
                args.append(like(t))
                args.append(like(t))
            }
        }
        var sql = "SELECT page.id, page.body, page.title FROM page"
        if !long.isEmpty {
            sql += " JOIN page_fts ON page_fts.rowid = page.rowid"
            conditions.insert("page_fts MATCH ?", at: 2)
            args.insert(long.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " "), at: 0)
        }
        sql += " WHERE " + conditions.joined(separator: " AND ") + " ORDER BY page.updatedAt DESC LIMIT 400"
        let rows: [(String, String, String)] = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args)).map { ($0["id"], $0["body"], $0["title"]) }
        // Property values match too (M4, 3-4): every term somewhere in the page's properties.
        let propRows: [(String, String, String, String)] = terms.isEmpty ? [] : try Row.fetchAll(db, sql: """
                SELECT id, body, title, props FROM page WHERE trashedAt IS NULL AND kind NOT IN ('template', 'search') AND props != '{}'
                  AND \((terms.map { _ in "lower(props) LIKE ? ESCAPE '\\'" } + tagConditions.map { $0.replacingOccurrences(of: "page.id", with: "id") })
                        .joined(separator: " AND "))
                ORDER BY updatedAt DESC LIMIT 100
                """, arguments: StatementArguments(terms.map(like) + tagArgs)).map { ($0["id"], $0["body"], $0["title"], $0["props"]) }
        // Only the matches' summaries (perf audit): every page's took half a 5,000-page search.
        let ids = Array(Set(rows.map(\.0) + propRows.map(\.0)))
        let summaries = ids.isEmpty ? [:] : Dictionary(try PageSummary.fetchAll(db, sql: """
            SELECT \(PageSummary.columns) FROM page WHERE trashedAt IS NULL AND kind != 'template'
              AND id IN (\(ids.map { _ in "?" }.joined(separator: ",")))
            """, arguments: StatementArguments(ids)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var results: [SearchResult] = []
        var seen = Set(rows.map(\.0))
        for (id, _, title, json) in propRows where !seen.contains(id) {
            guard let s = summaries[id] else { continue }
            seen.insert(id)
            // The snippet names the matching property: "Author: 한강".
            let props = (try? JSONDecoder().decode([String: PropValue].self, from: Data(json.utf8))) ?? [:]
            let schema = try schema(forRow: id, db: db)
            let hit = props.first { k, v in !Page.isHidden(k) && terms.contains { v.display.localizedCaseInsensitiveContains($0) } }
            let name = hit.map { k, _ in schema?.first { $0.key == k }?.name ?? k }
            let snippet = hit.map { "\(name!): \($0.value.display)" } ?? ""
            results.append(SearchResult(summary: s, snippet: snippet, titleMatch: !terms.isEmpty && terms.allSatisfy { PageText.looseRange(of: $0, in: title) != nil }))
        }
        // A body hit's snippet is made only if it's among the results kept (perf audit: up to 400 were made).
        var bodies: [String: String] = [:]
        for (id, body, title) in rows {
            guard let s = summaries[id] else { continue }
            let titleMatch = !terms.isEmpty && terms.allSatisfy { PageText.looseRange(of: $0, in: title) != nil }
            if !titleMatch { bodies[id] = body }
            results.append(SearchResult(summary: s, snippet: "", titleMatch: titleMatch))
        }
        // Stable: title matches first, otherwise keep recency.
        var kept = Array((results.filter(\.titleMatch) + results.filter { !$0.titleMatch }).prefix(limit))
        let needle = terms.max(by: { $0.count < $1.count }) ?? tags.first.map { "#" + $0 } ?? ""
        for i in kept.indices { if let body = bodies[kept[i].id] { kept[i].snippet = PageText.snippet(body, matching: needle) } }
        return kept
    }
}

// MARK: - Observation

/// A running observation. Cancel it (or let it go) to stop.
public final class StoreObservation: Sendable {
    /// Holds what runs: letting it go stops it too.
    private let stop: @Sendable () -> Void
    init(_ stop: @escaping @Sendable () -> Void) { self.stop = stop }
    public func cancel() { stop() }
}

/// What `observeDaily` runs: the observation for the current day, swapped
/// when the day changes.
private final class DailyObservation: Sendable {
    let running = Mutex<AnyDatabaseCancellable?>(nil)
    let dayChanged = Mutex<Token?>(nil)

    /// A NotificationCenter observer token (removable from any thread).
    struct Token: @unchecked Sendable { let observer: any NSObjectProtocol }

    func cancel() {
        if let token = dayChanged.withLock({ $0.take() }) { NotificationCenter.default.removeObserver(token.observer) }
        running.withLock { $0.take()?.cancel() }
    }

    deinit { cancel() }
}

/// A table an observed fetch reads (`Store.observe(reading:)`).
///
/// An observation is told about every commit that changes one of its tables: any row, any
/// column. The tables are declared, never worked out from what a fetch happened to read, so a
/// fetch that reads a table only on some paths (a row's first image looks its blob up only when
/// the row isn't cached) can't lose sight of it. What makes this safe is that no fetch reads a
/// table it doesn't declare: `ObservationTests` runs every observed fetch with GRDB recording
/// what it selects, and fails on a table that isn't declared.
enum ObservedTable: String, Sendable, CaseIterable {
    case page, task, link, blob, meta, outbox
    case pageSearch = "page_search"

    /// The search indexes that this table's triggers keep in step with it, in the same
    /// transaction: a fetch that reads one of them is reading the table.
    var indexes: [String] {
        switch self {
        case .page: ["page_fts"]
        case .pageSearch: ["page_search_fts"]
        default: []
        }
    }
}

extension Store {

    /// `fetch` now and after every commit that changes one of `tables`, on the main actor.
    /// With `immediately` false, the first fetch runs off the main thread and
    /// arrives a moment later (a screen draws first, perf audit).
    ///
    /// The fetch after a commit runs on a reader, off the writer: a write returns as soon as
    /// it is committed, however many screens are watching and however much they read. (When
    /// the region was worked out from each fetch, GRDB had to run every live fetch on the
    /// writer inside every commit: a cell edit in a 5,000-row collection took a second.)
    /// Nothing is missed: the tables are whole and declared (`ObservedTable`), the value is
    /// read after the commit that caused it, and GRDB fetches again when another commit
    /// lands meanwhile, so the last value delivered is always the database's.
    @MainActor
    func observe<T: Sendable & Equatable>(reading tables: [ObservedTable], _ fetch: @escaping @Sendable (Database) throws -> T,
                                          immediately: Bool = true, onChange: @escaping @MainActor (T) -> Void) -> StoreObservation {
        let c = start(tables, fetch, immediately: immediately, onChange: onChange)
        return StoreObservation { c.cancel() }
    }

    /// `observe` for a fetch that depends on the day (Today, Overdue, the
    /// journal): it runs again with the new `today` when the day changes, so
    /// no screen has to subscribe again at midnight.
    @MainActor
    func observeDaily<T: Sendable & Equatable>(reading tables: [ObservedTable],
                                               _ fetch: @escaping @Sendable (Database, _ today: String) throws -> T,
                                               immediately: Bool = true,
                                               onChange: @escaping @MainActor (T) -> Void) -> StoreObservation {
        let daily = DailyObservation()
        let begin: @MainActor @Sendable (DailyObservation) -> Void = { [self] daily in
            let today = DailyNotes.today()
            daily.running.withLock { $0 = nil }
            let c = start(tables, { db in try fetch(db, today) }, immediately: immediately, onChange: onChange)
            daily.running.withLock { $0 = c }
        }
        begin(daily)
        let token = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak daily] _ in
            MainActor.assumeIsolated { if let daily { begin(daily) } }
        }
        daily.dayChanged.withLock { $0 = DailyObservation.Token(observer: token) }
        return StoreObservation { daily.cancel() }
    }

    /// Tests see every observation that starts: its tables and its fetch (`ObservationTests`).
    nonisolated(unsafe) static var onObservationStart: (@Sendable (_ tables: [ObservedTable], _ fetch: @escaping @Sendable (Database) throws -> any Sendable) -> Void)?

    @MainActor
    private func start<T: Sendable & Equatable>(_ tables: [ObservedTable], _ fetch: @escaping @Sendable (Database) throws -> T, immediately: Bool,
                                                onChange: @escaping @MainActor (T) -> Void) -> AnyDatabaseCancellable {
        Self.onObservationStart?(tables) { db in try fetch(db) }
        let regions: [any DatabaseRegionConvertible] = tables.map { Table<Row>($0.rawValue) }
        let observation = ValueObservation.tracking(regions: regions, fetch: fetch).removeDuplicates()
        let failed: @Sendable (Error) -> Void = { error in print("bit: observation failed: \(error)") }
        if immediately { return observation.start(in: pool, scheduling: .immediate, onError: failed, onChange: onChange) }
        return observation.start(in: pool, scheduling: .mainActor, onError: failed, onChange: onChange)
    }

    /// `PageSummary.columns` of a table aliased `alias` (`p.id, p.parentId, …`).
    static func summaryColumns(_ alias: String) -> String {
        PageSummary.columns.split(separator: ",").map { "\(alias)." + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
    }

    /// Every live page except the template (tree, pinned, journal).
    @MainActor
    public func observeSummaries(_ onChange: @escaping @MainActor ([PageSummary]) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in try Store.fetchSummaries(db) }, onChange: onChange)
    }

    @MainActor
    public func observePage(_ id: String, _ onChange: @escaping @MainActor (Page?) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in try Page.fetchOne(db, key: id) }, onChange: onChange)
    }

    /// Pages linking to `id` (in their text or a page-link property, M6-5),
    /// plus pages mentioning `date` (for daily notes).
    @MainActor
    public func observeBacklinks(_ id: String, date: String?, _ onChange: @escaping @MainActor ([Backlink]) -> Void) -> StoreObservation {
        observe(reading: [.page, .link], { db in try Self.fetchBacklinks(id, date: date, db) }, onChange: onChange)
    }

    public nonisolated func backlinks(_ id: String, date: String? = nil) -> [Backlink] {
        (try? pool.read { db in try Self.fetchBacklinks(id, date: date, db) }) ?? []
    }

    static func fetchBacklinks(_ id: String, date: String?, _ db: Database) throws -> [Backlink] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(Self.summaryColumns("p")),
                   l.context, l.line
            FROM link l JOIN page p ON p.id = l.sourceId
            WHERE p.trashedAt IS NULL AND p.id != ? AND p.kind != 'template'
              AND ((l.kind = 'page' AND l.target = ?) OR (l.kind = 'date' AND l.target = ?))
            ORDER BY p.updatedAt DESC, l.line
            """, arguments: [id, id, date ?? "\u{0}"])
        return try rows.map { row in
            Backlink(source: try PageSummary(row: row), context: row["context"], line: row["line"])
        }
    }

    /// Recently edited pages (not daily notes), with a preview.
    @MainActor
    public func observeRecent(limit: Int = 12, _ onChange: @escaping @MainActor ([RecentPage]) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in
            try Row.fetchAll(db, sql: """
                SELECT \(PageSummary.columns), body, updatedAt FROM page
                WHERE trashedAt IS NULL AND kind IN ('note', 'collection')
                ORDER BY updatedAt DESC LIMIT ?
                """, arguments: [limit]).map { row in
                RecentPage(summary: try PageSummary(row: row), preview: PageText.preview(row["body"]), updatedAt: row["updatedAt"])
            }
        }, onChange: onChange)
    }

    /// Rows waiting in the outbox (the Mac holds off App Nap while any are
    /// unsent), not counting those held for a server feature (M6).
    @MainActor
    public func observeOutboxCount(_ onChange: @escaping @MainActor (Int) -> Void) -> StoreObservation {
        observe(reading: [.meta, .outbox], { db in
            let held = try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [Self.heldKey]).flatMap(Int.init) ?? 0
            return max(0, (try Int.fetchOne(db, sql: "SELECT count(*) FROM outbox") ?? 0) - held)
        }, onChange: onChange)
    }

    /// Tops of trashed subtrees, newest first.
    @MainActor
    public func observeTrash(_ onChange: @escaping @MainActor ([TrashedPage]) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in
            try Row.fetchAll(db, sql: """
                SELECT \(PageSummary.columns), trashedAt FROM page
                WHERE trashedAt IS NOT NULL AND kind != 'template'
                  AND (parentId IS NULL OR parentId NOT IN (SELECT id FROM page WHERE trashedAt IS NOT NULL))
                ORDER BY trashedAt DESC
                """).map { TrashedPage(summary: try PageSummary(row: $0), trashedAt: $0["trashedAt"]) }
        }, onChange: onChange)
    }
}

/// Local writes, to every listener (`Store.localChanges`).
final class LocalChanges: Sendable {
    private let continuations = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    func stream() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuations.withLock { $0[id] = continuation }
        continuation.onTermination = { [weak self] _ in _ = self?.continuations.withLock { $0.removeValue(forKey: id) } }
        return stream
    }

    func yield() {
        for c in continuations.withLock({ Array($0.values) }) { c.yield() }
    }
}

/// The body clock an agent's last body change left on each page (asks-3), in memory:
/// a relaunch starts a new burst.
final class AgentBodies: Sendable {
    private let last = Mutex<[String: (device: String, clock: String)]>([:])

    func wrote(_ pageId: String, device: String, clock: String) {
        last.withLock { $0[pageId] = (device, clock) }
    }

    func lastWrite(_ pageId: String, device: String) -> String? {
        last.withLock { $0[pageId].flatMap { $0.device == device ? $0.clock : nil } }
    }
}
