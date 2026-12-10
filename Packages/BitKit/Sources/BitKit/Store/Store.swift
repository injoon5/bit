import Foundation
import GRDB
import Synchronization

public enum StoreError: Error, Sendable {
    case notFound
    case invalidMove
}

/// The local database: GRDB on SQLite in WAL mode.
///
/// - Every mutation writes the page **and** an `outbox` op in the same
///   transaction, so sync only has to send the outbox.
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
    /// Days opened with no page yet (`dailyDraft`), page id to date: the first write to one makes it.
    nonisolated let unsavedDays = Mutex<[String: String]>([:])

    public init(url: URL) throws {
        try self.init(url: url, device: nil, nowMs: nil)
    }

    /// Why `init(url:)` threw, in the terms the app explains to the person.
    public enum OpenProblem: Sendable {
        case damaged, diskFull, noAccess, other

        public init(_ error: any Error) {
            if let e = error as? DatabaseError {
                switch e.resultCode {
                case .SQLITE_NOTADB, .SQLITE_CORRUPT: self = .damaged
                case .SQLITE_FULL: self = .diskFull
                case .SQLITE_PERM, .SQLITE_READONLY, .SQLITE_CANTOPEN, .SQLITE_AUTH: self = .noAccess
                default: self = .other
                }
            } else if let e = error as? CocoaError {
                switch e.code {
                case .fileWriteOutOfSpace: self = .diskFull
                case .fileWriteNoPermission, .fileReadNoPermission: self = .noAccess
                default: self = .other
                }
            } else {
                self = .other
            }
        }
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
    /// tool while the app isn't running): no migration, no writes; WAL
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
        /// Written by an agent: its ops carry `agent-<name>`.
        var isAgent: Bool { device.hasPrefix(Agent.devicePrefix) }
    }

    /// The agent whose writes run in this task: every store write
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
    /// persisted with it.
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
        // An agent's change to a body keeps the body before it, so Revert To undoes it;
        // a burst of its changes keeps one, the body from before the burst (asks-3).
        if tx.isAgent, let old, old.body != page.body {
            if !old.body.isEmpty, try !continuesAgentBurst(old, tx: tx) {
                try keepRevision(pageId: page.id, body: old.body, reason: .agent, device: tx.device, tx: tx)
            }
            tx.agentBodies.wrote(page.id, device: tx.device, clock: tx.hlc.description)
        }
        if changed["body"] != nil {
            // The body this edit started from and its lineage: other devices merge from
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
            // keeps the clock of when the page was made (a newer one brings a deleted id back),
            // and a page made again after a delete (today's note opened again) must reach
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

    static func fetch(_ id: String, _ db: Database) throws -> Page {
        guard let p = try Page.fetchOne(db, key: id) else { throw StoreError.notFound }
        return p
    }

    @discardableResult
    func modify(_ id: String, _ change: @escaping @Sendable (inout Page, Tx) throws -> Void) async throws -> Page {
        // An unsaved day (`dailyDraft`) is made by its first write, in the same transaction
        // (still unsaved then: its page may have come from elsewhere since).
        let page = try await write { [self] tx in
            let day = unsavedDays.withLock { $0[id] }
            let old = try day.map { try Self.makeUnsaved($0, tx: tx) } ?? Self.fetch(id, tx.db)
            var page = old
            try change(&page, tx)
            try Self.commit(&page, old: old, tx: tx)
            if day != nil { unsavedDays.withLock { $0[id] = nil } }
            return page
        }
        return page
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
