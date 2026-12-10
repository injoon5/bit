import Foundation
import Testing
@testable import BitKit

/// Tasks: repeat rules, the Tasks view's groups, the day's agenda, the journal.
@Suite struct TaskTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// The rule after a date, the next date, and checking a repeating task.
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

    /// Open tasks and dated rows in four groups; a log's rows (no way to mark one done) never go
    /// overdue. New Task lands at the end of the day's note, due that day unless what was typed
    /// has a date of its own. Reschedule rewrites a line's date (a repeat rule stays) or adds
    /// one, and gives a row its date property. A day's agenda: overdue unchecked tasks, and rows
    /// dated that day or overdue and not done; checking from it ticks a line or gives a row its
    /// Done option.
    @Test func tasksViewAndAgenda() async throws {
        do {
            let store = try makeStore()
            let errands = try await store.createPage(body: """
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

            // New Task.
            let day = "2026-12-01"
            _ = try await store.updateBody(try await store.dailyPage(day).id, body: "# Day\nA line already here.")
            try await store.addTask("  Call the printer  ", on: day)
            try await store.addTask("Send the draft @2026-12-04", on: day)
            let dayBody = try #require(store.page(try await store.dailyPage(day).id)).body
            #expect(dayBody.hasSuffix("A line already here.\n- [ ] Call the printer @2026-12-01\n- [ ] Send the draft @2026-12-04\n"))
            let onDay = store.taskGroups(today: day)
            #expect(onDay.today.map(\.text) == ["Call the printer"])
            #expect(onDay.upcoming.map(\.text).contains("Send the draft"))

            // Reschedule.
            #expect(EditCommands.setTaskDate(in: "# P\n- [ ] Water @2026-12-01 every week\n", line: 1, to: "2026-12-03")
                    == "# P\n- [ ] Water @2026-12-03 every week\n")
            #expect(EditCommands.setTaskDate(in: "# P\n- [ ] Call mom  \n", line: 1, to: "2026-12-03") == "# P\n- [ ] Call mom @2026-12-03\n")
            #expect(EditCommands.setTaskDate(in: "# P\nnot a task\n", line: 1, to: "2026-12-03") == nil)
            let someday = try #require(store.taskGroups(today: "2026-11-30").noDate.first)
            try await store.reschedule(someday, to: "2026-12-05")
            #expect(store.page(errands.id)?.body.contains("- [ ] Someday @2026-12-05") == true)
            #expect(store.taskGroups(today: "2026-11-30").noDate.isEmpty)
            let pickUp = try #require(store.taskGroups(today: "2026-11-30").upcoming.first { $0.text == "Pick up" })
            try await store.reschedule(pickUp, to: "2026-12-09")
            #expect(store.page(pickUp.page.id)?.props[date.key] == .date("2026-12-09"))
        }
        do {
            let store = try makeStore()
            _ = try await store.createPage(body: "# Errands\n- [ ] Old thing @2026-11-20\n- [x] Done thing @2026-11-21\n- [ ] Later @2026-12-24\n")
            let shelf = try await store.createCollection(title: "Shelf")
            let status = try #require(shelf.schema?.first { $0.type == .select }), date = try #require(shelf.schema?.first { $0.type == .date })
            try await store.addRow(to: shelf.id, title: "Return book", props: [date.key: .date("2026-11-25"), status.key: .select("In progress")])
            try await store.addRow(to: shelf.id, title: "Returned", props: [date.key: .date("2026-11-26"), status.key: .select("Done")])
            try await store.addRow(to: shelf.id, title: "Today's", props: [date.key: .date("2026-11-29")])
            let today = store.agenda("2026-11-29", today: "2026-11-29")
            #expect(Set(today.map(\.text)) == ["Old thing", "Return book", "Today's"])
            #expect(today.filter(\.isRow).allSatisfy { $0.collection == "Shelf" })
            // Another day: only what is dated that day, nothing overdue.
            #expect(store.agenda("2026-11-25", today: "2026-11-29").map(\.text) == ["Return book"])
            for item in today where item.text != "Today's" { try await store.toggle(item) }
            #expect(store.agenda("2026-11-29", today: "2026-11-29").map(\.text) == ["Today's"])
            // Unchecking a done row (the Mac footer's box) opens it again.
            let returned = try #require(store.agenda("2026-11-25", today: "2026-11-29").first)
            #expect(returned.checked)
            try await store.toggle(returned)
            #expect(Set(store.agenda("2026-11-29", today: "2026-11-29").map(\.text)) == ["Return book", "Today's"])
        }
    }

    /// Upcoming a day at a time: the six days after today each their own section, then Later.
    /// A drop's date: a day takes its date, Later the date of the task dropped on, No Date
    /// none, Overdue nothing; a repeating task or a row never goes to No Date. Remove Date
    /// takes a line's `@date` off (with its space), never a repeating one's, and a row's
    /// date property.
    @Test func sectionsDropsAndRemoveDate() async throws {
        let today = "2026-11-30"
        #expect(TaskSection(due: "2026-11-29", today: today) == .overdue)
        #expect(TaskSection(due: today, today: today) == .today)
        #expect(TaskSection(due: "2026-12-01", today: today) == .day("2026-12-01"))
        #expect(TaskSection(due: "2026-12-06", today: today) == .day("2026-12-06"))
        #expect(TaskSection(due: "2026-12-07", today: today) == .later)
        #expect(TaskSection(due: nil, today: today) == .noDate)
        let all = TaskSection.all(today: today)
        #expect(all.count == 10 && all.first == .overdue && all.last == .noDate && all[2] == .day("2026-12-01") && all[7] == .day("2026-12-06"))

        let store = try makeStore()
        let page = try await store.createPage(body: """
            # Plans
            - [ ] Lunch @2026-12-02
            - [ ] Party @2026-12-20
            - [ ] Water @2026-12-01 every week
            - [ ] @2026-12-03 Dentist
            - [ ] Someday
            """)
        let shelf = try await store.createCollection(title: "Shelf")
        let date = try #require(shelf.schema?.first { $0.type == .date })
        try await store.addRow(to: shelf.id, title: "Return book", props: [date.key: .date("2026-12-04")])
        let sections = store.taskGroups(today: today).bySection(today: today)
        #expect(sections[.day("2026-12-02")]?.map(\.text) == ["Lunch"])
        #expect(sections[.later]?.map(\.text) == ["Party"])
        #expect(sections[.day("2026-12-04")]?.first?.isRow == true)
        let lunch = try #require(sections[.day("2026-12-02")]?.first)
        let party = try #require(sections[.later]?.first)
        let water = try #require(sections[.day("2026-12-01")]?.first)
        let row = try #require(sections[.day("2026-12-04")]?.first)
        let someday = try #require(sections[.noDate]?.first)

        #expect(TaskSection.day("2026-12-05").dropDue(today: today) == .on("2026-12-05"))
        #expect(TaskSection.today.dropDue(today: today) == .on(today))
        #expect(TaskSection.later.dropDue(today: today, near: party) == .on("2026-12-20"))
        #expect(TaskSection.later.dropDue(today: today) == nil)
        #expect(TaskSection.overdue.dropDue(today: today) == nil)
        #expect(TaskSection.noDate.dropDue(today: today) == TaskDue.none)
        #expect(TaskDue.none.changes(lunch) && !TaskDue.none.changes(water) && !TaskDue.none.changes(row) && !TaskDue.none.changes(someday))
        #expect(!TaskDue.on("2026-12-02").changes(lunch) && TaskDue.on(today).changes(lunch))

        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] Call @2026-12-03 mom\n", line: 1) == "# P\n- [ ] Call mom\n")
        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] Call mom @2026-12-03  \n", line: 1) == "# P\n- [ ] Call mom\n")
        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] @2026-12-03 Dentist\n", line: 1) == "# P\n- [ ] Dentist\n")
        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] Water @2026-12-01 every week\n", line: 1) == nil)
        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] No date\n", line: 1) == nil)
        #expect(EditCommands.clearTaskDate(in: "# P\nme@2026-12-03\n", line: 1) == nil)

        try await store.reschedule(lunch, to: nil)
        let dentist = try #require(store.taskGroups(today: today).bySection(today: today)[.day("2026-12-03")]?.first)
        try await store.reschedule(dentist, to: nil)
        try await store.reschedule(water, to: nil)        // repeats: stays as it was
        #expect(store.page(page.id)?.body == "# Plans\n- [ ] Lunch\n- [ ] Party @2026-12-20\n- [ ] Water @2026-12-01 every week\n- [ ] Dentist\n- [ ] Someday")
        // Undo puts the date back where Tasks would: at the end.
        try await store.reschedule(TaskItem(page: lunch.page, line: 1, text: "Lunch", due: nil, checked: false), to: "2026-12-02")
        #expect(store.page(page.id)?.body.hasPrefix("# Plans\n- [ ] Lunch @2026-12-02\n") == true)
        try await store.reschedule(row, to: nil)
        #expect(store.page(row.page.id)?.props[date.key] == nil)

        // Every date comes off (a second one would become the due date); a repeating line keeps them.
        #expect(EditCommands.clearTaskDate(in: "# P\n- [ ] Ship @2026-12-03 review @2026-12-10\n", line: 1) == "# P\n- [ ] Ship review\n")
    }

    /// Undo Reschedule puts the line back exactly as it was (its date where it stood, a second
    /// date it lost): where it was, or where it moved to since; a line edited since is left alone.
    @Test func revertPutsTheLineBackExactly() async throws {
        let store = try makeStore()
        let page = try await store.createPage(body: "# Plans\n- [ ] Ship @2026-12-03 review @2026-12-10\n- [ ] Call @2026-12-04 mom")
        let today = "2026-11-30"
        let tasks = store.taskGroups(today: today).bySection(today: today)
        let ship = try #require(tasks[.day("2026-12-03")]?.first)
        let call = try #require(tasks[.day("2026-12-04")]?.first)

        let removed = try #require(try await store.reschedule(ship, to: nil))
        #expect(removed == TaskLineEdit(pageId: page.id, line: 1, before: "- [ ] Ship @2026-12-03 review @2026-12-10", after: "- [ ] Ship review"))
        let redo = try #require(try await store.revert(removed))
        #expect(store.page(page.id)?.body == "# Plans\n- [ ] Ship @2026-12-03 review @2026-12-10\n- [ ] Call @2026-12-04 mom")
        #expect(redo.before == removed.after && redo.after == removed.before)

        // A line added above it since: the line is found by its text.
        let moved = try #require(try await store.reschedule(call, to: "2026-12-05"))
        try await store.updateBody(page.id, body: "# Plans\nNew first line\n- [ ] Ship @2026-12-03 review @2026-12-10\n- [ ] Call @2026-12-05 mom")
        try await store.revert(moved)
        #expect(store.page(page.id)?.body.hasSuffix("- [ ] Call @2026-12-04 mom") == true)

        // Edited since: nothing is written.
        let again = try #require(try await store.reschedule(TaskItem(page: call.page, line: 3, text: "Call mom", due: "2026-12-04", checked: false), to: "2026-12-06"))
        try await store.updateBody(page.id, body: "# Plans\nNew first line\n- [ ] Ship @2026-12-03 review @2026-12-10\n- [ ] Call @2026-12-06 dad")
        #expect(try await store.revert(again) == nil)
        #expect(store.page(page.id)?.body.hasSuffix("- [ ] Call @2026-12-06 dad") == true)
    }

    /// Every day with a note, newest first; today always; blank days marked. The stream shows
    /// only days with writing, today and days opened this session; skipped days between two
    /// shown days become one gap.
    @Test func journalListsDaysAndFoldsBlankOnes() async throws {
        let store = try makeStore()
        let a = try await store.dailyPage("2026-11-27")
        try await store.updateBody(a.id, body: a.body + "Wrote something.\n")
        _ = try await store.dailyPage("2026-11-28")          // opened, never written in
        let c = try await store.dailyPage("2026-12-02")      // a future day with a plan
        try await store.updateBody(c.id, body: c.body + "- [ ] Dentist\n")
        let days = store.journalDays(today: "2026-11-30")
        #expect(days.map(\.iso) == ["2026-12-02", "2026-11-30", "2026-11-28", "2026-11-27"])
        #expect(days.map(\.isBlank) == [false, true, true, false])
        #expect(days[1].pageId == nil)
        #expect(days[3].pageId == a.id)

        func day(_ iso: String, blank: Bool = false) -> JournalDay { JournalDay(iso: iso, pageId: "p" + iso, isBlank: blank) }
        let shown = [day("2026-12-02"), day("2026-11-30", blank: true), day("2026-11-29"), day("2026-11-28", blank: true),
                     day("2026-11-27", blank: true), day("2026-11-26"), day("2026-10-01")]
        let stream = JournalStream(days: shown, today: "2026-11-30", opened: ["2026-11-27"])
        #expect(stream.items == [.day("2026-12-02"), .gap(newer: "2026-12-02", older: "2026-11-30"), .day("2026-11-30"),
                                 .day("2026-11-29"), .gap(newer: "2026-11-29", older: "2026-11-27"), .day("2026-11-27"),
                                 .day("2026-11-26"), .gap(newer: "2026-11-26", older: "2026-10-01"), .day("2026-10-01")])
        #expect(stream.isFollowedByGap(0) && !stream.isFollowedByGap(2) && !stream.isFollowedByGap(8))
        #expect(JournalStream.skipped(newer: "2026-12-02", older: "2026-11-30") == ["2026-12-01"])
        #expect(JournalStream.skipped(newer: "2026-03-02", older: "2026-02-26") == ["2026-03-01", "2026-02-28", "2026-02-27"])
        #expect(JournalStream.skipped(newer: "2026-11-26", older: "2026-10-01").count == 55)
        #expect(JournalStream(days: [day("2026-11-30", blank: true)], today: "2026-12-01", opened: []).items.isEmpty)
        // A day opened with no page yet (unsaved, `dailyDraft`) shows in its place.
        #expect(JournalStream(days: [day("2026-11-30"), day("2026-11-26")], today: "2026-11-30", opened: ["2026-11-28"]).items
                == [.day("2026-11-30"), .gap(newer: "2026-11-30", older: "2026-11-28"), .day("2026-11-28"),
                    .gap(newer: "2026-11-28", older: "2026-11-26"), .day("2026-11-26")])
    }
}
