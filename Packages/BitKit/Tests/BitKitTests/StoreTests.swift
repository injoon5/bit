import Foundation
import Testing
@testable import BitKit

@Suite struct StoreTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// Q14: the first line is the title, with or without `#`, without markers.
    @Test func titleDerivationAndNormalization() {
        #expect(PageText.title(fromBody: "# On writing slowly\nbody") == "On writing slowly")
        #expect(PageText.title(fromBody: "No hash here\nbody") == "No hash here")
        #expect(PageText.title(fromBody: "## **Bold** and [[Link|p:abc]] @2026-11-29") == "Bold and Link 2026-11-29")
        #expect(PageText.title(fromBody: "\nbody") == "")
        #expect(PageText.title(fromBody: "") == "")
        // The `#` comes back on save; `#tag` is content, not a marker.
        #expect(PageText.normalizedBody("Title\nrest") == "# Title\nrest")
        #expect(PageText.normalizedBody("### Title") == "# Title")
        #expect(PageText.normalizedBody("#tag first") == "# #tag first")
        #expect(PageText.normalizedBody("# Title\n") == "# Title\n")
        #expect(PageText.normalizedBody("\nno title") == "\nno title")
    }

    /// PLAN §4, M1-2: every change writes its op; body saves while typing
    /// coalesce into the one unsent op, and the page's clock for `body`
    /// matches the op that carries it. (M9: the create stays an op of its
    /// own, with the clock of when the page was made.)
    @Test func typingCoalescesIntoOneUnsentOp() async throws {
        let store = try makeStore()
        let page = try await store.createPage(title: "Draft")
        #expect(store.outbox().map(\.entityId) == [page.id])
        try await store.updateBody(page.id, body: "# Draft\nOne")
        try await store.updateBody(page.id, body: "Draft\nOne two")
        let rows = store.outbox()
        #expect(rows.count == 2)
        #expect(rows[0].fields["kind"] != nil && rows[1].fields["kind"] == nil)
        #expect(rows[1].fields["body"] == .string("# Draft\nOne two"))
        #expect(store.page(page.id)?.clocks["body"] == rows[1].hlc)
        #expect(store.page(page.id)?.title == "Draft")
    }

    /// The op format is a contract with the server (field names, value
    /// encodings): a full create sends every synced field, an edit only what
    /// changed, a property as `props.<key>: {type, value}` (null when removed), a body with
    /// its lineage (`bodyVV`) and base.
    @Test func opPayloadsKeepTheirShape() async throws {
        let store = try makeStore()
        let page = try await store.createPage(title: "Draft")
        let create = try #require(store.outbox().first)
        #expect(create.entity == "page" && create.entityId == page.id)
        #expect(create.fields == [
            "parentId": .null, "sortKey": .string(page.sortKey), "kind": .string("note"), "body": .string("# Draft\n"),
            "icon": .null, "iconColor": .null, "font": .null, "width": .null, "printTemplate": .null, "pinned": .bool(false),
            "createdAt": .number((page.createdAt.timeIntervalSince1970 * 1000).rounded()), "trashedAt": .null,
            "dailyDate": .null, "schema": .null, "views": .null, "share": .null, "propOrder": .null, "query": .null,
            // M9-c: the body's lineage (a new page's body was made from nothing).
            "bodyVV": .object([:]),
        ])
        func nextOp(_ change: () async throws -> Void) async throws -> [String: JSONValue] {
            try await store.markSent(store.outbox().map(\.opId))
            try await change()
            return try #require(store.outbox().last).fields
        }
        let added = try await nextOp { try await store.addProp(page.id, name: "Rating", .number(4)) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(added), as: UTF8.self)
            == #"{"propOrder":["Rating"],"props.Rating":{"type":"number","value":4}}"#)
        #expect(try await nextOp { try await store.setProp(page.id, key: "Rating", nil) } == ["props.Rating": .null])
        #expect(try await nextOp { try await store.setPinned(page.id, true) } == ["pinned": .bool(true)])

        let shelf = try await store.createPage(title: "Shelf", kind: .collection)
        let schema = try await nextOp { try await store.setSchema(shelf.id, [PropDef(key: "k1", name: "Status", type: .select, options: ["Done"])]) }
        #expect(String(decoding: try encoder.encode(schema), as: UTF8.self)
            == #"{"schema":[{"key":"k1","name":"Status","options":["Done"],"type":"select"}]}"#)
        let views = try await nextOp { try await store.setViews(shelf.id, [CollectionView(id: "v1", kind: .calendar, dateKey: "k1")]) }
        #expect(String(decoding: try encoder.encode(views), as: UTF8.self)
            == #"{"views":[{"dateKey":"k1","filters":[],"id":"v1","kind":"calendar"}]}"#)

        let daily = try await nextOp { _ = try await store.dailyPage("2026-11-29", locale: Locale(identifier: "en_US")) }
        #expect(daily["dailyDate"] == .string("2026-11-29") && daily["kind"] == .string("daily") && daily["sortKey"] == .string("2026-11-29"))
        #expect(Set(daily.keys) == Set(create.fields.keys))

        let lost = try await nextOp { try await store.addRevision(page.id, body: "# Lost\n", reason: .conflict) }
        #expect(lost["pageId"] == .string(page.id) && lost["body"] == .string("# Lost\n") && lost["reason"] == .string("conflict"))
        guard case .number? = lost["at"], case .string? = lost["device"], lost.count == 5 else { Issue.record("revision op: \(lost)"); return }
    }

    /// Links, dates and tasks are indexed from the body; trash hides a subtree.
    @Test func indexBacklinksAgendaAndTrash() async throws {
        let store = try makeStore()
        let target = try await store.createPage(title: "Target")
        let child = try await store.createPage(title: "Child", parentId: target.id)
        let today = DailyNotes.today()
        let source = try await store.createPage(body: "# Source\nSee [[Target|p:\(target.id)]].\n- [ ] Due @\(today)\n- [x] Done")

        let hits = store.search("Targ")
        #expect(hits.contains { $0.id == target.id && $0.titleMatch })
        #expect(hits.contains { $0.id == source.id })
        #expect(store.search("도쿄").isEmpty)

        #expect(store.taskGroups(today: today).today.map(\.text) == ["Due"])
        try await store.toggleTask(source.id, line: 2)
        #expect(store.page(source.id)?.body.contains("- [x] Due") == true)
        #expect(store.taskGroups(today: today).today.isEmpty)

        try await store.trash(target.id)
        #expect(store.summaries().map(\.id) == [source.id])
        try await store.restore(target.id)
        #expect(Set(store.summaries().map(\.id)) == [target.id, child.id, source.id])

        // The daily page's id comes from its date, so two devices make the same one.
        let daily = try await store.dailyPage("2026-11-29", locale: Locale(identifier: "en_US"))
        #expect(daily.id == PageID.daily("2026-11-29"))
        #expect(daily.title == "Sunday, November 29")
    }

    /// Today's agenda (M4, your call on 2-10): overdue unchecked tasks, and
    /// collection rows dated today or overdue and not done.
    @Test func agendaHasOverdueTasksAndDatedRows() async throws {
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
        // Checking from the agenda: a line is ticked, a row takes its Done option.
        for item in today where item.text != "Today's" { try await store.toggle(item) }
        #expect(store.agenda("2026-11-29", today: "2026-11-29").map(\.text) == ["Today's"])
        // Unchecking a done row (the Mac footer's box) opens it again.
        let returned = try #require(store.agenda("2026-11-25", today: "2026-11-29").first)
        #expect(returned.checked)
        try await store.toggle(returned)
        #expect(Set(store.agenda("2026-11-29", today: "2026-11-29").map(\.text)) == ["Return book", "Today's"])
    }

    /// Search finds property values (M4, 3-4), with the property in the snippet.
    @Test func searchFindsPropertyValues() async throws {
        let store = try makeStore()
        let p = try await store.createPage(body: "# Trip\nNothing about the hotel here.\n")
        try await store.setProp(p.id, key: "Hotel", .text("Shinjuku Granbell"))
        let hits = store.search("granbell")
        #expect(hits.map(\.summary.id) == [p.id])
        #expect(hits.first?.snippet == "Hotel: Shinjuku Granbell")
    }

    /// Moving a page out of a collection keeps its values (column keys become
    /// names); moving it into one maps names to its columns (your OK).
    @Test func propertiesFollowAMoveInAndOutOfACollection() async throws {
        let store = try makeStore()
        let shelf = try await store.createCollection(title: "Shelf")
        let status = try #require(shelf.schema?.first { $0.name == "Status" })
        let row = try await store.addRow(to: shelf.id, title: "Piranesi", props: [status.key: .select("Done")])
        try await store.move(row.id, toParent: nil, index: 0)
        #expect(store.page(row.id)?.props == ["Status": .select("Done")])
        #expect(store.page(row.id)?.propOrder == ["Status"])           // the columns' order (M5-4)
        // A loose page with a matching name joins: its value lands in the column.
        try await store.setProp(row.id, key: "Status", .text("In progress"))   // edited while loose (as text)
        try await store.move(row.id, toParent: shelf.id, index: 0)
        #expect(store.page(row.id)?.props == [status.key: .select("In progress")])
        #expect(store.collectionRows(shelf.id).first?.value(status) == .select("In progress"))
    }

    @Test func fractionalIndexOrdersAndMovesStayBetween() async throws {
        var keys = FractionalIndex.sequence(after: nil, count: 50)
        #expect(keys == keys.sorted())
        let mid = FractionalIndex.between(keys[3], keys[4])
        #expect(keys[3] < mid && mid < keys[4])
        keys = [FractionalIndex.between(nil, "1")]
        #expect(keys[0] < "1")

        let store = try makeStore()
        let a = try await store.createPage(title: "A")
        let b = try await store.createPage(title: "B")
        let c = try await store.createPage(title: "C")
        try await store.move(c.id, toParent: nil, index: 0)
        #expect(store.summaries().map(\.title) == ["C", "A", "B"])
        await #expect(throws: StoreError.self) { try await store.move(a.id, toParent: a.id, index: 0) }
        try await store.move(a.id, toParent: b.id, index: 0)
        await #expect(throws: StoreError.self) { try await store.move(b.id, toParent: a.id, index: 0) }
    }
}

