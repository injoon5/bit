import Foundation

extension Store {

    /// Fills an empty store with the sample tree used for screenshots and
    /// benchmarks (`-BitSeed YES`). Does nothing if the store has pages.
    public func seedSamples(includeLongNote: Bool = true) async throws {
        guard summaries().isEmpty else { return }
        let essays = try await createPage(title: "Essays")
        let craft = try await createPage(body: """
            # Craft, and the cost of whimsy
            Whimsy is a loan against the reader's attention. Apple pays it back with physics: 체크박스가 살짝 튀어 오르는 건 장식이 아니라 피드백이다.
            """, parentId: essays.id)
        let sample = SampleDocuments.editorSample.replacingOccurrences(of: "p:01JD8Y2K", with: "p:\(craft.id)")
        let slowly = try await createPage(body: sample, parentId: essays.id, after: nil)
        try await move(slowly.id, toParent: essays.id, index: 0)
        let native = try await createPage(body: "# Why native still matters\nAppKit and UIKit still do the hard parts: input methods, accessibility, undo.\n", parentId: essays.id)
        _ = try await createPage(body: "# Notes on AppKit\n- [ ] Window restoration @\(DailyNotes.today())\n- [x] Stock sidebar\n", parentId: native.id)

        let design = try await createPage(title: "bit — design notes")
        try await setIcon(design.id, symbol: "pencil.and.ruler", color: IconColor.orange.rawValue)
        let sync = try await createPage(body: """
            # Sync engine
            Ops go to an outbox in the same transaction. The server numbers them and never merges.
            서버는 순서만 매기고 절대 병합하지 않는다.
            - [ ] Outbox schema review @\(DailyNotes.today())
            """, parentId: design.id)
        try await setIcon(sync.id, symbol: "arrow.triangle.2.circlepath", color: IconColor.blue.rawValue)
        _ = try await createPage(body: "# Typography\nSF Pro for UI, New York for long reading. 한글은 나눔명조.\n", parentId: design.id)
        _ = try await createPage(body: #"""
            # Notes on math
            A circle of radius $r$ has area $A = \pi r^2$, and the mean is $\bar{x} = \frac{1}{n}\sum x_i$ for short.
            $$
            \sum_{i=1}^{n} i = \frac{n(n+1)}{2}
            $$
            Prices like $5 and $10 stay text. 원의 넓이는 $\pi r^2$ 이다.
            """#, parentId: design.id)

        let reading = try await createPage(body: """
            # Reading list
            Books for the winter, with what I thought of them.
            | Title | Author | Pages | Finished |
            | --- | --- | ---: | --- |
            | Piranesi | Susanna Clarke | 272 | |
            | The Remains of the Day | Kazuo Ishiguro | 258 | @2026-10-02 |
            | 소년이 온다 | 한강 | 216 | @2026-11-14 |
            | **Middlemarch** | George Eliot | 880 | |
            {: widths=4,3,1,2}
            - [ ] Piranesi
            - [x] The Remains of the Day
            - [ ] 소년이 온다
            """)
        try await setIcon(reading.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(reading.id, true)
        let projects = try await createPage(body: "# Projects\n- \(PageLink.markdown(id: sync.id, title: "Sync engine"))\n- \(PageLink.markdown(id: design.id, title: "bit — design notes"))\n")
        try await setIcon(projects.id, symbol: "hammer", color: IconColor.gray.rawValue)
        try await setPinned(projects.id, true)

        let tokyo = try await createPage(body: """
            # 도쿄 여행
            12월 10일 출발. 숙소는 신주쿠.
            - [ ] 료칸 예약 @\(DailyNotes.adding(days: 3, to: DailyNotes.today()))
            - [ ] JR 패스 @\(DailyNotes.today())
            Day 1 — Kiyosumi, then coffee.
            """)
        try await setIcon(tokyo.id, symbol: "airplane", color: IconColor.teal.rawValue)
        // Properties on a loose page (M4).
        try await setProp(tokyo.id, key: "Status", .select("Booked"))
        try await setProp(tokyo.id, key: "Leaves", .date(DailyNotes.adding(days: 11, to: DailyNotes.today())))
        try await setProp(tokyo.id, key: "Budget", .number(1_800_000))
        try await setProp(tokyo.id, key: "Packed", .checkbox(false))
        try await setProp(tokyo.id, key: "Aliases", .multi(["Tokyo trip", "도쿄"]))

        // A collection (M4) and a page that shows it in a bit-view block.
        let shelf = try await seedCollection(title: "Bookshelf", rows: Self.books)
        try await setIcon(shelf.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(shelf.id, true)
        _ = try await createPage(body: """
            # Winter reading
            What's on the shelf this winter, from the \(PageLink.markdown(id: shelf.id, title: "Bookshelf")):
            ```bit-view collection=p:\(shelf.id) view=gallery
            ```
            Next: pick two for the trip.
            """)

        if includeLongNote {
            let spikes = try await createPage(title: "Spikes")
            _ = try await createPage(body: SampleDocuments.longDocument(), parentId: spikes.id)
        }
        let today = try await dailyPage(DailyNotes.today())
        try await updateBody(today.id, body: today.body + "Finished the sync design. 오후에는 표 편집기 프로토타입을 만들어 보기로.\n- [ ] Send the draft of \(PageLink.markdown(id: slowly.id, title: "On writing slowly"))\n")
    }

    public static let books: [(String, String, String, Int, String?, [String], String)] = [
        ("Piranesi", "Susanna Clarke", "Reading", 272, nil, ["fantasy"], "The Beauty of the House is immeasurable; its Kindness infinite."),
        ("The Remains of the Day", "Kazuo Ishiguro", "Done", 258, "2026-10-02", ["novel", "classic"], "Stevens drives west and looks back on a life of service."),
        ("소년이 온다", "한강", "Done", 216, "2026-11-14", ["novel"], "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기."),
        ("Middlemarch", "George Eliot", "To read", 880, nil, ["classic"], "A study of provincial life."),
        ("The Dispossessed", "Ursula K. Le Guin", "To read", 387, nil, ["sci-fi", "classic"], "An ambiguous utopia."),
        ("채식주의자", "한강", "Done", 192, "2026-08-21", ["novel"], "영혜는 어느 날 고기를 먹지 않겠다고 선언한다."),
    ]

    /// A collection with the book schema and `rows` rows (`-BitSeedCollection` makes a big one).
    @discardableResult
    public func seedCollection(title: String, rows: [(String, String, String, Int, String?, [String], String)], extra: Int = 0) async throws -> Page {
        let shelf = try await createCollection(title: title)
        let status = PropDef(name: "Status", type: .select, options: ["To read", "Reading", "Done"])
        let author = PropDef(name: "Author", type: .text)
        let pages = PropDef(name: "Pages", type: .number)
        let finished = PropDef(name: "Finished", type: .date)
        let tags = PropDef(name: "Tags", type: .multiSelect, options: ["novel", "classic", "fantasy", "sci-fi"])
        let owned = PropDef(name: "Owned", type: .checkbox)
        try await setSchema(shelf.id, [status, author, pages, finished, tags, owned])
        var all = rows
        for i in 0..<extra {
            let b = rows[i % rows.count]
            all.append(("\(b.0) \(i + 1)", b.1, b.2, b.3 + i, b.4, b.5, b.6))
        }
        for (i, b) in all.enumerated() {
            var props: [String: PropValue] = [status.key: .select(b.2), author.key: .text(b.1), pages.key: .number(Double(b.3)),
                                              tags.key: .multi(b.5), owned.key: .checkbox(i % 3 != 2)]
            if let f = b.4 { props[finished.key] = .date(f) }
            let row = try await addRow(to: shelf.id, title: b.0, props: props)
            try await updateBody(row.id, body: "# \(b.0)\n\(b.6)\n")
        }
        return shelf
    }
}

extension Store {
    /// A journal of `days` daily notes before today (`-BitSeedJournal 365`, the
    /// M5 benchmark): a few lines each, some tasks, a dated mention now and then.
    public func seedJournal(days: Int, locale: Locale = Locale(identifier: "en_US")) async throws {
        let today = DailyNotes.today()
        let lines = [
            "Slow morning. Coffee, then the sync notes.", "도서관에서 두 시간. 생각보다 많이 읽었다.",
            "Walked to the river; the light was flat and grey.", "Fixed the table scroller. Felt good.",
            "회의 세 개. 하나는 없어도 됐다.", "Read forty pages of Piranesi.", "Cooked 된장찌개 for the first time in months.",
        ]
        for i in 1...max(1, days) {
            let iso = DailyNotes.adding(days: -i, to: today)
            let page = try await dailyPage(iso, locale: locale)
            var body = page.body
            for k in 0..<(2 + i % 4) { body += lines[(i * 3 + k) % lines.count] + "\n" }
            if i % 3 == 0 { body += "- [\(i % 2 == 0 ? "x" : " ")] Errand number \(i) @\(DailyNotes.adding(days: 2, to: iso))\n" }
            if i % 7 == 0 { body += "- [ ] Water the plants @\(iso) every week\n" }
            _ = try await updateBody(page.id, body: body)
        }
    }
}
