import Foundation
import GRDB

extension Store {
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

    /// Search for quick open: FTS5 trigram for terms of 3+
    /// characters, a plain LIKE for shorter ones (trigram can't index them;
    /// 2-syllable Korean words are common). Korean: a term with Hangul
    /// ignores spacing (할수있다 finds 할 수 있다) and a 초성 term (ㄷㅋ) matches
    /// syllable initials, both through the `page_search` shadow index.
    /// Title hits first, then recent.
    public nonisolated func search(_ query: String, limit: Int = 50) -> [SearchResult] {
        (try? pool.read { db in try Self.search(query, limit: limit, db: db) }) ?? []
    }

    /// `search` in one read (a saved search's live results observe it).
    static func search(_ query: String, limit: Int, db: Database) throws -> [SearchResult] {
        let all = PageText.nfc(query).split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { !$0.isEmpty }
        // `#tag`: the inline tag or a Tags property value (any case; `#a` also finds `#a/b`).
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
        // Property values match too: every term somewhere in the page's properties.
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
            // The first matching property in the schema's order (then by key): a dictionary's order
            // differs from one fetch to the next, so with two matches the snippet changed with it.
            let order = Dictionary((schema ?? []).enumerated().map { ($1.key, $0) }, uniquingKeysWith: { a, _ in a })
            let hit = props.filter { k, v in !Page.isHidden(k) && terms.contains { v.display.localizedCaseInsensitiveContains($0) } }
                .min { (order[$0.key] ?? .max, $0.key) < (order[$1.key] ?? .max, $1.key) }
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
