import Foundation
import GRDB

/// A saved search (M6-8): a page of kind `search`, its title the name.
public struct SavedSearch: Sendable, Hashable, Identifiable {
    public var summary: PageSummary
    public var query: String
    public var id: String { summary.id }
    public var name: String { summary.displayTitle }
}

/// Saved searches (M6-8) and tags (M6-6).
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

    /// Ids of live pages of these kinds (sync holds a saved search's ops
    /// until the server takes them, M6).
    nonisolated func pageIds(ofKinds kinds: [String]) -> Set<String> {
        guard !kinds.isEmpty else { return [] }
        return Set((try? pool.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM page WHERE kind IN (\(kinds.map { _ in "?" }.joined(separator: ", ")))",
                                arguments: StatementArguments(kinds))
        }) ?? [])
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

    /// The tags a Tags property suggests (M6-6): every known tag, then what
    /// it has already, without repeats (any case).
    public nonisolated func tagSuggestions(adding existing: [String] = []) -> [String] {
        var seen = Set<String>()
        return (existing + allTags().map(\.tag)).filter { seen.insert($0.lowercased()).inserted }
    }
}