@Suite struct MergeTests {

    @Test func differentParagraphsBothSurvive() {
        let base = "# T\none\ntwo\nthree"
        let local = "# T\none (mac)\ntwo\nthree"
        let remote = "# T\none\ntwo\nthree\nfour (phone)"
        let r = ParagraphMerge.merge(base: base, local: local, remote: remote)
        #expect(r == .init(text: "# T\none (mac)\ntwo\nthree\nfour (phone)", conflicts: 0))
    }

    @Test func sameParagraphConflictPicksWinner() {
        let base = "# T\nshared\nend"
        let local = "# T\nshared, edited on the Mac\nend"
        let remote = "# T\nshared, edited on the phone\nend"
        #expect(ParagraphMerge.merge(base: base, local: local, remote: remote, winner: .remote)
            == .init(text: remote, conflicts: 1))
        #expect(ParagraphMerge.merge(base: base, local: local, remote: remote, winner: .local)
            == .init(text: local, conflicts: 1))
        // Identical edits on both sides are not a conflict.
        #expect(ParagraphMerge.merge(base: base, local: local, remote: local).conflicts == 0)
        // Lines both sides only added at the same spot are all kept, the winner's last (M2-12).
        #expect(ParagraphMerge.merge(base: "a\nb", local: "a\nx\nb", remote: "a\ny\nb", winner: .local)
            == .init(text: "a\ny\nx\nb", conflicts: 0))
        #expect(ParagraphMerge.merge(base: "a\nb", local: "a\nx\nb", remote: "a\ny\nb", winner: .remote)
            == .init(text: "a\nx\ny\nb", conflicts: 0))
    }
}

