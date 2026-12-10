import Foundation
import Testing
@testable import BitKit

@Suite struct StoreTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// The first line is the title, with or without `#`, without markers.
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

    /// The op format is a contract with the server (field names, value encodings): a full
    /// create sends every synced field, an edit only what changed, a property as
    /// `props.<key>: {type, value}` (null when removed), a body with its lineage (`bodyVV`).
    /// Body saves while typing coalesce into the one unsent op (the create stays an op of its
    /// own), and the page's clock for `body` matches the op that carries it.
    @Test func opPayloadsKeepTheirShapeAndTypingCoalesces() async throws {
        let store = try makeStore()
        let page = try await store.createPage(title: "Draft")
        let create = try #require(store.outbox().first)
        #expect(create.entity == "page" && create.entityId == page.id)
        #expect(create.fields == [
            "parentId": .null, "sortKey": .string(page.sortKey), "kind": .string("note"), "body": .string("# Draft\n"),
            "icon": .null, "iconColor": .null, "font": .null, "width": .null, "printTemplate": .null, "pinned": .bool(false),
            "createdAt": .number((page.createdAt.timeIntervalSince1970 * 1000).rounded()), "trashedAt": .null,
            "dailyDate": .null, "schema": .null, "views": .null, "share": .null, "propOrder": .null, "query": .null,
            "bodyVV": .object([:]),
        ])
        try await store.updateBody(page.id, body: "# Draft\nOne")
        try await store.updateBody(page.id, body: "Draft\nOne two")
        let typed = store.outbox()
        #expect(typed.count == 2)
        #expect(typed[0].fields["kind"] != nil && typed[1].fields["kind"] == nil)
        #expect(typed[1].fields["body"] == .string("# Draft\nOne two"))
        #expect(store.page(page.id)?.clocks["body"] == typed[1].hlc)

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

        let daily = try await nextOp { _ = try await store.dailyPage("2026-11-29") }
        #expect(daily["dailyDate"] == .string("2026-11-29") && daily["kind"] == .string("daily") && daily["sortKey"] == .string("2026-11-29"))
        #expect(Set(daily.keys) == Set(create.fields.keys))

        let lost = try await nextOp { try await store.addRevision(page.id, body: "# Lost\n", reason: .conflict) }
        #expect(lost["pageId"] == .string(page.id) && lost["body"] == .string("# Lost\n") && lost["reason"] == .string("conflict"))
        guard case .number? = lost["at"], case .string? = lost["device"], lost.count == 5 else { Issue.record("revision op: \(lost)"); return }
    }

    /// Links, dates and tasks are indexed from the body; trash hides a subtree; the daily
    /// page's id comes from its date, so two devices make the same one. A page-link property's
    /// pages list the page as a backlink, named by the property, showing its current title.
    @Test func indexBacklinksAndTrash() async throws {
        do {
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

            let daily = try await store.dailyPage("2026-11-29")
            #expect(daily.id == PageID.daily("2026-11-29"))
            #expect(daily.title == "2026-11-29")
            #expect(daily.body.hasPrefix("# 2026-11-29\n"))

            // Notes made before still titled in words get their date, once; a title written by hand stays.
            let en = try await store.dailyPage("2026-11-27"), ko = try await store.dailyPage("2026-11-28"), own = try await store.dailyPage("2026-11-26")
            try await store.updateBody(en.id, body: "# Friday, November 27\nWrote.\n")
            try await store.updateBody(ko.id, body: "# 11월 28일 토요일\n쓴 것.")
            try await store.updateBody(own.id, body: "# Thanksgiving\n")
            #expect(try await store.retitleDailyNotes() == 2)
            #expect(store.page(en.id)?.body == "# 2026-11-27\nWrote.\n")
            #expect(store.page(ko.id)?.body == "# 2026-11-28\n쓴 것.")
            #expect(store.page(own.id)?.title == "Thanksgiving")
            try await store.updateBody(en.id, body: "# Friday, November 27\n")
            #expect(try await store.retitleDailyNotes() == 0)          // once per store
        }
        do {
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

            try await store.rename(author.id, to: "한강")
            let value = try #require(store.page(book.id)?.props[by.key])
            #expect(value.display(titles: { store.summary($0)?.title }) == "한강")
        }
    }

    /// Moving a page out of a collection keeps its values (column keys become names); moving it
    /// into one maps names to its columns. A move lands where it was dropped, and a page can't
    /// go under itself or its own child. Duplicate copies a page's body and properties, right
    /// after it; a daily page can't be duplicated.
    @Test func movesAndDuplicates() async throws {
        do {
            let store = try makeStore()
            let shelf = try await store.createCollection(title: "Shelf")
            let status = try #require(shelf.schema?.first { $0.name == "Status" })
            let row = try await store.addRow(to: shelf.id, title: "Piranesi", props: [status.key: .select("Done")])
            try await store.move(row.id, toParent: nil, index: 0)
            #expect(store.page(row.id)?.props == ["Status": .select("Done")])
            #expect(store.page(row.id)?.propOrder == ["Status"])           // the columns' order
            // A loose page with a matching name joins: its value lands in the column.
            try await store.setProp(row.id, key: "Status", .text("In progress"))   // edited while loose (as text)
            try await store.move(row.id, toParent: shelf.id, index: 0)
            #expect(store.page(row.id)?.props == [status.key: .select("In progress")])
            #expect(store.collectionRows(shelf.id).first?.value(status) == .select("In progress"))

            let a = try await store.createPage(title: "A")
            let b = try await store.createPage(title: "B")
            let c = try await store.createPage(title: "C")
            try await store.move(c.id, toParent: nil, index: 0)
            #expect(store.summaries().filter { $0.parentId == nil && $0.kind == .note }.map(\.title) == ["C", "A", "B"])
            await #expect(throws: StoreError.self) { try await store.move(a.id, toParent: a.id, index: 0) }
            try await store.move(a.id, toParent: b.id, index: 0)
            await #expect(throws: StoreError.self) { try await store.move(b.id, toParent: a.id, index: 0) }
        }
        do {
            let store = try makeStore()
            let page = try await store.createPage(body: "# Errands\n- [ ] Call mom\n")
            let next = try await store.createPage(title: "Next")
            try await store.setProp(page.id, key: "Status", .select("Draft"))
            let copy = try #require(try await store.duplicate(page.id))
            #expect(copy.title == "Errands copy")
            #expect(copy.props["Status"] == .select("Draft"))
            #expect(copy.body == "# Errands copy\n- [ ] Call mom\n")
            let order = store.summaries().filter { $0.parentId == nil && $0.kind == .note }.sorted { $0.sortKey < $1.sortKey }.map(\.id)
            #expect(order == [page.id, copy.id, next.id])
            #expect(try await store.duplicate(try await store.dailyPage("2026-11-30").id) == nil)
        }
    }

    /// Names across the vault (any case, the most used type, the options in use); a loose
    /// page's own order (added order, then dragged; a rename keeps its place), synced as one field.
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

        #expect(store.page(p.id)?.propertyRows(schema: nil).map(\.def.name) == ["status", "Rating", "Author"])
        try await store.setPropOrder(p.id, ["Author", "status", "Rating"])
        try await store.renameProp(p.id, from: "status", to: "State")
        #expect(store.page(p.id)?.propertyRows(schema: nil).map(\.def.name) == ["Author", "State", "Rating"])
        #expect(store.outbox().last { $0.entityId == p.id }?.fields["propOrder"] == .array([.string("Author"), .string("State"), .string("Rating")]))
    }

    /// Plain-text mentions of a title (and aliases), not links, code or parts of words; Link
    /// turns one into a link. In a table row a mention reads as the row's cells, not its pipes,
    /// still marked where it is.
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

        let author = try await store.createPage(title: "Kazuo Ishiguro")
        let shelf = try await store.createPage(body: """
            # Shelf
            | Title | Author |
            | --- | --- |
            | The Remains of the Day | Kazuo Ishiguro |
            """)
        let cell = try #require(store.unlinkedMentions(of: author.id).first)
        #expect(cell.context == "The Remains of the Day Kazuo Ishiguro")
        #expect((cell.context as NSString).substring(with: NSRange(cell.contextRange)) == "Kazuo Ishiguro")
        #expect(PageText.snippet(shelf.body, matching: "Remains") == "The Remains of the Day Kazuo Ishiguro")
        try await store.linkMention(cell, to: author.id)
        #expect(store.page(shelf.id)?.body.contains("| [[Kazuo Ishiguro|p:\(author.id)]] |") == true)
    }

    /// 3.17: a one-word name of 3 letters or fewer is too common to look for; Korean ones and
    /// names of more words still count.
    @Test func shortNamesAreNotMentioned() async throws {
        let store = try makeStore()
        let art = try await store.createPage(title: "Art")
        let history = try await store.createPage(title: "Art history")
        _ = try await store.createPage(body: "# Notes\nArt is long. Art history too.")
        #expect(store.unlinkedMentions(of: art.id).isEmpty)
        #expect(store.unlinkedMentions(of: history.id).map(\.text) == ["Art history"])
        #expect(Store.isMentionable("도쿄") && Store.isMentionable("Kyoto") && Store.isMentionable("AI lab"))
        #expect(!Store.isMentionable("Go") && !Store.isMentionable("Art") && !Store.isMentionable("X"))
    }

    /// Stepping through days writes nothing: a day with no page opens unsaved, as the page it
    /// would be (its id, the template's text). Its first edit makes it, with the edit, in one
    /// transaction; a day that has a page opens as it is.
    @Test func visitingADayWritesNothingUntilItsFirstEdit() async throws {
        let store = try makeStore()
        let written = try await store.dailyPage("2026-11-29")
        let ops = store.outbox().count
        #expect(store.dailyDraft("2026-11-29").body == written.body && store.unsavedDay(written.id) == nil)

        let days = ["2026-11-28", "2026-11-27", "2026-11-26"].map(store.dailyDraft)
        #expect(days.map(\.id) == ["2026-11-28", "2026-11-27", "2026-11-26"].map(PageID.daily))
        #expect(days.allSatisfy { store.page($0.id) == nil } && store.outbox().count == ops)
        let day = days[1]
        #expect(day.kind == .daily && day.dailyDate == "2026-11-27" && day.title == "2026-11-27" && day.body == written.body.replacingOccurrences(of: "2026-11-29", with: "2026-11-27"))
        #expect(store.pageOrUnsavedDay(day.id)?.body == day.body)

        try await store.updateBody(day.id, body: day.body + "Walked to the river.\n")
        let made = try #require(store.page(day.id))
        #expect(made.body.hasSuffix("Walked to the river.\n") && made.kind == .daily && made.dailyDate == "2026-11-27")
        #expect(store.unsavedDay(day.id) == nil && store.outbox().filter { $0.entityId == day.id }.count == 2)
        #expect(store.page(days[0].id) == nil && store.page(days[2].id) == nil)
        // A page that was never opened unsaved still isn't made by a write.
        await #expect(throws: StoreError.self) { try await store.updateBody(PageID.daily("2026-11-25"), body: "x") }
    }

    /// A day in the Trash opens as a fresh start (the template's text). Typing in it, or sharing
    /// it, brings the page back as it showed, and its old body is kept as a revision first, even
    /// right after the last one (the 30-minute throttle once lost it: typing restored the page
    /// with template + typing and nothing held the old text).
    @Test func startingATrashedDayOverKeepsItsBody() async throws {
        let store = try makeStore()
        for (iso, share) in [("2026-11-27", false), ("2026-11-26", true)] {
            let made = try await store.dailyPage(iso)
            let written = made.body + "Ten minutes of notes.\n"
            try await store.updateBody(made.id, body: made.body + "Ten minutes")
            try await store.updateBody(made.id, body: written)
            try await store.trash(made.id)

            let draft = store.dailyDraft(iso)
            #expect(draft.body == made.body)
            if share {
                try await store.makeUnsavedDay(made.id)
            } else {
                try await store.updateBody(made.id, body: draft.body + "Again.\n")
            }
            let page = try #require(store.page(made.id))
            #expect(page.trashedAt == nil && page.body == draft.body + (share ? "" : "Again.\n"))
            let kept = store.revisions(made.id).filter { $0.body == written }
            #expect(kept.map(\.reason) == [.trash])
            #expect(store.outbox().contains { $0.entity == "revision" && $0.fields["body"] == .string(written) })
        }
    }

    /// An unsaved day whose page comes from another device is unsaved no more: a later write
    /// goes to that page, so one trashed (or deleted) since stays in the Trash (or gone).
    @Test func anUnsavedDayMadeElsewhereIsAPageHere() async throws {
        let clock = SimClock()
        let a = try Store.sim("aaaa0001", clock: clock), b = try Store.sim("bbbb0002", clock: clock)
        func deliver(_ from: Store, to: Store) async throws {
            let rows = from.pendingOps(includeInFlight: true, limit: 1_000)
            try await from.acknowledge(rows.map { SyncAck(opId: $0.opId, seq: 1) })
            try await to.applyRemote(rows.map(\.op), lastSeq: nil)
        }
        let id = b.dailyDraft("2026-11-26").id
        let made = try await a.dailyPage("2026-11-26")
        try await a.updateBody(id, body: made.body + "From the Mac.\n")
        try await deliver(a, to: b)
        #expect(b.unsavedDays.withLock { $0[id] } == nil)

        clock.advance(1_000)
        try await b.trash(id)
        try await b.updateBody(id, body: made.body + "From the Mac.\nLate save.\n")
        #expect(b.page(id)?.trashedAt != nil)
        try await b.deleteForever(id)
        await #expect(throws: StoreError.self) { try await b.updateBody(id, body: "x") }
        #expect(b.page(id) == nil)
    }

    /// Q-09: a Recent card's preview reads as text: no table pipes, rules, fences or marks.
    @Test func previewSkipsTablesAndRules() {
        let body = "# Page\nIntro **line**\n---\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\n```swift\nlet x = 1\n```\n- item\ntail line"
        #expect(PageText.preview(body) == "Intro line item tail line")
    }

    /// The YAML subset, and a page exported with properties imports with the same properties
    /// (loose, and into a collection by column).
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
}

