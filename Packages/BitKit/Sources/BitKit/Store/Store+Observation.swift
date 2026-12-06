import Foundation
import GRDB
import Synchronization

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

    /// Pages linking to `id` (in their text or a page-link property),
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
    /// unsent), not counting those held for a server feature.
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
