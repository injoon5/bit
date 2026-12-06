import Foundation
import Testing
@testable import BitKit

/// Collection rules both apps (and share pages) follow.
@Suite struct CollectionTests {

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
        PropDef(key: "e", name: "Starts", type: .date),
    ]

    /// Default views have their kind's name as id, so a collection whose `views` is nil shows the
    /// same views every time. A list stored without names still gets a view of every kind; a
    /// named list is as stored, so a deleted kind stays deleted. `view=` names a view by id
    /// first, then the first view of a kind, else the first view.
    @Test func viewsAreStableNamedAndResolve() throws {
        #expect(CollectionView.complete(nil).map(\.id) == ["table", "list", "gallery", "calendar"])
        let sorted = CollectionView(id: "k1", kind: .table, sort: .init(key: "title", descending: true))
        let views = CollectionView.complete([CollectionView(id: "k0", kind: .list), sorted])
        #expect(views.map(\.id) == ["k0", "k1", "gallery", "calendar"])
        #expect(CollectionView.resolve(nil, in: views) == sorted)
        #expect(CollectionView.resolve("board", in: views) == sorted)

        let legacy = [CollectionView(id: "table", kind: .table), CollectionView(id: "list", kind: .list)]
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

    /// Groups in option order, then other values, then "No Status"; a multi-select row in each
    /// of its groups; a checkbox as Checked / Unchecked; New in a group starts with its value.
    /// Filters: ops per type, relative dates against a given today and week start, Overdue by
    /// the done rules, Any, lenient decoding. A new row starts with the filters' values (only
    /// when the view matches all, and from a calendar day with that date in the calendar's
    /// column) so it stays visible; only an ISO date places a row on a day.
    @Test func groupsAndFiltersOverRows() throws {
        do {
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
            // The calendar ignores grouping; a date column can't group.
            #expect(CollectionQuery.groups(CollectionView(kind: .calendar, group: "s"), schema: schema, rows: rows) == nil)
            #expect(CollectionQuery.groups(CollectionView(kind: .table, group: "d"), schema: schema, rows: rows) == nil)
        }
        do {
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
            // A log (nothing marks a row done) is never overdue.
            let log = schema.filter { $0.type != .checkbox && $0.type != .select }
            #expect(CollectionQuery.apply(CollectionView(kind: .table, filters: [.init(key: "d", op: .overdue)]), schema: log, rows: rows, day: day).isEmpty)

            #expect(ids([.init(key: "n", op: .greaterOrEqual, value: "12")]) == ["late", "today"])
            #expect(ids([.init(key: "n", op: .lessThan, value: "100")]) == ["late"])
            #expect(ids([.init(key: "title", op: .contains, value: "ESSAY")]) == ["late"])
            #expect(ids([.init(key: "title", op: .doesNotContain, value: "e")]) == ["today", "sun"])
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
            #expect(CollectionQuery.newRowProps(CollectionView(kind: .table), schema: schema, dated: nil).isEmpty)
            var calendar = CollectionView(id: "calendar", kind: .calendar, filters: [
                .init(key: "s", op: .is, value: "Todo"), .init(key: "t", op: .is, value: "work"),
                .init(key: "c", op: .checked), .init(key: "d", op: .isNotEmpty),
            ])
            calendar.dateKey = "e"
            #expect(CollectionQuery.newRowProps(calendar, schema: schema, dated: "2026-12-03")
                    == ["s": .select("Todo"), "t": .multi(["work"]), "c": .checkbox(true), "e": .date("2026-12-03")])

            // A text column retyped to Date keeps its text, and ten characters of it are not a date.
            let dated = [CollectionRow(id: "a", title: "A", props: ["d": .text("next month")]),
                         CollectionRow(id: "b", title: "B", props: ["d": .date("2026-12-03")])]
            let byDay = CollectionQuery.byDay(CollectionView(id: "calendar", kind: .calendar), schema: schema, rows: dated)
            #expect(byDay.mapValues { $0.map(\.id) } == ["2026-12-03": ["b"]])
        }
    }

    /// A value typed into a field, the same on both platforms; clearing keeps
    /// a loose page's property (typed and empty) and drops a row's value.
    @Test func typedValuesAndClearing() {
        #expect(PropValue.parse(" 1,800 ", as: .number) == .value(.number(1800)))
        #expect(PropValue.parse("12 apples", as: .number) == .invalid)
        #expect(PropValue.parse("  ", as: .number) == .empty)
        #expect(PropValue.parse("work, ,home ", as: .multiSelect) == .value(.multi(["work", "home"])))
        #expect(PropValue.parse("Cafe\u{301}\n", as: .text) == .value(.text("Café")))
        #expect(PropValue.parse("", as: .url) == .empty)
        #expect(PropValue.parse("[[A|p:x1]], [[B|p:x2]]", as: .page) == .value(.pages([PageRef(id: "x1", title: "A"), PageRef(id: "x2", title: "B")])))
        #expect(PropValue.cleared(.checkbox, onLoosePage: true) == .checkbox(false))
        #expect(PropValue.cleared(.select, onLoosePage: true) == PropValue(type: .select, value: .null))
        #expect(PropValue.cleared(.date, onLoosePage: false) == nil)
        // An option menu: a select toggles off, a multi-select keeps menu order.
        let status = PropDef(key: "s", name: "Status", type: .select, options: ["Todo", "Done"])
        let tags = PropDef(key: "t", name: "Tags", type: .multiSelect, options: ["a", "b", "c"])
        #expect(status.choices(.select("Later")) == ["Todo", "Done", "Later"])
        #expect(status.choosing("Done", in: .select("Done")) == nil && status.choosing("Todo", in: .select("Done")) == .select("Todo"))
        #expect(tags.choosing("a", in: .multi(["c"])) == .multi(["a", "c"]) && tags.choosing("c", in: .multi(["c"])) == nil)
        #expect(tags.adding("new", to: .multi(["c", "a"])) == .multi(["a", "c", "new"]))
    }

    /// Deleting a column moves the columns after it, with their types,
    /// widths and sort (the iPhone table editor shifted the types).
    @Test func tableColumnsMoveWithTheirAttributes() throws {
        var t = try #require(PipeTable.parse(["| Name | Qty | When |", "|---|---|---|", "| a | 3 | 2026-12-01 |", "{: widths=2,1,3 types=t,n,d sort=3d}"]))
        t.removeColumn(at: 0)
        #expect(t.header == ["Qty", "When"] && t.types == [.number, .date] && t.widths == [1, 3])
        #expect(t.sort == PipeTable.Sort(column: 1, descending: true))
        t.insertColumn(at: 1)
        #expect(t.header == ["Qty", "", "When"] && t.types == [.number, .auto, .date] && t.widths == [1, 1, 3])
        #expect(t.sort?.column == 2 && t.columnTitle(1) == "Column 2" && t.rows == [["3", "", "2026-12-01"]])
        // Tab past the last cell: no next cell (the caller adds a row).
        #expect(t.cell(after: 0, column: 1, step: 1)! == (0, 2))
        #expect(t.cell(after: 0, column: 2, step: 1) == nil)
    }

    /// New starts from the row template (text after its title, its properties with the view's
    /// values winning, its icon), and the template is never a row, in search, Tasks or exports,
    /// and goes to the Trash with its collection.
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
}
