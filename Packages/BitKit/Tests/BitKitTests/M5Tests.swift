import Foundation
import Testing
@testable import BitKit

/// M5, the daily driver: recurrence, the Tasks view, the journal stream,
/// the property registry and order, unlinked mentions.
@Suite struct M5Tests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// 5-4: the rule after a date, the next date, and checking a repeating task.
    @Test func recurrenceWritesTheNextDate() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        func next(_ rule: String, _ from: String, today: String) -> String? {
            Recurrence.parse(after: " " + rule).map { $0.0.next(after: from, today: today, calendar: cal) }
        }
        #expect(next("every week", "2026-12-01", today: "2026-11-30") == "2026-12-08")
        #expect(next("every 2 weeks", "2026-12-01", today: "2026-11-30") == "2026-12-15")
        #expect(next("every day", "2026-12-01", today: "2026-11-30") == "2026-12-02")
        #expect(next("every month", "2026-01-31", today: "2026-01-01") == "2026-02-28")
        #expect(next("every year", "2028-02-29", today: "2028-01-01") == "2029-02-28")
        // 2026-12-01 is a Tuesday: next Mon or Thu is Thursday the 3rd.
        #expect(next("every mon, thu", "2026-12-01", today: "2026-11-30") == "2026-12-03")
        #expect(next("every weekday", "2026-12-04", today: "2026-11-30") == "2026-12-07")   // Fri → Mon
        #expect(next("매주", "2026-12-01", today: "2026-11-30") == "2026-12-08")
        // Checked three weeks late: next week, not three times in a row.
        #expect(next("every week", "2026-11-03", today: "2026-11-30") == "2026-12-01")
        #expect(Recurrence.parse(after: " everyone") == nil)
        #expect(Recurrence.parse(after: " every 2 mon") == nil)
        #expect(Recurrence.parse(after: " every week, then rest")?.length == " every week".utf16.count)

        // Checking writes the next date and stays unchecked; unchecked lines without a rule just check.
        let body = "# Chores\n- [ ] Water the plants @2026-12-01 every week\n- [ ] Once @2026-12-01\n"
        let after = try #require(EditCommands.toggleTask(in: body, line: 1, today: "2026-11-30"))
        #expect(after == "# Chores\n- [ ] Water the plants @2026-12-08 every week\n- [ ] Once @2026-12-01\n")
        #expect(EditCommands.toggleTask(in: body, line: 2, today: "2026-11-30")?.contains("- [x] Once") == true)
        // The index keeps the rule out of the task's text.
        let task = try #require(PageText.index(body).tasks.first)
        #expect(task.text == "Water the plants")
        #expect(task.due == "2026-12-01")
        #expect(task.repeats == "every week")
    }

    /// 5-3: open tasks and dated rows in four groups. A log's rows (no way to
    /// mark one done) never go overdue.
    @Test func tasksAreGroupedByDate() async throws {
        let store = try makeStore()
        _ = try await store.createPage(body: """
            # Errands
            - [ ] Old thing @2026-11-20
            - [x] Done thing @2026-11-21
            - [ ] Now @2026-11-30
            - [ ] Later @2026-12-24 every year
            - [ ] Someday
            """)
        let shelf = try await store.createCollection(title: "Shelf")
        let status = try #require(shelf.schema?.first { $0.type == .select }), date = try #require(shelf.schema?.first { $0.type == .date })
        let late = try await store.addRow(to: shelf.id, title: "Return book", props: [date.key: .date("2026-11-25")])
        try await store.addRow(to: shelf.id, title: "Returned", props: [date.key: .date("2026-11-26"), status.key: .select("Done")])
        try await store.addRow(to: shelf.id, title: "Pick up", props: [date.key: .date("2026-12-02")])
        let log = try await store.createPage(title: "Reading log", kind: .collection)
        let read = PropDef(name: "Read on", type: .date)
        try await store.setSchema(log.id, [read])
        try await store.addRow(to: log.id, title: "Old entry", props: [read.key: .date("2026-11-01")])
        try await store.addRow(to: log.id, title: "Today's entry", props: [read.key: .date("2026-11-30")])

        let g = store.taskGroups(today: "2026-11-30")
        #expect(g.overdue.map(\.text) == ["Old thing", "Return book"])
        #expect(g.today.map(\.text) == ["Now", "Today's entry"])
        #expect(g.upcoming.map(\.text) == ["Pick up", "Later"], "\(g.upcoming)")
        #expect(g.upcoming.last?.repeats == "every year")
        #expect(g.noDate.map(\.text) == ["Someday"])

        // Checking a row from the Tasks view: its Done option.
        try await store.setRowDone(late.id, true)
        #expect(store.page(late.id)?.props[status.key] == .select("Done"))
        #expect(store.taskGroups(today: "2026-11-30").overdue.map(\.text) == ["Old thing"])
    }

    /// 5-1: every day with a note, newest first; today always; blank days marked.
    /// Tasks' New Task row: the task lands at the end of the day's note, due that day (so it shows
    /// under Today), unless what was typed has a date of its own.
    @Test func addTaskWritesToTheDaysNote() async throws {
        let store = try makeStore()
        let day = "2026-12-01"
        _ = try await store.updateBody(try await store.dailyPage(day).id, body: "# Day\nA line already here.")
        try await store.addTask("  Call the printer  ", on: day)
        try await store.addTask("Send the draft @2026-12-04", on: day)
        let body = try #require(store.page(try await store.dailyPage(day).id)).body
        #expect(body.hasSuffix("A line already here.\n- [ ] Call the printer @2026-12-01\n- [ ] Send the draft @2026-12-04\n"))
        let groups = store.taskGroups(today: day)
        #expect(groups.today.map(\.text) == ["Call the printer"])
        #expect(groups.upcoming.map(\.text) == ["Send the draft"])
        #expect(groups.noDate.isEmpty)
    }

    @Test func journalListsDaysNewestFirst() async throws {
        let store = try makeStore()
        let en = Locale(identifier: "en_US")
        let a = try await store.dailyPage("2026-11-27", locale: en)
        try await store.updateBody(a.id, body: a.body + "Wrote something.\n")
        _ = try await store.dailyPage("2026-11-28", locale: en)          // opened, never written in
        let c = try await store.dailyPage("2026-12-02", locale: en)      // a future day with a plan
        try await store.updateBody(c.id, body: c.body + "- [ ] Dentist\n")
        let days = store.journalDays(today: "2026-11-30")
        #expect(days.map(\.iso) == ["2026-12-02", "2026-11-30", "2026-11-28", "2026-11-27"])
        #expect(days.map(\.isBlank) == [false, true, true, false])
        #expect(days[1].pageId == nil)
        #expect(days[3].pageId == a.id)
    }

    /// M5-8: only days with writing, today and days opened this session show;
    /// skipped days between two shown days become one gap.
    @Test func journalStreamFoldsBlankDays() {
        func day(_ iso: String, blank: Bool = false) -> JournalDay { JournalDay(iso: iso, pageId: "p" + iso, isBlank: blank) }
        let days = [day("2026-12-02"), day("2026-11-30", blank: true), day("2026-11-29"), day("2026-11-28", blank: true),
                    day("2026-11-27", blank: true), day("2026-11-26"), day("2026-10-01")]
        let stream = JournalStream(days: days, today: "2026-11-30", opened: ["2026-11-27"])
        #expect(stream.items == [.day("2026-12-02"), .gap(newer: "2026-12-02", older: "2026-11-30"), .day("2026-11-30"),
                                 .day("2026-11-29"), .gap(newer: "2026-11-29", older: "2026-11-27"), .day("2026-11-27"),
                                 .day("2026-11-26"), .gap(newer: "2026-11-26", older: "2026-10-01"), .day("2026-10-01")])
        #expect(stream.isFollowedByGap(0) && !stream.isFollowedByGap(2) && !stream.isFollowedByGap(8))
        #expect(JournalStream.skipped(newer: "2026-12-02", older: "2026-11-30") == ["2026-12-01"])
        #expect(JournalStream.skipped(newer: "2026-03-02", older: "2026-02-26") == ["2026-03-01", "2026-02-28", "2026-02-27"])
        #expect(JournalStream.skipped(newer: "2026-11-26", older: "2026-10-01").count == 55)
        #expect(JournalStream(days: [day("2026-11-30", blank: true)], today: "2026-12-01", opened: []).items.isEmpty)
    }

    /// 3-1 and 3-2: names across the vault (any case, the most used type, the
    /// options in use); a loose page's own order.
    @Test func registryAndPropertyOrder() async throws {
        let store = try makeStore()
        let shelf = try await store.createCollection(title: "Shelf")   // Status (select), Date
        let status = try #require(shelf.schema?.first { $0.name == "Status" })
        try await store.addRow(to: shelf.id, title: "Row", props: [status.key: .select("Paused")])
        let p = try await store.createPage(title: "Loose")
        try await store.addProp(p.id, name: "status", .select("Waiting"))
        try await store.addProp(p.id, name: "Rating", .number(4))
        try await store.addProp(p.id, name: "Author", .text("한강"))
        let q = try await store.createPage(title: "Other")
        try await store.addProp(q.id, name: "Rating", .text("good"))
        try await store.addProp(q.id, name: "Rating", .text("ignored"))   // exists: keeps its value

        let reg = Dictionary(uniqueKeysWithValues: store.propertyRegistry().map { ($0.id, $0) })
        let s = try #require(reg["status"])
        #expect(s.type == .select)
        #expect(s.options == ["Not started", "In progress", "Done", "Paused", "Waiting"])
        #expect(reg["rating"]?.uses == 2)
        #expect(reg["date"]?.type == .date)
        #expect(store.page(q.id)?.props["Rating"] == .text("good"))

        // Added order, not name order; then dragged; a rename keeps its place.
        #expect(store.page(p.id)?.propertyRows(schema: nil).map(\.def.name) == ["status", "Rating", "Author"])
        try await store.setPropOrder(p.id, ["Author", "status", "Rating"])
        try await store.renameProp(p.id, from: "status", to: "State")
        #expect(store.page(p.id)?.propertyRows(schema: nil).map(\.def.name) == ["Author", "State", "Rating"])
        // The order syncs as one field.
        #expect(store.outbox().last { $0.entityId == p.id }?.fields["propOrder"] == .array([.string("Author"), .string("State"), .string("Rating")]))
    }

    /// 4-1: plain-text mentions of a title (and aliases), not links, code or
    /// parts of words; Link turns one into a link.
    @Test func unlinkedMentionsAndLink() async throws {
        let store = try makeStore()
        let tokyo = try await store.createPage(title: "도쿄")
        let paris = try await store.createPage(title: "Paris")
        try await store.setProp(paris.id, key: "Aliases", .multi(["City of Light"]))
        let a = try await store.createPage(body: """
            # 여행
            도쿄에서 사흘. [[도쿄|p:\(tokyo.id)]]는 좋았다.
            `도쿄` in code, and paris in Parisian and Paris.
            Then the city of light.
            """)
        let m = store.unlinkedMentions(of: tokyo.id)
        #expect(m.map(\.line) == [1])
        #expect(m.first?.text == "도쿄")
        let p = store.unlinkedMentions(of: paris.id)
        #expect(p.map(\.text) == ["paris", "Paris", "city of light"])
        #expect(p.allSatisfy { $0.source.id == a.id })
        // Each one where it is in the shown line: past the code's markers, the second "Paris" itself.
        #expect(p.allSatisfy { ($0.context as NSString).substring(with: NSRange($0.contextRange)) == $0.text })
        #expect(p[1].contextRange.lowerBound > p[0].contextRange.upperBound)

        try await store.linkMention(try #require(m.first), to: tokyo.id)
        #expect(store.page(a.id)?.body.contains("[[도쿄|p:\(tokyo.id)]]에서 사흘.") == true)
        #expect(store.unlinkedMentions(of: tokyo.id).isEmpty)
    }

    /// S-31: a mention or search hit in a table row reads as the row's cells, not its pipes,
    /// with the mention still marked where it is; Link still finds it in the text.
    @Test func tableRowMentionsReadAsCells() async throws {
        let store = try makeStore()
        let author = try await store.createPage(title: "Kazuo Ishiguro")
        let shelf = try await store.createPage(body: """
            # Shelf
            | Title | Author |
            | --- | --- |
            | The Remains of the Day | Kazuo Ishiguro |
            """)
        let m = try #require(store.unlinkedMentions(of: author.id).first)
        #expect(m.context == "The Remains of the Day Kazuo Ishiguro")
        #expect((m.context as NSString).substring(with: NSRange(m.contextRange)) == "Kazuo Ishiguro")
        #expect(PageText.snippet(shelf.body, matching: "Remains") == "The Remains of the Day Kazuo Ishiguro")
        try await store.linkMention(m, to: author.id)
        #expect(store.page(shelf.id)?.body.contains("| [[Kazuo Ishiguro|p:\(author.id)]] |") == true)
    }
}
