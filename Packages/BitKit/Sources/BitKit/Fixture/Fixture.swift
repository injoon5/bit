import Foundation

/// The one set of test, benchmark and screenshot data: `store.seedFixture()` in tests,
/// `-BitFixture YES` in the apps. Synthetic content only. Seeding twice changes nothing.
public enum Fixture {
    /// Every page code finds by title.
    public enum Titles {
        public static let essays = "Essays"
        /// `Documents.editorSample` (`-BitPage sample`); its link goes to `craft`.
        public static let sample = "On writing slowly"
        public static let craft = "Craft, and the cost of whimsy"
        /// Two pages the trash and undo checks move around.
        public static let typography = "Typography"
        public static let appKitNotes = "Notes on AppKit"
        /// `Documents.longDocument()` (`-BitPage long`).
        public static let long = "A very long note"
        /// A collection with named views, a row template and a page-link column to `people`.
        public static let bookshelf = "Bookshelf"
        public static let people = "People"
        /// Properties, headings, heading links, images with widths and captions, a gallery, versions.
        public static let trip = "Kyoto in November"
        public static let packing = "Packing list"
        /// 48 images: 12 sections of a captioned image at a width and a captioned gallery of three.
        public static let photos = "Photos"
        /// `rows`: a collection of that many books, and a page that embeds it twice.
        public static let bigCollection = "Big collection"
        public static let bigEmbeds = "Big embeds"
        /// `pages`: the page 1 in 25 of the vault links to.
        public static let vaultHub = "Vault hub"

        public static let base = [essays, sample, craft, typography, appKitNotes, long, bookshelf, people, trip, packing, photos]
        public static let all = base + [bigCollection, bigEmbeds, vaultHub]
    }

    /// Size knobs for benchmarks; zero leaves that part out.
    public struct Options: Sendable {
        /// Rows in `bigCollection`.
        public var rows: Int
        /// Daily notes before today.
        public var days: Int
        /// Vault pages under 50 folders: Latin and Korean text, `#tags`, links to `vaultHub`.
        /// Search terms the benches use: "lantern" (1 in 7 pages), "등불", its 초성 "ㄷㅂ", `#travel`.
        public var pages: Int
        /// Empty pages, "Extra page 1"….
        public var extra: Int
        public init(rows: Int = 0, days: Int = 0, pages: Int = 0, extra: Int = 0) {
            self.rows = rows; self.days = days; self.pages = pages; self.extra = extra
        }
    }

    public static let books: [FixtureBook] = [
        FixtureBook(title: "Piranesi", author: "Susanna Clarke", status: "Reading", pages: 272, date: nil, tags: ["fantasy"], owned: true,
                    summary: "The Beauty of the House is immeasurable; its Kindness infinite."),
        FixtureBook(title: "The Remains of the Day", author: "Kazuo Ishiguro", status: "Done", pages: 258, date: "2026-10-02", tags: ["novel", "classic"],
                    owned: true, summary: "Stevens drives west and looks back on a life of service."),
        FixtureBook(title: "소년이 온다", author: "한강", status: "Done", pages: 216, date: "2026-11-14", tags: ["novel"], owned: false,
                    summary: "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기."),
        FixtureBook(title: "Middlemarch", author: "George Eliot", status: "To read", pages: 880, date: nil, tags: ["classic"], owned: true,
                    summary: "A study of provincial life."),
        FixtureBook(title: "The Dispossessed", author: "Ursula K. Le Guin", status: "To read", pages: 387, date: nil, tags: ["sci-fi", "classic"], owned: true,
                    summary: "An ambiguous utopia."),
        FixtureBook(title: "채식주의자", author: "한강", status: "Done", pages: 192, date: "2026-08-21", tags: ["novel"], owned: false,
                    summary: "영혜는 어느 날 고기를 먹지 않겠다고 선언한다."),
    ]
}

/// A row of a book collection: the fixture's Bookshelf, the demo's Reading log.
public struct FixtureBook: Sendable {
    public var title: String
    public var author: String
    public var status: String
    public var pages: Int
    /// The collection's date property (Finished, Return by).
    public var date: String?
    public var tags: [String]
    public var owned: Bool
    /// The row page's text under its title.
    public var summary: String
    var link: String? = nil
    /// A line after the summary (the demo's photos).
    var attachment: String? = nil
}

