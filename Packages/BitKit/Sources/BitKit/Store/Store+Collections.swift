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

    /// A new collection page with a starter schema and the three views.
    @discardableResult
    public func createCollection(title: String, parentId: String? = nil) async throws -> Page {
        let page = try await createPage(title: title, parentId: parentId, kind: .collection)
        return try await modify(page.id) { p, _ in
            p.schema = [PropDef(name: "Status", type: .select, options: ["Not started", "In progress", "Done"]),
                        PropDef(name: "Date", type: .date)]
            p.views = CollectionView.defaults
        }
    }

    /// Turns a page into a collection (its children become rows) or back.
    public func setCollection(_ id: String, _ on: Bool) async throws {
        try await modify(id) { p, _ in
            guard p.kind == .note || p.kind == .collection else { return }
            p.kind = on ? .collection : .note
            if on, p.schema == nil { p.schema = [PropDef(name: "Status", type: .select, options: ["Not started", "In progress", "Done"])] }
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
        (try? pool.read { db -> [PropDef]? in
            guard let parent = try String.fetchOne(db, sql: "SELECT parentId FROM page WHERE id = ?", arguments: [id]) else { return nil }
            guard let p = try Page.fetchOne(db, key: parent), p.kind == .collection else { return nil }
            return p.schema ?? []
        }) ?? nil
    }

    /// A collection's rows (its live children), in sidebar order.
    public nonisolated func collectionRows(_ id: String) -> [CollectionRow] {
        (try? pool.read { db in try Self.fetchRows(id, db) }) ?? []
    }

    static func fetchRows(_ id: String, _ db: Database) throws -> [CollectionRow] {
        try Page.fetchAll(db, sql: """
            SELECT * FROM page WHERE parentId = ? AND trashedAt IS NULL AND kind IN ('note', 'collection')
            ORDER BY sortKey, id
            """, arguments: [id]).map { try Self.row($0, db) }
    }

    /// Preview and first image per page, by `updatedAt`: a collection
    /// refreshes all its rows on every change, and parsing 500 bodies each
    /// time cost ~50 ms (M4 bench).
    private static let rowCache = Mutex<[String: (Date, String, String?)]>([:])

    static func row(_ p: Page, _ db: Database) throws -> CollectionRow {
        if let hit = rowCache.withLock({ $0[p.id] }), hit.0 == p.updatedAt {
            return CollectionRow(id: p.id, title: p.title, icon: p.icon, iconColor: p.iconColor, props: p.props, preview: hit.1, firstImage: hit.2,
                                 createdAt: p.createdAt, updatedAt: p.updatedAt, sortKey: p.sortKey)
        }
        let row = try uncachedRow(p, db)
        rowCache.withLock { cache in
            if cache.count > 5000 { cache.removeAll() }
            cache[p.id] = (p.updatedAt, row.preview, row.firstImage)
        }
        return row
    }

    static func uncachedRow(_ p: Page, _ db: Database) throws -> CollectionRow {
        // The first image: by the blob's type when this device knows it, else by its name.
        var image: String?
        for a in PageText.attachments(p.body) {
            if let info = try BlobInfo.fetchOne(db, key: String(a.source.dropFirst(5))) {
                if info.isImage { image = a.source; break } else { continue }
            }
            if PageText.firstImage("![\(a.name)](\(a.source))") != nil { image = a.source; break }
        }
        return CollectionRow(id: p.id, title: p.title, icon: p.icon, iconColor: p.iconColor, props: p.props,
                             preview: PageText.preview(p.body, maxLength: 220), firstImage: image,
                             createdAt: p.createdAt, updatedAt: p.updatedAt, sortKey: p.sortKey)
    }

    /// A collection and its rows, kept current (views, `bit-view` blocks).
    @MainActor
    public func observeCollection(_ id: String, _ onChange: @escaping @MainActor (CollectionSnapshot?) -> Void) -> StoreObservation {
        let observation = ValueObservation.tracking { db -> CollectionSnapshot? in
            guard let p = try Page.fetchOne(db, key: id), p.trashedAt == nil else { return nil }
            return CollectionSnapshot(page: p, rows: try Self.fetchRows(id, db))
        }.removeDuplicates()
        let c = observation.start(in: pool, scheduling: .immediate, onError: { print("bit: observation failed: \($0)") }, onChange: onChange)
        return StoreObservation(c)
    }

    /// A new row: a child page with optional starting values.
    @discardableResult
    public func addRow(to collectionId: String, title: String = "", props: [String: PropValue] = [:]) async throws -> Page {
        let page = try await createPage(title: title, parentId: collectionId)
        guard !props.isEmpty else { return page }
        return try await modify(page.id) { p, _ in p.props = props }
    }

    /// Name aliases (4-3): a page's `Aliases` property (multi-select or text;
    /// also `alias`, `별칭`), for `[[` completion.
    public nonisolated func aliases() -> [String: [String]] {
        let names: Set<String> = ["aliases", "alias", "별칭"]
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: "SELECT id, props FROM page WHERE trashedAt IS NULL AND props != '{}'").map { ($0["id"] as String, $0["props"] as String) }
        }) ?? []
        var result: [String: [String]] = [:]
        for (id, json) in rows {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data(json.utf8)) else { continue }
            let values = props.filter { names.contains($0.key.lowercased()) }.values.flatMap { v in
                v.type == .multiSelect ? v.strings : v.display.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            }.filter { !$0.isEmpty }
            if !values.isEmpty { result[id] = values }
        }
        return result
    }

    // MARK: - Share links

    public func setShare(_ id: String, _ share: ShareSetting?) async throws {
        try await modify(id) { p, _ in p.share = share?.field }
    }

    /// Pages with a share link (live ones re-upload on save).
    public nonisolated func sharedPages() -> [Page] {
        (try? pool.read { db in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE share IS NOT NULL AND trashedAt IS NULL") }) ?? []
    }
}

/// A collection page and its rows at one moment.
public struct CollectionSnapshot: Sendable, Equatable {
    public var page: Page
    public var rows: [CollectionRow]
    public init(page: Page, rows: [CollectionRow]) { self.page = page; self.rows = rows }
    public var schema: [PropDef] { page.schema ?? [] }
    public var views: [CollectionView] { CollectionView.complete(page.views) }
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
        let observation = ValueObservation.tracking { db in
            try Row.fetchAll(db, sql: "SELECT id, share, updatedAt FROM page WHERE share IS NOT NULL AND trashedAt IS NULL")
                .map { SharedPageState(id: $0["id"], share: $0["share"], updatedAt: $0["updatedAt"]) }
        }.removeDuplicates()
        let c = observation.start(in: pool, scheduling: .immediate, onError: { print("bit: observation failed: \($0)") }, onChange: onChange)
        return StoreObservation(c)
    }
}
