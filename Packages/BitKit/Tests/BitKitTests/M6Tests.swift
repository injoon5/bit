import Foundation
import Testing
@testable import BitKit

/// M6, Collections 2: named views, grouping, filters, row templates, page
/// links, tags, front matter import, saved searches.
@Suite struct M6Tests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    private let schema = [
        PropDef(key: "s", name: "Status", type: .select, options: ["Todo", "Doing", "Done"]),
        PropDef(key: "t", name: "Tags", type: .multiSelect, options: ["work", "home"]),
        PropDef(key: "c", name: "Done", type: .checkbox),
        PropDef(key: "d", name: "Due", type: .date),
        PropDef(key: "n", name: "Pages", type: .number),
    ]

    /// M6-1: a list stored without names (M4/M5) still gets a view of every
    /// kind; a named list is as stored, so a deleted kind stays deleted.
    /// `view=` names a view by id first, then the first view of a kind.
    @Test func namedViewsAreAuthoritative() throws {
        let legacy = [CollectionView(id: "table", kind: .table), CollectionView(id: "list", kind: .list)]
        #expect(CollectionView.complete(legacy).map(\.kind) == [.table, .list, .gallery, .calendar])

        // Delete the calendar: the list becomes named and stays without one.
        let deleted = try #require(CollectionViews.deleting("calendar", in: CollectionView.complete(legacy)))
        #expect(deleted.allSatisfy { $0.name != nil })
        #expect(CollectionView.complete(deleted).map(\.kind) == [.table, .list, .gallery])
        #expect(CollectionViews.deleting("table", in: [CollectionView(id: "table", kind: .table)]) == nil)

        // Two tables: a duplicate right after, named "<name> copy"; a new one "Table 2".
        let (dup, copy) = try #require(CollectionViews.duplicating("table", in: deleted))
        #expect(dup.map(\.title) == ["Table", "Table copy", "List", "Gallery"])
        let (more, table2) = CollectionViews.adding(.table, to: dup)
        #expect(table2.title == "Table 2" && more.last == table2)
        #expect(CollectionView.resolve(copy.id, in: more) == copy)
        #expect(CollectionView.resolve("table", in: more).id == "table")          // the id, not the first table
        #expect(CollectionView.resolve("list", in: more).kind == .list)
        #expect(CollectionView.resolve("calendar", in: more).id == "table")       // no calendar: the table

        // Old stored views (no name, no match, no group) read and write as before.
        let old = #"[{"id":"table","kind":"table","filters":[{"key":"s","op":"is","value":"Todo"}]}]"#
        let decoded = try JSONDecoder().decode([CollectionView].self, from: Data(old.utf8))
        #expect(decoded[0].name == nil && decoded[0].match == .all && decoded[0].filters.count == 1)
        #expect(String(decoding: try JSONEncoder().encode(decoded[0]), as: UTF8.self).contains("match") == false)
    }

    /// M6-2: groups in option order, then other values, then "No Status";
    /// a multi-select row in each of its groups; a checkbox as Checked /
    /// Unchecked; New in a group starts with its value.
    @Test func groupsFollowOptionsAndValues() throws {
        let rows = [
            CollectionRow(id: "a", title: "A", props: ["s": .select("Done"), "t": .multi(["work", "home"]), "c": .checkbox(true)], sortKey: "1"),
            CollectionRow(id: "b", title: "B", props: ["s": .select("Todo"), "t": .multi(["errand"])], sortKey: "2"),
            CollectionRow(id: "c", title: "C", props: ["s": .select("Waiting")], sortKey: "3"),
            CollectionRow(id: "d", title: "D", sortKey: "4"),
            CollectionRow(id: "e", title: "E", props: ["s": .select("Todo")], sortKey: "5"),
        ]
        var view = CollectionView(kind: .table, group: "s")
        let byStatus = try #require(CollectionQuery.groups(view, schema: schema, rows: rows))
        #expect(byStatus.map(\.title) == ["Todo", "Done", "Waiting", "No Status"])
        #expect(byStatus.map { $0.rows.map(\.id) } == [["b", "e"], ["a"], ["c"], ["d"]])

        view.group = "t"
        let byTag = try #require(CollectionQuery.groups(view, schema: schema, rows: rows))
        #expect(byTag.map(\.title) == ["work", "home", "errand", "No Tags"])
        #expect(byTag[1].rows.map(\.id) == ["a"] && byTag[3].rows.map(\.id) == ["c", "d", "e"])

        view.group = "c"
        let byBox = try #require(CollectionQuery.groups(view, schema: schema, rows: rows))
        #expect(byBox.map(\.title) == ["Checked", "Unchecked"] && byBox[0].rows.map(\.id) == ["a"])

        // New in a group: its value wins over a filter's; "No …" starts without one.
        view.group = "s"
        view.filters = [.init(key: "s", op: .is, value: "Todo"), .init(key: "c", op: .checked)]
        #expect(CollectionQuery.newRowProps(view, schema: schema, dated: nil, group: byStatus[1]) == ["s": .select("Done"), "c": .checkbox(true)])
        #expect(CollectionQuery.newRowProps(view, schema: schema, dated: nil, group: byStatus[3]) == ["c": .checkbox(true)])
        // The calendar ignores grouping; a text column can't group.
        #expect(CollectionQuery.groups(CollectionView(kind: .calendar, group: "s"), schema: schema, rows: rows) == nil)
        #expect(CollectionQuery.groups(CollectionView(kind: .table, group: "d"), schema: schema, rows: rows) == nil)
    }

    /// M6-3: ops per type, relative dates against a given today and week
    /// start, Overdue by M5-2's done rules, Any, lenient decoding, and new
    /// rows starting from the filters only when the view matches all.
    @Test func filtersEvaluateOpsRelativeDatesAndAny() throws {
        // Monday, November 30, 2026; weeks start on Monday (2) or Sunday (1).
        let day = CollectionQuery.Day(today: "2026-11-30", firstWeekday: 2)
        let rows = [
            CollectionRow(id: "late", title: "Late essay", props: ["d": .date("2026-11-25"), "n": .number(12)], sortKey: "1"),
            CollectionRow(id: "lateDone", title: "Filed", props: ["d": .date("2026-11-26"), "c": .checkbox(true)], sortKey: "2"),
            CollectionRow(id: "today", title: "Today", props: ["d": .date("2026-11-30"), "n": .number(300)], sortKey: "3"),
            CollectionRow(id: "sun", title: "Sunday", props: ["d": .date("2026-12-06")], sortKey: "4"),
            CollectionRow(id: "next", title: "Next week", props: ["d": .date("2026-12-07")], sortKey: "5"),
            CollectionRow(id: "none", title: "No date", sortKey: "6"),
        ]
        func ids(_ filters: [CollectionView.Filter], match: CollectionView.Match = .all, day: CollectionQuery.Day = day) -> [String] {
            CollectionQuery.apply(CollectionView(kind: .table, filters: filters, match: match), schema: schema, rows: rows, day: day).map(\.id)
        }
        #expect(ids([.init(key: "d", op: .today)]) == ["today"])
        #expect(ids([.init(key: "d", op: .thisWeek)]) == ["today", "sun"])
        #expect(ids([.init(key: "d", op: .thisWeek)], day: .init(today: "2026-11-30", firstWeekday: 1)) == ["today"])   // Sun 29 – Sat 5
        #expect(ids([.init(key: "d", op: .past)]) == ["late", "lateDone"])
        #expect(ids([.init(key: "d", op: .next7Days)]) == ["today", "sun", "next"])
        #expect(ids([.init(key: "d", op: .overdue)]) == ["late"])                       // the checked one is done
        #expect(ids([.init(key: "d", op: .before, value: "2026-11-30")]) == ["late", "lateDone"])
        #expect(ids([.init(key: "d", op: .isEmpty)]) == ["none"])
        // A log (nothing marks a row done) is never overdue (M5-2).
        let log = schema.filter { $0.type != .checkbox && $0.type != .select }
        #expect(CollectionQuery.apply(CollectionView(kind: .table, filters: [.init(key: "d", op: .overdue)]), schema: log, rows: rows, day: day).isEmpty)

        #expect(ids([.init(key: "n", op: .greaterOrEqual, value: "12")]) == ["late", "today"])
        #expect(ids([.init(key: "n", op: .lessThan, value: "100")]) == ["late"])
        #expect(ids([.init(key: "title", op: .contains, value: "ESSAY")]) == ["late"])
        #expect(ids([.init(key: "title", op: .doesNotContain, value: "e")]) == ["today", "sun"])
        // Any: either one.
        #expect(ids([.init(key: "d", op: .today), .init(key: "n", op: .lessThan, value: "100")], match: .any) == ["late", "today"])
        #expect(ids([.init(key: "d", op: .today), .init(key: "n", op: .lessThan, value: "100")]) == [])

        // One filter with an op this build doesn't know is skipped on its own.
        let json = #"{"id":"v","kind":"table","match":"any","filters":[{"key":"d","op":"inTheFuture"},{"key":"d","op":"today"}]}"#
        let view = try JSONDecoder().decode(CollectionView.self, from: Data(json.utf8))
        #expect(view.match == .any && view.filters == [.init(key: "d", op: .today)])

        // New rows: the filters' values only with All.
        let filters: [CollectionView.Filter] = [.init(key: "s", op: .is, value: "Doing"), .init(key: "d", op: .today)]
        #expect(CollectionQuery.newRowProps(CollectionView(kind: .table, filters: filters), schema: schema, dated: nil, day: day)
                == ["s": .select("Doing"), "d": .date("2026-11-30")])
        #expect(CollectionQuery.newRowProps(CollectionView(kind: .table, filters: filters, match: .any), schema: schema, dated: nil, day: day).isEmpty)
    }

    /// M6-4: New starts from the row template (text after its title, its
    /// properties with the view's values winning, its icon), and the template
    /// is never a row, in search, Tasks or exports, and goes to the Trash
    /// with its collection.
    @Test func rowTemplateStartsNewRows() async throws {
        let store = try makeStore()
        let books = try await store.createCollection(title: "Books")
        let status = try #require(books.schema?.first { $0.type == .select })
        let template = try await store.makeRowTemplate(for: books.id)
        #expect(template.id == PageID.rowTemplate(books.id) && template.kind == .template && template.parentId == books.id)
        try await store.updateBody(template.id, body: "# Row Template\n## Notes\n- [ ] Write a review @2026-11-20\n")
        try await store.setProp(template.id, key: status.key, .select("Not started"))
        try await store.setProp(template.id, key: "kRating", .number(3))
        try await store.setIcon(template.id, symbol: "book.closed", color: "orange")

        let row = try await store.addRow(to: books.id, props: [status.key: .select("In progress")])
        #expect(row.body == "\n## Notes\n- [ ] Write a review @2026-11-20\n")
        #expect(row.title.isEmpty)
        #expect(row.props == [status.key: .select("In progress"), "kRating": .number(3)])
        #expect(row.icon == "book.closed" && row.iconColor == "orange")

        // Only the row is a row; the template stays out of every list.
        #expect(store.collectionRows(books.id).map(\.id) == [row.id])
        #expect(!store.summaries().contains { $0.id == template.id })
        #expect(!store.search("review").contains { $0.id == template.id })
        #expect(!store.taskGroups(today: "2026-11-30").overdue.contains { $0.page.id == template.id })
        #expect(!MarkdownExporter.files(for: store.pagesForExport()).contains { $0.contents.contains("id: \(template.id)") })

        // The collection's Trash takes it along; Remove Row Template means rows start empty again.
        try await store.trash(books.id)
        #expect(store.rowTemplate(of: books.id) == nil)
        try await store.restore(books.id)
        #expect(store.rowTemplate(of: books.id) != nil)
        try await store.removeRowTemplate(of: books.id)
        let plain = try await store.addRow(to: books.id, title: "Plain")
        #expect(plain.body == "# Plain\n" && plain.props.isEmpty)
    }

    /// M6-5: a page-link property's pages list the page as a backlink, named
    /// by the property; it shows each page's current title.
    @Test func pageLinkPropertiesMakeBacklinks() async throws {
        let store = try makeStore()
        let author = try await store.createPage(title: "Han Kang")
        let reading = try await store.createCollection(title: "Reading")
        let by = PropDef(key: "kBy", name: "Author", type: .page)
        try await store.setSchema(reading.id, (reading.schema ?? []) + [by])
        let book = try await store.addRow(to: reading.id, title: "The Vegetarian", props: [by.key: .pages([PageRef(id: author.id, title: "Han Kang")])])
        let loose = try await store.createPage(title: "Notes")
        try await store.setProp(loose.id, key: "Related", .pages([PageRef(id: author.id, title: "Han Kang")]))

        let links = store.backlinks(author.id)
        #expect(Set(links.map(\.source.id)) == [book.id, loose.id])
        #expect(Set(links.compactMap(\.property)) == ["Author", "Related"])

        // Renaming the column relabels the backlink; removing the value removes it.
        try await store.setSchema(reading.id, (reading.schema ?? []) + [PropDef(key: "kBy", name: "Written by", type: .page)])
        #expect(Set(store.backlinks(author.id).compactMap(\.property)) == ["Written by", "Related"])
        try await store.setProp(loose.id, key: "Related", nil)
        #expect(store.backlinks(author.id).map(\.source.id) == [book.id])

        // The value shows the page's current title.
        try await store.rename(author.id, to: "한강")
        let value = try #require(store.page(book.id)?.props[by.key])
        #expect(value.display(titles: { store.summary($0)?.title }) == "한강")
        #expect(PropValue.parse("[[A|p:x1]], [[B|p:x2]]", as: .page) == .value(.pages([PageRef(id: "x1", title: "A"), PageRef(id: "x2", title: "B")])))
    }

    /// M6-6: `#tag` finds pages with the inline tag or the Tags property's
    /// value (any case, nested tags too); `#` alone lists tags with counts.
    @Test func tagSearchFindsInlineAndPropertyTags() async throws {
        let store = try makeStore()
        let inline = try await store.createPage(body: "# Trip\nPacking list #Travel and #travel/japan\n")
        let prop = try await store.createPage(title: "Visa")
        try await store.setProp(prop.id, key: "Tags", .multi(["travel", "admin"]))
        let books = try await store.createCollection(title: "Books")
        try await store.setSchema(books.id, (books.schema ?? []) + [PropDef(key: "kTags", name: "tags", type: .multiSelect)])
        let row = try await store.addRow(to: books.id, title: "Guide", props: ["kTags": .multi(["Travel"])])
        _ = try await store.createPage(body: "# Other\nNo tags here, just travel.\n")

        #expect(Set(store.search("#travel").map(\.id)) == [inline.id, prop.id, row.id])
        #expect(store.search("#travel/japan").map(\.id) == [inline.id])
        #expect(Set(store.search("#travel visa").map(\.id)) == [prop.id])
        #expect(store.search("#trav").isEmpty)
        let tags = Dictionary(uniqueKeysWithValues: store.allTags().map { ($0.id, $0.count) })
        #expect(tags == ["travel": 3, "travel/japan": 1, "admin": 1])
        #expect(PageTags.tags(body: "# A\n#one #Two\n", props: ["tags": .multi(["two", "three"])]) == ["one", "Two", "three"])
    }

    /// M6-7: the YAML subset, and a page exported with properties imports
    /// with the same properties (loose, and into a collection by column).
    @Test func frontMatterParsesAndRoundTrips() async throws {
        let (fields, body) = FrontMatter.parse("""
            ---
            title: "On \\"slow\\" tools"
            tags: [writing, "a, b"]
            aliases:
              - Slow tools
              - 느린 도구
            draft: false
            words: 1200
            published: 2026-11-03
            edited: 2026-11-03T09:30:00+09:00
            link: [[Han Kang]]
            weird: {not: yaml}
            ---
            Body line
            """)
        #expect(body == "Body line")
        let values = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0.value) })
        #expect(values["title"] == .quoted("On \"slow\" tools"))
        #expect(values["tags"] == .list(["writing", "a, b"]))
        #expect(values["aliases"] == .list(["Slow tools", "느린 도구"]))
        #expect(values["draft"] == .bool(false) && values["words"] == .number(1200))
        #expect(values["published"] == .date("2026-11-03") && values["edited"] == .dateTime("2026-11-03T09:30:00+09:00"))
        #expect(values["link"] == .text("[[Han Kang]]") && values["weird"] == .text("{not: yaml}"))
        let imported = FrontMatter.page(from: "---\ntitle: Hello\ntags: [a]\n---\nFirst paragraph\n")
        #expect(imported.body == "# Hello\n\nFirst paragraph\n" && imported.props.map(\.name) == ["Tags"])

        let store = try makeStore()
        let author = try await store.createPage(title: "Han Kang")
        let page = try await store.createPage(body: "# Essay\nText with #tag\n")
        let props: [(String, PropValue)] = [
            ("Status", .select("Draft")), ("Words", .number(1200)), ("Published", .date("2026-11-03")),
            ("Topics", .multi(["craft", "tools"])), ("Final", .checkbox(false)), ("Source", .url("https://example.com/a")),
            ("Author", .pages([PageRef(id: author.id, title: "Han Kang")])), ("Note", .text("A \"quoted\" note: yes")),
        ]
        for (name, value) in props { try await store.addProp(page.id, name: name, value) }
        let original = try #require(store.page(page.id))
        let file = try #require(MarkdownExporter.files(for: store.pagesForExport(), rootId: page.id).first)
        let back = try await store.importMarkdown(file.contents, fileName: file.path)
        #expect(back.props == original.props)
        #expect(back.propOrder == original.propOrder)
        #expect(back.body == original.body)

        // Into a collection: names match its columns (any case), read as their type.
        let shelf = try await store.createCollection(title: "Shelf")
        let status = try #require(shelf.schema?.first { $0.type == .select }), date = try #require(shelf.schema?.first { $0.type == .date })
        let row = try await store.importMarkdown("---\nstatus: Done\nDATE: 2026-12-01\nColor: red\n---\n# Book\n", parentId: shelf.id)
        #expect(row.parentId == shelf.id)
        #expect(row.props == [status.key: .select("Done"), date.key: .date("2026-12-01"), "Color": .text("red")])
    }

    /// M6-8: a saved search is a top-level page of kind `search`, out of the
    /// Pages tree and out of search results; its results are the search's.
    @Test func savedSearchesAreSearchPages() async throws {
        let store = try makeStore()
        _ = try await store.createPage(body: "# Kyoto\n#travel notes\n")
        let saved = try await store.createSearch(name: "Travel", query: "#travel ")
        #expect(saved.kind == .search && saved.query == "#travel" && saved.title == "Travel")
        try await store.setQuery(saved.id, "kyoto")
        try await store.rename(saved.id, to: "Kyoto pages")
        #expect(store.savedSearches().map { "\($0.name): \($0.query)" } == ["Kyoto pages: kyoto"])
        #expect(store.search("kyoto").map(\.summary.kind) == [.note])
        #expect(!MarkdownExporter.files(for: store.pagesForExport()).contains { $0.contents.contains("kind: search") })
    }
}