extension Store {
    public func seedFixture(_ options: Fixture.Options = .init()) async throws {
        typealias T = Fixture.Titles
        func has(_ title: String) -> Bool { summaries().contains { $0.title == title } }
        if !has(T.sample) { try await seedFixtureBase() }
        if options.rows > 0, !has(T.bigCollection) {
            let books = (0..<options.rows).map { i in
                var b = Fixture.books[i % Fixture.books.count]
                if i >= Fixture.books.count { b.title += " \(i - Fixture.books.count + 1)"; b.pages += i }
                return b
            }
            let big = try await addBooks(title: T.bigCollection, books, date: "Finished", tags: ["novel", "classic", "fantasy", "sci-fi"])
            _ = try await createPage(body: "# \(T.bigEmbeds)\nThe table:\n\(CollectionEmbed.markdown(collection: big.id, view: "table"))\n"
                + "And the gallery:\n\(CollectionEmbed.markdown(collection: big.id, view: "gallery"))\nThe end.\n")
        }
        if options.days > 0 {
            let today = DailyNotes.today()
            for i in 1...options.days {
                let iso = DailyNotes.adding(days: -i, to: today)
                guard page(PageID.daily(iso)) == nil else { continue }
                let day = try await dailyPage(iso, locale: Locale(identifier: "en_US"))
                var body = day.body + Self.fixtureLines(i, count: 2 + i % 4)
                if i % 3 == 0 { body += "- [\(i % 2 == 0 ? "x" : " ")] Errand number \(i) @\(DailyNotes.adding(days: 2, to: iso))\n" }
                if i % 7 == 0 { body += "- [ ] Water the plants @\(iso) every week\n" }
                try await updateBody(day.id, body: body)
            }
        }
        if options.pages > 0, !has(T.vaultHub) {
            let hub = try await createPage(body: "# \(T.vaultHub)\nThe page the vault links to.\n")
            var folders: [String] = []
            for f in 1...50 { folders.append(try await createPage(title: "Folder \(f)").id) }
            let tags = ["#travel", "#reading", "#idea", "#work", "#여행", "#home/kitchen"]
            for i in 0..<options.pages {
                let (w, k) = Self.fixtureWords(i)
                var body = "# \(i % 2 == 0 ? "\(w.capitalized) notes \(i)" : "\(k) 기록 \(i)")\n" + Self.fixtureLines(i, count: 3 + i % 4)
                body += tags[i % tags.count] + (i % 3 == 0 ? " " + tags[(i / 3) % tags.count] : "") + "\n"
                if i % 9 == 0 { body += "- [ ] Follow up on \(w) @\(DailyNotes.adding(days: i % 30 - 10, to: DailyNotes.today()))\n" }
                if i % 25 == 0 { body += "See \(PageLink.markdown(id: hub.id, title: T.vaultHub)) for the rest.\n" }
                if i % 50 == 1 { body += "Mentioned the \(T.vaultHub) again today.\n" }
                _ = try await createPage(body: body, parentId: folders[i % folders.count])
            }
        }
        for i in (0..<options.extra).map({ "Extra page \($0 + 1)" }) where !has(i) { _ = try await createPage(title: i) }
    }

    /// Word `i` of the vault, in Latin and in Korean: "lantern" / "등불" one time in seven.
    private static func fixtureWords(_ i: Int) -> (String, String) {
        let latin = ["river", "lantern", "garden", "harbor", "window", "letter", "orchard", "station", "ledger", "meadow", "compass"]
        let korean = ["강", "등불", "정원", "항구", "창문", "편지", "과수원", "기차역", "장부", "초원", "나침반"]
        return i % 7 == 0 ? ("lantern", "등불") : (latin[(i * 3) % latin.count], korean[(i * 5) % korean.count])
    }

    private static func fixtureLines(_ i: Int, count: Int) -> String {
        let lines = ["Walked along the %@ before the rain; the light was flat and grey.", "오늘은 %@ 이야기를 조금 더 적어 두었다. 생각보다 길어졌다.",
                     "Notes on the %@: what worked, what didn't, what to try next week.", "%@ 근처에서 커피를 마시고 두 시간 동안 읽었다.",
                     "A short paragraph about the %@, long enough to wrap once in the column at the standard width."]
        let (w, k) = fixtureWords(i)
        return (0..<count).map { String(format: lines[(i + $0) % lines.count], $0 % 2 == 0 ? w : k) + "\n" }.joined()
    }

