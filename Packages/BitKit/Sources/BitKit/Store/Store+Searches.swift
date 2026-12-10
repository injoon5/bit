import Foundation
import GRDB

/// A saved search: a page of kind `search`, its title the name.
public struct SavedSearch: Sendable, Hashable, Identifiable {
    public var summary: PageSummary
    public var query: String
    public var id: String { summary.id }
    public var name: String { summary.displayTitle }
}

/// Saved searches and tags.
extension Store {

    // MARK: - Saved searches

    /// Save Search: a top-level page of kind `search`, after the other saved searches.
    @discardableResult
    public func createSearch(name: String, query: String) async throws -> Page {
        try await write { tx in
            let last = try String.fetchOne(tx.db, sql: "SELECT max(sortKey) FROM page WHERE kind = 'search'")
            let title = name.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            var page = Page(id: PageID.make(now: tx.now), sortKey: FractionalIndex.between(last, nil), kind: .search,
                            body: PageText.normalizedBody(title.isEmpty ? "" : "# \(title)\n"), createdAt: tx.now)
            page.query = PageText.nfc(query).trimmingCharacters(in: .whitespacesAndNewlines)
            try Self.commit(&page, old: nil, tx: tx)
            return page
        }
    }

    /// Edit Query.
    public func setQuery(_ id: String, _ query: String) async throws {
        try await modify(id) { page, _ in
            guard page.kind == .search else { return }
            page.query = PageText.nfc(query).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func fetchSearches(_ db: Database) throws -> [SavedSearch] {
        try Row.fetchAll(db, sql: """
            SELECT \(PageSummary.columns), query FROM page WHERE kind = 'search' AND trashedAt IS NULL ORDER BY sortKey, id
            """).map { SavedSearch(summary: try PageSummary(row: $0), query: $0["query"] ?? "") }
    }

    /// The saved searches, in order (the sidebar's and the Library's Searches section).
    public nonisolated func savedSearches() -> [SavedSearch] {
        (try? pool.read { db in try Self.fetchSearches(db) }) ?? []
    }

    @MainActor
    public func observeSearches(_ onChange: @escaping @MainActor ([SavedSearch]) -> Void) -> StoreObservation {
        observe(reading: [.page], { db in try Self.fetchSearches(db) }, onChange: onChange)
    }

    /// A saved search's results, kept current: the search runs again when
    /// what it read changes (pages, the link index).
    @MainActor
    public func observeSearchResults(_ query: String, limit: Int = 200, _ onChange: @escaping @MainActor ([SearchResult]) -> Void) -> StoreObservation {
        observe(reading: [.page, .link, .pageSearch], { db in try Self.search(query, limit: limit, db: db) }, onChange: onChange)
    }

    // MARK: - Tags

    /// Every tag with how many pages have it (inline or in a Tags property),
    /// most used first: what `#` alone lists in search.
    public nonisolated func allTags() -> [TagCount] {
        (try? pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT min(l.context) AS tag, count(DISTINCT l.sourceId) AS n FROM link l JOIN page p ON p.id = l.sourceId
                WHERE l.kind = 'tag' AND p.trashedAt IS NULL AND p.kind NOT IN ('template', 'search')
                GROUP BY l.target ORDER BY n DESC, l.target
                """).map { TagCount(tag: $0["tag"], count: $0["n"]) }
        }) ?? []
    }

    /// The tags a Tags property suggests: every known tag, then what
    /// it has already, without repeats (any case).
    public nonisolated func tagSuggestions(adding existing: [String] = []) -> [String] {
        var seen = Set<String>()
        return (existing + allTags().map(\.tag)).filter { seen.insert($0.lowercased()).inserted }
    }
}

extension Store {
    // MARK: - Completion data

    /// Every tag in use with its frecency (`#` completion): each page that has it counts 1,
    /// halved for every 28 days since that page last changed. Its spelling is the most used one.
    public nonisolated func tagUses(now: Date = Date()) -> [TagUse] {
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT l.target AS target, l.context AS context, l.sourceId AS page, p.updatedAt AS updatedAt
                FROM link l JOIN page p ON p.id = l.sourceId
                WHERE l.kind = 'tag' AND p.trashedAt IS NULL AND p.kind NOT IN ('template', 'search')
                """).map { ($0["target"] as String, $0["context"] as String, $0["page"] as String, $0["updatedAt"] as Date) }
        }) ?? []
        struct Acc { var spellings: [String: Int] = [:]; var pages: [String: Date] = [:] }
        var acc: [String: Acc] = [:]
        for (target, context, page, updated) in rows {
            acc[target, default: Acc()].spellings[context, default: 0] += 1
            acc[target, default: Acc()].pages[page] = updated
        }
        return acc.values.map { a in
            let tag = a.spellings.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key
            let frecency = a.pages.values.reduce(0) { $0 + Frecency.weight(age: now.timeIntervalSince($1)) }
            return TagUse(tag: tag, count: a.pages.count, frecency: frecency, onlyPage: a.pages.count == 1 ? a.pages.keys.first : nil)
        }.sorted { $0.frecency > $1.frecency }
    }

    /// The values a property already has elsewhere, most used first (a property value's
    /// completion): a collection column's values in its rows (`collection` and the column's
    /// `key`), or a loose page property's values on other loose pages (by name, any case).
    public nonisolated func propertyValues(name: String, key: String, collection: String?, excluding pageId: String? = nil) -> [String] {
        let rows: [(String, String)] = (try? pool.read { db -> [(String, String)] in
            if let collection {
                return try Row.fetchAll(db, sql: "SELECT id, props FROM page WHERE parentId = ? AND trashedAt IS NULL AND props != '{}'",
                                        arguments: [collection]).map { ($0["id"] as String, $0["props"] as String) }
            }
            return try Row.fetchAll(db, sql: """
                SELECT p.id, p.props FROM page p LEFT JOIN page c ON c.id = p.parentId
                WHERE p.trashedAt IS NULL AND p.kind != 'template' AND p.props != '{}' AND (c.kind IS NULL OR c.kind != 'collection')
                """).map { ($0["id"] as String, $0["props"] as String) }
        }) ?? []
        var counts: [String: Int] = [:]
        var order: [String] = []
        let lower = name.lowercased()
        for (id, json) in rows where id != pageId {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data(json.utf8)) else { continue }
            let value = collection != nil ? props[key] : props.first { $0.key.lowercased() == lower }?.value
            guard let text = value?.display, !text.isEmpty, !text.contains("\n") else { continue }
            if counts[text] == nil { order.append(text) }
            counts[text, default: 0] += 1
        }
        return order.enumerated().sorted { (counts[$0.element]!, -$0.offset) > (counts[$1.element]!, -$1.offset) }.map(\.element)
    }

    /// The page a share link's slug belongs to (a pasted share link becomes a page link).
    public nonisolated func sharedPage(slug: String) -> PageSummary? {
        try? pool.read { db in
            try PageSummary.fetchOne(db, sql: "SELECT \(PageSummary.columns) FROM page WHERE share IN (?, ?) AND trashedAt IS NULL",
                                     arguments: ["snapshot:\(slug)", "live:\(slug)"])
        }
    }
}
