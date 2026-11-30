import Foundation

extension Store {
    /// M6's sample data on a seeded store (`-BitSeedM6 YES`, after `-BitSeed`):
    /// the Bookshelf gets author pages linked from a page-link column, a row
    /// template, named views (grouped, filtered); a few pages get tags; and
    /// three saved searches. Skipped when the shelf already has an Author page column.
    public func seedM6() async throws {
        guard let shelf = summaries().first(where: { $0.title == "Bookshelf" && $0.kind == .collection }),
              var schema = page(shelf.id)?.schema, !schema.contains(where: { $0.type == .page }) else { return }
        guard let status = schema.first(where: { $0.name == "Status" }), let tags = schema.first(where: { $0.name == "Tags" }),
              let owned = schema.first(where: { $0.name == "Owned" }), let finished = schema.first(where: { $0.name == "Finished" }) else { return }

        // Authors as pages, linked from the rows (M6-5).
        let people = try await createPage(title: "People")
        var authors: [String: PageRef] = [:]
        for name in ["Susanna Clarke", "Kazuo Ishiguro", "한강", "George Eliot"] {
            let p = try await createPage(body: "# \(name)\nWriter. #people\n", parentId: people.id)
            authors[name] = PageRef(id: p.id, title: name)
        }
        let by = PropDef(name: "Author page", type: .page)
        schema.append(by)
        try await setSchema(shelf.id, schema)
        let authorKey = schema.first { $0.name == "Author" }?.key
        for row in collectionRows(shelf.id) {
            guard let key = authorKey, let name = row.props[key]?.display, let ref = authors[name] else { continue }
            try await setProp(row.id, key: by.key, .pages([ref]))
        }

        // A row template (M6-4).
        let template = try await makeRowTemplate(for: shelf.id)
        try await updateBody(template.id, body: "# Row Template\n## Why this one\n\n## Quotes\n- \n")
        try await setProp(template.id, key: status.key, .select("To read"))
        try await setProp(template.id, key: owned.key, .checkbox(false))
        try await setIcon(template.id, symbol: "book.closed", color: IconColor.brown.rawValue)

        // Named views (M6-1): grouped by Status (M6-2), a filtered list (M6-3), a gallery by tag, the calendar.
        let views = [
            CollectionView(id: "table", name: "By status", kind: .table, group: status.key),
            CollectionView(name: "Unread or owned", kind: .list, filters: [.init(key: status.key, op: .isNot, value: "Done"),
                                                                          .init(key: owned.key, op: .checked)], match: .any),
            CollectionView(id: "gallery", name: "Shelf", kind: .gallery, group: tags.key),
            CollectionView(name: "Finished this year", kind: .table, sort: .init(key: finished.key, descending: true),
                           filters: [.init(key: finished.key, op: .after, value: "2026-01-01")]),
            CollectionView(id: "calendar", name: "Calendar", kind: .calendar),
        ]
        try await setViews(shelf.id, views)

        // Tags (M6-6): inline, and a Tags property on a loose page.
        _ = try await createPage(body: "# Packing list\n#travel #japan\n- [ ] Adapter\n- [ ] 우산\n")
        _ = try await createPage(body: "# Reading notes\nWhat stays with me from the shelf. #reading #notes\n")
        if let tokyo = summaries().first(where: { $0.title == "도쿄 여행" }) {
            try await setProp(tokyo.id, key: "Tags", .multi(["travel", "japan"]))
        }

        // Saved searches (M6-8).
        _ = try await createSearch(name: "Travel", query: "#travel")
        _ = try await createSearch(name: "Novels", query: "#novel")
        _ = try await createSearch(name: "Sync notes", query: "sync")
    }
}