    private func seedFixtureBase() async throws {
        typealias T = Fixture.Titles
        let today = DailyNotes.today()
        let essays = try await createPage(title: T.essays)
        let craft = try await createPage(body: """
            # \(T.craft)
            Whimsy is a loan against the reader's attention. Apple pays it back with physics: 체크박스가 살짝 튀어 오르는 건 장식이 아니라 피드백이다.
            """, parentId: essays.id)
        let docs = Fixture.Documents.self
        let sample = try await createPage(body: docs.editorSample.replacingOccurrences(of: "p:\(docs.linkId)", with: "p:\(craft.id)"), parentId: essays.id)
        try await move(sample.id, toParent: essays.id, index: 0)
        _ = try await createPage(body: "# \(T.appKitNotes)\n- [ ] Window restoration @\(today)\n- [x] Stock sidebar\n", parentId: craft.id)
        _ = try await createPage(body: "# \(T.typography)\nSF Pro for UI, New York for long reading. 한글은 나눔명조.\n", parentId: essays.id)
        _ = try await createPage(body: docs.longDocument())

        // The shelf: authors as pages in a page-link column, a row template, named views, saved searches.
        let shelf = try await addBooks(title: T.bookshelf, Fixture.books, date: "Finished", tags: ["novel", "classic", "fantasy", "sci-fi"])
        try await setIcon(shelf.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(shelf.id, true)
        var schema = page(shelf.id)?.schema ?? []
        func key(_ name: String) -> String { schema.first { $0.name == name }?.key ?? name }
        let by = PropDef(name: "Author page", type: .page)
        schema.append(by)
        try await setSchema(shelf.id, schema)
        let people = try await createPage(title: T.people)
        var authors: [String: PageRef] = [:]
        for row in collectionRows(shelf.id) {
            guard let name = row.props[key("Author")]?.display else { continue }
            if authors[name] == nil {
                authors[name] = PageRef(id: try await createPage(body: "# \(name)\nWriter. #people\n", parentId: people.id).id, title: name)
            }
            try await setProp(row.id, key: by.key, .pages([authors[name]!]))
        }
        let template = try await makeRowTemplate(for: shelf.id)
        try await updateBody(template.id, body: "# Row Template\n## Why this one\n\n## Quotes\n- \n")
        try await setProp(template.id, key: key("Status"), .select("To read"))
        try await setIcon(template.id, symbol: "book.closed", color: IconColor.brown.rawValue)
        try await setViews(shelf.id, [
            CollectionView(id: "table", name: "All books", kind: .table),
            CollectionView(id: "reading", name: "Reading list", kind: .list, group: key("Status")),
            CollectionView(id: "status", name: "By status", kind: .table, group: key("Status")),
            CollectionView(id: "gallery", name: "Shelf", kind: .gallery, group: key("Tags")),
            CollectionView(id: "filters", name: "Unread or owned", kind: .list, filters: [.init(key: key("Status"), op: .isNot, value: "Done"),
                                                                                          .init(key: key("Owned"), op: .checked)], match: .any),
            CollectionView(id: "finished", name: "Finished this year", kind: .table, sort: .init(key: key("Finished"), descending: true),
                           filters: [.init(key: key("Finished"), op: .after, value: "2026-01-01")]),
            CollectionView(id: "calendar", name: "Calendar", kind: .calendar),
        ])
        _ = try await createSearch(name: "Travel", query: "#travel")
        _ = try await createSearch(name: "Novels", query: "#novel")

        // The trip: properties, heading links (to itself and to the packing list), images, earlier versions.
        var images: [String] = []
        for p in Fixture.photos() { images.append(try await addBlob(p.data, mime: p.mime, name: p.name)) }
        func image(_ i: Int, width: Int? = nil) -> String {
            guard i < images.count else { return "" }
            return width.map { images[i].replacingOccurrences(of: "](", with: "|\($0)](") } ?? images[i]
        }
        let packing = try await createPage(body: """
            # \(T.packing)
            #travel #japan
            ## Clothes
            - Rain jacket, the light one
            - Two sweaters
            ## Shoes
            - Walking shoes, broken in
            - Slippers for the ryokan
            ## Papers
            - Passport, rail pass
            """)
        let trip = try await createPage(title: T.trip)
        let body = """
            # \(T.trip)
            Four days, mostly on foot. The route is under \(PageLink.markdown(id: trip.id, title: nil, heading: "Day two")); bring what \(PageLink.markdown(id: packing.id, title: T.packing, heading: "Shoes")) says.
            - [ ] Book the ryokan @\(DailyNotes.adding(days: 3, to: today))
            - [ ] Send the draft of \(PageLink.markdown(id: sample.id, title: T.sample)) @\(today)
            ## Day one
            Arrived at noon and walked up to the temple before the crowds.
            \(image(0, width: 340))
            *Kiyomizu-dera, the stage in the morning*
            The maples were a week past their best, still red at the top of the hill.
            ## Day two
            Three gardens in one afternoon:
            \(image(1))
            \(image(2))
            \(image(3))
            *Moss, sand and water*
            Tea at the last one. 다음에는 아침 일찍 가기.
            ## Day three
            Rain. A long lunch, then the bookshops.
            """
        try await updateBody(trip.id, body: body)
        try await addRevision(trip.id, body: "# \(T.trip)\nFour days, mostly on foot.\n## Day one\nArrived at noon.\n## Day two\nGardens.", reason: .edit)
        try await addRevision(trip.id, body: body.components(separatedBy: "\n## Day three")[0].replacingOccurrences(of: " 다음에는 아침 일찍 가기.", with: ""), reason: .sync)
        try await setIcon(trip.id, symbol: "airplane", color: IconColor.teal.rawValue)
        try await setProp(trip.id, key: "Status", .select("Booked"))
        try await setProp(trip.id, key: "Leaves", .date(DailyNotes.adding(days: 11, to: today)))
        try await setProp(trip.id, key: "Budget", .number(1_800_000))
        try await setProp(trip.id, key: "Packed", .checkbox(false))
        try await setProp(trip.id, key: "Aliases", .multi(["Autumn trip", "교토"]))
        try await setProp(trip.id, key: "Tags", .multi(["travel", "japan"]))

        if images.count == 4 {
            var photos = "# \(T.photos)\n"
            for k in 0..<12 {
                photos += "## Section \(k + 1)\nA paragraph before the picture, long enough to wrap once in the column at the standard width.\n"
                photos += image(k % 4, width: [240, 340, 480, 680][k % 4]) + "\n*Caption \(k + 1)*\nText between.\n"
                photos += (1...3).map { image((k + $0) % 4) }.joined(separator: "\n") + "\n*A gallery caption*\n"
            }
            _ = try await createPage(body: photos)
        }

        let day = try await dailyPage(today)
        try await updateBody(day.id, body: day.body + "Finished the sync design. 오후에는 표 편집기 프로토타입을 만들어 보기로.\n")
    }

    /// A collection of books (Status, Author, Pages, the date, Tags, Owned, and Link if asked), one row page each.
    func addBooks(title: String, body: String? = nil, _ books: [FixtureBook], date: String, tags: [String], link: Bool = false) async throws -> Page {
        let shelf = try await createCollection(title: title)
        let status = PropDef(name: "Status", type: .select, options: ["To read", "Reading", "Done"])
        let author = PropDef(name: "Author", type: .text)
        let pages = PropDef(name: "Pages", type: .number)
        let dated = PropDef(name: date, type: .date)
        let tagged = PropDef(name: "Tags", type: .multiSelect, options: tags)
        let owned = PropDef(name: "Owned", type: .checkbox)
        let url = PropDef(name: "Link", type: .url)
        try await setSchema(shelf.id, [status, author, pages, dated, tagged, owned] + (link ? [url] : []))
        if let body { try await updateBody(shelf.id, body: body) }
        for b in books {
            var props: [String: PropValue] = [status.key: .select(b.status), author.key: .text(b.author), pages.key: .number(Double(b.pages)),
                                              tagged.key: .multi(b.tags), owned.key: .checkbox(b.owned)]
            if let d = b.date { props[dated.key] = .date(d) }
            if let l = b.link { props[url.key] = .url(l) }
            let row = try await addRow(to: shelf.id, title: b.title, props: props)
            try await updateBody(row.id, body: "# \(b.title)\n\(b.summary)\n" + (b.attachment.map { "\($0)\n" } ?? ""))
        }
        return shelf
    }
}
