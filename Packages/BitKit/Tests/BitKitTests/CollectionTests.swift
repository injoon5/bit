import Foundation
import Testing
@testable import BitKit

/// Collection rules both apps (and share pages) follow.
@Suite struct CollectionTests {

    private let schema = [
        PropDef(key: "s", name: "Status", type: .select, options: ["Todo", "Done"]),
        PropDef(key: "t", name: "Tags", type: .multiSelect),
        PropDef(key: "c", name: "Starred", type: .checkbox),
        PropDef(key: "d", name: "Date", type: .date),
        PropDef(key: "e", name: "Due", type: .date),
    ]

    /// M4-6: a new row starts with the active filters' values (and, from a
    /// calendar day, that date in the calendar's column), so it stays visible.
    @Test func newRowsStartWithTheFiltersValues() {
        var view = CollectionView(id: "calendar", kind: .calendar, filters: [
            .init(key: "s", op: .is, value: "Todo"), .init(key: "t", op: .is, value: "work"),
            .init(key: "c", op: .checked), .init(key: "d", op: .isNotEmpty),
        ])
        view.dateKey = "e"
        let props = CollectionQuery.newRowProps(view, schema: schema, dated: "2026-12-03")
        #expect(props == ["s": .select("Todo"), "t": .multi(["work"]), "c": .checkbox(true), "e": .date("2026-12-03")])
        #expect(CollectionQuery.newRowProps(CollectionView(kind: .table), schema: schema, dated: nil).isEmpty)
    }

    /// Default views have their kind's name as id, so a collection whose
    /// `views` is nil shows the same views every time; a `bit-view` block's
    /// `view=` names a view by id or kind, else the table view.
    @Test func viewsHaveStableIdsAndResolveByName() {
        #expect(CollectionView.complete(nil).map(\.id) == ["table", "list", "gallery", "calendar"])
        #expect(CollectionView.complete(nil) == CollectionView.complete(nil))
        let sorted = CollectionView(id: "k1", kind: .table, sort: .init(key: "title", descending: true))
        let views = CollectionView.complete([CollectionView(id: "k0", kind: .list), sorted])
        #expect(views.map(\.id) == ["k0", "k1", "gallery", "calendar"])
        #expect(CollectionView.resolve("k0", in: views).kind == .list)
        #expect(CollectionView.resolve("gallery", in: views).id == "gallery")
        #expect(CollectionView.resolve(nil, in: views) == sorted)
        #expect(CollectionView.resolve("board", in: views) == sorted)
    }

    /// The six weeks a month grid shows, by the week's first day, and the
    /// day a month opens on.
    @Test func monthGridShowsSixWeeks() {
        // 1 November 2026 is a Sunday.
        let monday = MonthGrid(year: 2026, month: 11, firstWeekday: 2)
        #expect(monday.days.count == 42)
        #expect(monday.days.first == .init(iso: "2026-10-26", inMonth: false))
        #expect(monday.days[6] == .init(iso: "2026-11-01", inMonth: true))
        #expect(monday.days.last == .init(iso: "2026-12-06", inMonth: false))
        #expect(monday.days.filter(\.inMonth).count == 30)
        let sunday = MonthGrid(year: 2026, month: 11, firstWeekday: 1)
        #expect(sunday.days.first?.iso == "2026-11-01" && sunday.days.last?.iso == "2026-12-12")
        // Across a year: 1 January 2027 is a Friday.
        let january = monday.adding(months: 2)
        #expect(january.year == 2027 && january.month == 1 && january.firstWeekday == 2)
        #expect(january.days.first?.iso == "2026-12-28" && january.days[4].iso == "2027-01-01")
        #expect(monday.defaultDay(today: "2026-11-30") == "2026-11-30")
        #expect(january.defaultDay(today: "2026-11-30") == "2027-01-01")
        #expect(monday.weekdays(["S", "M", "T", "W", "T", "F", "Sa"]) == ["M", "T", "W", "T", "F", "Sa", "S"])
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
        #expect(PropValue.cleared(.checkbox, onLoosePage: true) == .checkbox(false))
        #expect(PropValue.cleared(.select, onLoosePage: true) == PropValue(type: .select, value: .null))
        #expect(PropValue.cleared(.date, onLoosePage: false) == nil)
        // An option menu: a select toggles off, a multi-select keeps menu order.
        let status = schema[0], tags = PropDef(key: "t", name: "Tags", type: .multiSelect, options: ["a", "b", "c"])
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
}