@Suite struct MergeTests {

    /// Different paragraphs both survive; the same paragraph picks the winner (one conflict);
    /// identical edits are no conflict; lines both sides only added at the same spot are all
    /// kept, the winner's last.
    @Test(arguments: [
        ("# T\none\ntwo\nthree", "# T\none (mac)\ntwo\nthree", "# T\none\ntwo\nthree\nfour (phone)", ParagraphMerge.Side.remote,
         "# T\none (mac)\ntwo\nthree\nfour (phone)", 0),
        ("# T\nshared\nend", "# T\nshared, edited on the Mac\nend", "# T\nshared, edited on the phone\nend", .remote,
         "# T\nshared, edited on the phone\nend", 1),
        ("# T\nshared\nend", "# T\nshared, edited on the Mac\nend", "# T\nshared, edited on the phone\nend", .local,
         "# T\nshared, edited on the Mac\nend", 1),
        ("# T\nshared\nend", "# T\nshared, edited\nend", "# T\nshared, edited\nend", .remote, "# T\nshared, edited\nend", 0),
        ("a\nb", "a\nx\nb", "a\ny\nb", .local, "a\ny\nx\nb", 0),
        ("a\nb", "a\nx\nb", "a\ny\nb", .remote, "a\nx\ny\nb", 0),
    ])
    func paragraphMerge(base: String, local: String, remote: String, winner: ParagraphMerge.Side, text: String, conflicts: Int) {
        #expect(ParagraphMerge.merge(base: base, local: local, remote: remote, winner: winner) == .init(text: text, conflicts: conflicts))
    }
}

/// An open page's saves coming back from the store (`SaveEchoes`, as `PageSession` uses it).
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
