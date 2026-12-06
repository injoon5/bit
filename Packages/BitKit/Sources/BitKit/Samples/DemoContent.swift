import Foundation

/// Demo notes for your own vault (`-BitDemo YES`): a tour of what bit does,
/// one page per feature, linked from a pinned "Start here". Runs once (it
/// skips if "Start here" exists) and goes through the normal store, so it
/// syncs like anything you write.
extension Store {

    public struct DemoFile: Sendable {
        public var data: Data
        public var mime: String
        public var name: String
        public init(data: Data, mime: String, name: String) { self.data = data; self.mime = mime; self.name = name }
    }

    @discardableResult
    public func seedDemo(photos: [DemoFile], pdf: DemoFile?) async throws -> Bool {
        guard !summaries().contains(where: { $0.title == Self.demoStart }) else { return false }
        let today = DailyNotes.today()
        func day(_ n: Int) -> String { DailyNotes.adding(days: n, to: today) }
        var images: [String] = []
        for p in photos { images.append(try await addBlob(p.data, mime: p.mime, name: p.name)) }
        var file: String?
        if let pdf { file = try await addBlob(pdf.data, mime: pdf.mime, name: pdf.name) }
        func img(_ i: Int) -> String { images.isEmpty ? "" : images[i % images.count] }

        // A collection: books with every property type, dated rows for Due today, images for the gallery.
        let shelf = try await addBooks(title: "Reading log", body: """
            # Reading log
            Every book is a page under this one: open it to write notes, or edit its properties right in the table. Switch between Table, List and Gallery, and try Sort and Filter.
            """, Self.readingLog(today: today, photos: images), date: "Return by", tags: ["novel", "classic", "essays", "sci-fi", "poetry"], link: true)
        try await setIcon(shelf.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(shelf.id, true)

        // A page that shows the collection inside its text.
        let winter = try await createPage(body: """
            # Winter reading
            A collection can show up inside any page. This one is the \(PageLink.markdown(id: shelf.id, title: "Reading log")) as a gallery:
            \(CollectionEmbed.markdown(collection: shelf.id, view: "gallery"))
            And the same books as a table:
            \(CollectionEmbed.markdown(collection: shelf.id, view: "table"))
            Use the switcher on the block to change its view, or its menu to remove it. Type /collection to add one.
            """)

        let writing = try await createPage(body: """
            # Writing in bit
            Every line is its own paragraph. Markdown shows as you type and hides when you move on: **bold**, *italic*, `code`, ==highlights==, and links to other pages like \(PageLink.markdown(id: winter.id, title: "Winter reading")). Dates like @\(today) link to that day's note. Tags like #demo are searchable.

            ## Lists and tasks
            - Bullets nest with Tab
              - like this
            1. Numbered lists continue on Return
            - [ ] A task due today shows in today's note @\(today)
            - [ ] An overdue one shows there too, with its date @\(day(-1))
            - [x] Done tasks stay where you wrote them

            ## Quotes
            > Simplicity is not the absence of clutter.

            > Type / at the start of a line for headings, tasks, tables, math, images, a divider or a collection view.

            ## Code
            ```swift
            let quiet = notes.filter { $0.isQuiet }
            ```
            A footnote sits at the end of the page.[^1]

            ---
            Open Quickly (⌘O on the Mac, the search field on iPhone) finds any page, text or property.
            [^1]: Footnotes print at the bottom of the page and show on share pages.
            """)
        try await setIcon(writing.id, symbol: "pencil.and.ruler", color: IconColor.blue.rawValue)

        let tables = try await createPage(body: """
            # Tables and math
            Tables are plain pipe text underneath. Click a cell to edit it (on iPhone, tap it; tap the header row for columns). Tab moves on, and Tab past the last cell adds a row. Click a header to sort.
            | App | Started | Notes | Price |
            | --- | --- | ---: | ---: |
            | Notion | 2016 | 1,240 | $10 |
            | Obsidian | 2020 | 860 | $0 |
            | bit | 2026 | 214 | $0 |
            {: widths=3,2,2,2}
            Math renders with the same engine as print. Inline: the area of a circle is $A = \\pi r^2$. A block:
            $$
            \\sum_{k=1}^{n} k = \\frac{n(n+1)}{2}
            $$
            Prices like $5 and $10 stay text.
            """)
        try await setIcon(tables.id, symbol: "tablecells", color: IconColor.green.rawValue)

        if !images.isEmpty {
            var body = "# Photos and files\nPaste or drop images (on iPhone: the photo button above the keyboard). One image shows at its own shape:\n\(img(0))\nImages on consecutive lines make a gallery:\n"
            body += (1..<min(4, images.count + 1)).map { img($0) }.joined(separator: "\n") + "\n"
            if let file { body += "Other files, like this PDF, show as a chip. Click or tap any of them for Quick Look.\n\(file)\n" }
            let photos = try await createPage(body: body)
            try await setIcon(photos.id, symbol: "camera", color: IconColor.orange.rawValue)
        }

        // A page with its own properties (no collection), and aliases.
        let trip = try await createPage(body: """
            # Kyoto in spring
            Properties sit under the title. Add one from the + under the grid (on iPhone: Add Property), and click a name to rename it, change its type or remove it.
            - [ ] Book the ryokan @\(day(3))
            - [ ] Rail pass @\(day(7))
            Day 1: Philosopher's Path, then coffee.
            This page has aliases, so typing [[ followed by "spring trip" finds it.
            """)
        try await setProp(trip.id, key: "Status", .select("Planning"))
        try await setProp(trip.id, key: "Leaves", .date(day(30)))
        try await setProp(trip.id, key: "Budget", .number(1_200_000))
        try await setProp(trip.id, key: "Booked", .checkbox(false))
        try await setProp(trip.id, key: "Aliases", .multi(["Spring trip", "교토"]))
        try await setIcon(trip.id, symbol: "airplane", color: IconColor.teal.rawValue)

        let korean = try await createPage(body: """
            # 한국어로 쓰기
            bit은 한글 입력을 그대로 받아들입니다. 맞춤법 검사기가 자주 틀리는 표현을 알려 줍니다. 예를 들어 몇일 뒤에 만나자고 했는데 금새 잊어버렸다. 밑줄이 그어진 말을 눌러 고칠 수 있습니다.
            검색은 띄어쓰기를 무시합니다. '할수있다'로 찾아도 할 수 있다가 나옵니다. 초성만 입력해도 됩니다(ㅎㄱ → 한국어).
            > Aa를 누르면 글자 수와 단어 수를 볼 수 있습니다.
            ## 할 일
            - [ ] 결론 다시 쓰기 @\(day(1))
            """)
        try await setIcon(korean.id, symbol: "character.book.closed", color: IconColor.red.rawValue)

        // Print: a speech with notecards.
        let speech = try await createPage(body: Fixture.Documents.printSpeech)
        try await setPrintTemplate(speech.id, PrintTemplate.speech.rawValue)
        try await setIcon(speech.id, symbol: "mic", color: IconColor.purple.rawValue)
        let report = try await createPage(body: Fixture.Documents.printKorean)
        try await setPrintTemplate(report.id, PrintTemplate.report.rawValue)
        try await setIcon(report.id, symbol: "doc.richtext", color: IconColor.indigo.rawValue)

        // Start here: the hub, pinned, first in the tree.
        let start = try await createPage(body: """
            # \(Self.demoStart)
            A tour of bit. Each page shows a part of it; everything here is ordinary notes, so change or delete anything.
            - \(PageLink.markdown(id: writing.id, title: "Writing in bit")): the everyday syntax, tasks, quotes, footnotes
            - \(PageLink.markdown(id: tables.id, title: "Tables and math")): tables you edit like a spreadsheet, formulas
            - \(PageLink.markdown(id: shelf.id, title: "Reading log")): a collection, with properties, table / list / gallery, sort and filter
            - \(PageLink.markdown(id: winter.id, title: "Winter reading")): a collection shown inside a page
            - \(PageLink.markdown(id: trip.id, title: "Kyoto in spring")): properties on a page of its own, aliases
            - \(PageLink.markdown(id: korean.id, title: "한국어로 쓰기")): Korean spelling, spacing-free search
            - \(PageLink.markdown(id: speech.id, title: "Who Benefits?")) and \(PageLink.markdown(id: report.id, title: "올림픽이 남긴 것")): print templates (⌘P on the Mac, ⋯ ▸ Print or Export on iPhone)
            ## Things to try
            - [ ] Open today's note: tasks due today (and overdue ones) from every page show at the bottom @\(today)
            - [ ] Aa on any page: font, width, counts, and Share (a public link, off until you turn it on)
            - [ ] Settings ▸ Journal: the week start and the daily template
            """)
        try await setIcon(start.id, symbol: "sparkles", color: IconColor.yellow.rawValue)
        try await setPinned(start.id, true)
        try await move(start.id, toParent: nil, index: 0)

        let todayNote = try await dailyPage(today)
        try await updateBody(todayNote.id, body: todayNote.body + "Started with bit today. Begin at \(PageLink.markdown(id: start.id, title: Self.demoStart)).\n")
        return true
    }

    /// The demo's hub; the demo runs only while no page has this title.
    static let demoStart = "Start here"

    /// The demo's Reading log: return dates around `today`, and some books
    /// show one of `photos` (attachment lines; none, no photo lines).
    static func readingLog(today: String, photos: [String]) -> [FixtureBook] {
        func day(_ n: Int) -> String { DailyNotes.adding(days: n, to: today) }
        func photo(_ i: Int) -> String? { photos.isEmpty ? nil : photos[i % photos.count] }
        return [
            FixtureBook(title: "Piranesi", author: "Susanna Clarke", status: "Reading", pages: 272, date: day(0), tags: ["novel"], owned: false,
                        summary: "The Beauty of the House is immeasurable; its Kindness infinite.",
                        link: "https://en.wikipedia.org/wiki/Piranesi_(novel)", attachment: photo(0)),
            FixtureBook(title: "The Remains of the Day", author: "Kazuo Ishiguro", status: "Done", pages: 258, date: nil, tags: ["novel", "classic"],
                        owned: true, summary: "Stevens drives west and looks back on a life of service.", attachment: photo(1)),
            FixtureBook(title: "소년이 온다", author: "한강", status: "Done", pages: 216, date: nil, tags: ["novel"], owned: true,
                        summary: "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기."),
            FixtureBook(title: "The Dispossessed", author: "Ursula K. Le Guin", status: "To read", pages: 387, date: day(-2), tags: ["sci-fi", "classic"],
                        owned: false, summary: "An ambiguous utopia. The library copy is overdue.", attachment: photo(2)),
            FixtureBook(title: "Upstream", author: "Mary Oliver", status: "To read", pages: 192, date: nil, tags: ["essays", "poetry"], owned: true,
                        summary: "Essays on attention, and on the natural world.", attachment: photo(3)),
            FixtureBook(title: "채식주의자", author: "한강", status: "Reading", pages: 192, date: day(5), tags: ["novel"], owned: false,
                        summary: "영혜는 어느 날 고기를 먹지 않겠다고 선언한다."),
        ]
    }
}
