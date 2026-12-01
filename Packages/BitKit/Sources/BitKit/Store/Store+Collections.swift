import Foundation
import GRDB
import Synchronization

/// Properties, collections and share links (M4). Every change is a normal
/// page edit (outbox, per-field clocks); properties travel one field per key.
extension Store {

    // MARK: - Properties

    /// Sets (or with nil removes) one property of a page.
    public func setProp(_ id: String, key: String, _ value: PropValue?) async throws {
        try await modify(id) { page, _ in
            if let value { page.props[key] = value } else { page.props.removeValue(forKey: key) }
        }
    }

    /// A loose page's property renamed: the value moves to the new key.
    public func renameProp(_ id: String, from old: String, to new: String) async throws {
        guard old != new, !new.isEmpty else { return }
        try await modify(id) { page, _ in
            let order = page.orderedPropKeys()
            guard let v = page.props.removeValue(forKey: old) else { return }
            page.props[new] = v
            if page.propOrder != nil { page.propOrder = order.map { $0 == old ? new : $0 } }
        }
    }

    // MARK: - Collections

    /// A new collection page with a starter schema and the default views.
    @discardableResult
    public func createCollection(title: String, parentId: String? = nil) async throws -> Page {
        let page = try await createPage(title: title, parentId: parentId, kind: .collection)
        return try await modify(page.id) { p, _ in
            p.schema = [Self.starterStatus(), PropDef(name: "Date", type: .date)]
            p.views = CollectionView.defaults
        }
    }

    /// The Status column a new collection starts with (a fresh key each time).
    static func starterStatus() -> PropDef {
        PropDef(name: "Status", type: .select, options: ["Not started", "In progress", "Done"])
    }

    /// Turns a page into a collection (its children become rows) or back.
    public func setCollection(_ id: String, _ on: Bool) async throws {
        try await modify(id) { p, _ in
            guard p.kind == .note || p.kind == .collection else { return }
            p.kind = on ? .collection : .note
            if on, p.schema == nil { p.schema = [Self.starterStatus()] }
            if on, p.views == nil { p.views = CollectionView.defaults }
        }
    }

    public func setSchema(_ id: String, _ schema: [PropDef]) async throws {
        try await modify(id) { p, _ in p.schema = schema }
    }

    public func setViews(_ id: String, _ views: [CollectionView]) async throws {
        try await modify(id) { p, _ in p.views = views }
    }

    /// The schema a page's properties follow: its parent collection's, if any.
    public nonisolated func schema(forRow id: String) -> [PropDef]? {
        (try? pool.read { db in try Self.schema(forRow: id, db: db) }) ?? nil
    }

    static func schema(forRow id: String, db: Database) throws -> [PropDef]? {
        guard let parent = try String.fetchOne(db, sql: "SELECT parentId FROM page WHERE id = ?", arguments: [id]) else { return nil }
        guard let p = try Page.fetchOne(db, key: parent), p.kind == .collection else { return nil }
        return p.schema ?? []
    }

    /// A collection's rows (its live children), in sidebar order.
    public nonisolated func collectionRows(_ id: String) -> [CollectionRow] {
        (try? pool.read { db in try Self.fetchRows(id, db) }) ?? []
    }