/// fable-2-2: an open page's saves coming back from the store (`SaveEchoes`, as `PageSession` uses it).
@Suite struct SaveEchoTests {
    /// Two saves inside one commit-plus-delivery window: the first save's echo arrives after the
    /// second save went out. It is ours, so the text never goes back; a change made elsewhere still
    /// merges in, from the last save.
    @Test func anEarlierSaveComingBackIsOurs() {
        var echoes = SaveEchoes(loaded: "# Note\n")
        var text = "# Note\n"
        var shown: [String] = []
        // What `PageSession.observed` does with the page the store sends.
        func received(_ body: String) {
            guard !echoes.isOurs(body), body != text else { return }
            text = echoes.merge(body, into: text).text
            shown.append(text)
        }

        text = "# Note\none\n"
        echoes.saving(text)
        text = "# Note\none\ntwo\n"
        echoes.saving(text)
        received("# Note\none\n")
        #expect(text == "# Note\none\ntwo\n")
        received("# Note\none\ntwo\n")
        #expect(shown.isEmpty)

        // Typing goes on; the next save's echo is skipped (the store sent a later value only).
        text += "three\n"
        echoes.saving(text)
        text += "four\n"
        echoes.saving(text)
        received(text)
        #expect(shown.isEmpty)

        // Another device renames the note: merged into the text, which keeps everything typed.
        received("# Note, renamed\none\ntwo\nthree\nfour\n")
        #expect(text == "# Note, renamed\none\ntwo\nthree\nfour\n")
        #expect(shown == [text])
    }
}