    /// The rows read as rows: the columns a row shows, never the whole page. (Decoding 5,000
    /// pages, each with its body, lineage and clocks, took 250 ms, on every open and after
    /// every change to any page while the collection was on screen.) A body is read only for a
    /// row whose preview isn't cached for its `updatedAt`, and properties are decoded only
    /// when their JSON changed.
    static func fetchRows(_ id: String, _ db: Database) throws -> [CollectionRow] {
        let previews = rowCache.withLock { $0 }
        var props = PropsReader()
        var rows: [CollectionRow] = []
        var stale: [String: Int] = [:]
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT id, title, icon, iconColor, props, createdAt, updatedAt, sortKey FROM page
            WHERE parentId = ? AND trashedAt IS NULL AND kind IN ('note', 'collection')
            ORDER BY sortKey, id
            """, arguments: [id])
        while let r = try cursor.next() {
            let rowId: String = r[0], updatedAt: Date = r[6]
            let hit = previews[rowId].flatMap { $0.0 == updatedAt ? $0 : nil }
            if hit == nil { stale[rowId] = rows.count }
            let values = try props.read(rowId, json: r[4])
            rows.append(CollectionRow(id: rowId, title: r[1], icon: r[2], iconColor: r[3], props: values,
                                      preview: hit?.1 ?? "", firstImage: hit?.2, createdAt: r[5], updatedAt: updatedAt, sortKey: r[7]))
        }
        props.keep()
        guard !stale.isEmpty else { return rows }
        // The rows not seen at this `updatedAt` yet: their bodies, for the preview and the first image.
        var fresh: [String: (Date, String, String?)] = [:]
        let ids = Array(stale.keys)
        for start in stride(from: 0, to: ids.count, by: 500) {
            let chunk = Array(ids[start..<min(ids.count, start + 500)])
            let bodies = try Row.fetchCursor(db, sql: "SELECT id, body FROM page WHERE id IN (\(chunk.map { _ in "?" }.joined(separator: ",")))",
                                             arguments: StatementArguments(chunk))
            var found: [(String, String)] = []
            while let r = try bodies.next() { found.append((r[0], r[1])) }
            for (rowId, body) in found {
                guard let n = stale[rowId] else { continue }
                rows[n].preview = PageText.preview(body, maxLength: 220)
                rows[n].firstImage = try firstImage(in: body, db)
                fresh[rowId] = (rows[n].updatedAt, rows[n].preview, rows[n].firstImage)
            }
        }
        rowCache.withLock { cache in
            if cache.count + fresh.count > 20_000 { cache.removeAll() }
            cache.merge(fresh) { _, new in new }
        }
        return rows
    }

    /// Preview and first image per page, by `updatedAt`: a collection
    /// refreshes all its rows on every change, and parsing 500 bodies each
    /// time cost ~50 ms (M4 bench).
    private static let rowCache = Mutex<[String: (Date, String, String?)]>([:])

    /// Forgets every cached preview and decoded property (tests: the next fetch takes the paths a first one takes).
    static func forgetCachedRows() {
        rowCache.withLock { $0.removeAll() }
        propsCache.withLock { $0.removeAll() }
    }

    /// The first image in a body: by the blob's type when this device knows it, else by its name.
    static func firstImage(in body: String, _ db: Database) throws -> String? {
        for a in PageText.attachments(body) {
            if let sha = BlobRef.sha(of: a.source), let info = try BlobInfo.fetchOne(db, key: sha) {
                if info.isImage { return a.source } else { continue }
            }
            if PageText.isImage(name: a.name) { return a.source }
        }
        return nil
    }

    /// Decoded properties by page, with the JSON they came from. Collections, Tasks and the
    /// agenda read every row's properties again after each change to any page; decoding them
    /// was most of that. The JSON text is the key, so a hit is exact.
    private static let propsCache = Mutex<[String: (json: String, props: [String: PropValue])]>([:])

    /// One fetch's reads of the properties cache: the lock is taken once to read and once to keep what was decoded.
    struct PropsReader {
        private let cached = Store.propsCache.withLock { $0 }
        private var decoded: [String: (json: String, props: [String: PropValue])] = [:]

        init() {}

        mutating func read(_ id: String, json: String) throws -> [String: PropValue] {
            if json == "{}" { return [:] }
            if let hit = cached[id], hit.json == json { return hit.props }
            let props = try JSONDecoder().decode([String: PropValue].self, from: Data(json.utf8))
            decoded[id] = (json, props)
            return props
        }

        func keep() {
            guard !decoded.isEmpty else { return }
            Store.propsCache.withLock { cache in
                if cache.count + decoded.count > 50_000 { cache.removeAll() }
                cache.merge(decoded) { _, new in new }
            }
        }
    }

    /// A collection and its rows, kept current (views, `bit-view` blocks).
    /// Day-aware: a view's relative date filters (M6-3) roll over at midnight.
    @MainActor
    public func observeCollection(_ id: String, _ onChange: @escaping @MainActor (CollectionSnapshot?) -> Void) -> StoreObservation {
        observeDaily(reading: [.page, .blob], { db, today -> CollectionSnapshot? in
            guard let p = try Page.fetchOne(db, key: id), p.trashedAt == nil else { return nil }
            return CollectionSnapshot(page: p, rows: try Self.fetchRows(id, db), today: today,
                                      hasTemplate: try Self.liveTemplate(id, db) != nil)
        }, onChange: onChange)
    }

    /// A new row: a child page with optional starting values (a view's
    /// filter or group values). With a row template (M6-4) the row starts
    /// from it: its text after the title line, its properties (`props` win),
    /// its icon. The row's own title starts as `title` (empty: the caret goes there).
    @discardableResult
    public func addRow(to collectionId: String, title: String = "", props: [String: PropValue] = [:]) async throws -> Page {
        try await write { tx in
            let siblings = try Self.siblingKeys(parentId: collectionId, excluding: nil, db: tx.db)
            let template = try Self.liveTemplate(collectionId, tx.db)
            let body = template.map { PageText.body($0.body, withTitle: title) } ?? (title.isEmpty ? "" : "# \(title)\n")
            var page = Page(id: PageID.make(now: tx.now), parentId: collectionId, sortKey: FractionalIndex.between(siblings.last?.key, nil),
                            kind: .note, body: PageText.normalizedBody(body), createdAt: tx.now)
            page.props = (template?.props ?? [:]).merging(props) { _, new in new }
            page.icon = template?.icon
            page.iconColor = template?.iconColor
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    // MARK: - Row templates (M6-4)

    /// What a new row template holds: a title line naming it; you write the rest.
    static let rowTemplateBody = "# Row Template\n"

    static func liveTemplate(_ collectionId: String, _ db: Database) throws -> Page? {
        try Page.fetchOne(db, sql: "SELECT * FROM page WHERE id = ? AND trashedAt IS NULL AND kind = 'template'",
                          arguments: [PageID.rowTemplate(collectionId)])
    }

    /// The collection's row template, if it has one.
    public nonisolated func rowTemplate(of collectionId: String) -> Page? {
        try? pool.read { db in try Self.liveTemplate(collectionId, db) }
    }

    /// Edit Row Template…: the collection's template, made on first use (a
    /// child of the collection, kind `template`, id derived from the
    /// collection's). One removed earlier comes back empty.
    @discardableResult
    public func makeRowTemplate(for collectionId: String) async throws -> Page {
        if let p = rowTemplate(of: collectionId) { return p }
        let id = PageID.rowTemplate(collectionId)
        return try await write { tx in
            if let live = try Self.liveTemplate(collectionId, tx.db) { return live }
            if let old = try Page.fetchOne(tx.db, key: id) {
                var page = old
                page.trashedAt = nil
                page.parentId = collectionId
                page.setBody(Self.rowTemplateBody, now: tx.now)
                page.props = [:]
                page.icon = nil
                page.iconColor = nil
                try Self.commit(&page, old: old, tx: tx)
                return page
            }
            // Deleted for good earlier: a newer full create brings the id back (as for a daily note).
            var page = Page(id: id, parentId: collectionId, sortKey: "0", kind: .template, body: Self.rowTemplateBody, createdAt: tx.now)
            try Self.reviving(&page, db: tx.db)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// Remove Row Template: it goes to the Trash (where nothing shows it; it
    /// is purged with the rest after 30 days). New rows start empty again.
    public func removeRowTemplate(of collectionId: String) async throws {
        guard rowTemplate(of: collectionId) != nil else { return }
        try await trash(PageID.rowTemplate(collectionId))
    }

    // MARK: - Share links

    public func setShare(_ id: String, _ share: ShareSetting?) async throws {
        try await modify(id) { p, _ in p.share = share?.field }
    }

    /// Pages with a share link (live ones re-upload on save).
    nonisolated func sharedPages() -> [Page] {
        (try? pool.read { db in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE share IS NOT NULL AND trashedAt IS NULL") }) ?? []
    }
}

/// A collection page and its rows at one moment.
public struct CollectionSnapshot: Sendable, Equatable {
    public var page: Page { didSet { views = CollectionView.complete(page.views) } }
    public var rows: [CollectionRow]
    /// The page's views (`CollectionView.complete`).
    public private(set) var views: [CollectionView]
    /// The day the snapshot was read on (relative date filters, M6-3).
    public var today: String
    /// Whether the collection has a row template (M6-4).
    public var hasTemplate: Bool
    public init(page: Page, rows: [CollectionRow], today: String = DailyNotes.today(), hasTemplate: Bool = false) {
        self.page = page
        self.rows = rows
        self.today = today
        self.hasTemplate = hasTemplate
        views = CollectionView.complete(page.views)
    }
    public var schema: [PropDef] { page.schema ?? [] }
    public var context: CollectionContext { .init(pageId: page.id, schema: schema, views: views) }
}

/// What the collection menus and writes need of a collection: its id,
/// schema and views (a collection pane's snapshot, or a row's parent page).
public struct CollectionContext: Sendable, Equatable {
    public var pageId: String
    public var schema: [PropDef]
    public var views: [CollectionView]
    init(pageId: String, schema: [PropDef], views: [CollectionView]) {
        self.pageId = pageId
        self.schema = schema
        self.views = views
    }
    public init(page: Page) { self.init(pageId: page.id, schema: page.schema ?? [], views: CollectionView.complete(page.views)) }
}

/// A page with a share link, as the share uploader watches it.
public struct SharedPageState: Sendable, Equatable {
    public var id: String
    public var share: String
    public var updatedAt: Date
}

extension Store {
    /// Pages with a share link and when they last changed (M4: Live re-uploads, Off deletes).
    @MainActor
    public func observeShared(_ onChange: @escaping @MainActor ([SharedPageState]) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in
            try Row.fetchAll(db, sql: "SELECT id, share, updatedAt FROM page WHERE share IS NOT NULL AND trashedAt IS NULL")
                .map { SharedPageState(id: $0["id"], share: $0["share"], updatedAt: $0["updatedAt"]) }
        }, onChange: onChange)
    }
}
