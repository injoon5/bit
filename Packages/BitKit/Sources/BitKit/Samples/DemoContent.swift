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
        guard !summaries().contains(where: { $0.title == "Start here" }) else { return false }
        let today = DailyNotes.today()
        func day(_ n: Int) -> String { DailyNotes.adding(days: n, to: today) }
        var images: [String] = []
        for p in photos { images.append(try await addBlob(p.data, mime: p.mime, name: p.name)) }
        var file: String?
        if let pdf { file = try await addBlob(pdf.data, mime: pdf.mime, name: pdf.name) }
        func img(_ i: Int) -> String { images.isEmpty ? "" : images[i % images.count] }

        // A collection: books with every property type, dated rows for Due today, images for the gallery.
        let shelf = try await createCollection(title: "Reading log")
        let status = PropDef(name: "Status", type: .select, options: ["To read", "Reading", "Done"])
        let author = PropDef(name: "Author", type: .text)
        let pages = PropDef(name: "Pages", type: .number)
        let due = PropDef(name: "Return by", type: .date)
        let tags = PropDef(name: "Tags", type: .multiSelect, options: ["novel", "classic", "essays", "sci-fi", "poetry"])
        let owned = PropDef(name: "Owned", type: .checkbox)
        let link = PropDef(name: "Link", type: .url)
        try await setSchema(shelf.id, [status, author, pages, due, tags, owned, link])
        try await updateBody(shelf.id, body: """
            # Reading log
            Every book is a page under this one: open it to write notes, or edit its properties right in the table. Switch between Table, List and Gallery, and try Sort and Filter.
            """)
        let books: [(String, String, String, Int, String?, [String], Bool, String, Int?)] = [
            ("Piranesi", "Susanna Clarke", "Reading", 272, day(0), ["novel"], false, "The Beauty of the House is immeasurable; its Kindness infinite.", 0),
            ("The Remains of the Day", "Kazuo Ishiguro", "Done", 258, nil, ["novel", "classic"], true, "Stevens drives west and looks back on a life of service.", 1),
            ("소년이 온다", "한강", "Done", 216, nil, ["novel"], true, "1980년 5월 광주. 한 소년과 그를 둘러싼 사람들의 이야기.", nil),
            ("The Dispossessed", "Ursula K. Le Guin", "To read", 387, day(-2), ["sci-fi", "classic"], false, "An ambiguous utopia. The library copy is overdue.", 2),
            ("Upstream", "Mary Oliver", "To read", 192, nil, ["essays", "poetry"], true, "Essays on attention, and on the natural world.", 3),
            ("채식주의자", "한강", "Reading", 192, day(5), ["novel"], false, "영혜는 어느 날 고기를 먹지 않겠다고 선언한다.", nil),
        ]
        for (title, by, st, n, date, t, own, line, photo) in books {
            var props: [String: PropValue] = [status.key: .select(st), author.key: .text(by), pages.key: .number(Double(n)),
                                              tags.key: .multi(t), owned.key: .checkbox(own)]
            if let date { props[due.key] = .date(date) }
            if title == "Piranesi" { props[link.key] = .url("https://en.wikipedia.org/wiki/Piranesi_(novel)") }
            let row = try await addRow(to: shelf.id, title: title, props: props)
            var body = "# \(title)\n\(line)\n"
            if let photo, !images.isEmpty { body += "\(img(photo))\n" }
            try await updateBody(row.id, body: body)
        }
        try await setIcon(shelf.id, symbol: "books.vertical", color: IconColor.brown.rawValue)
        try await setPinned(shelf.id, true)

        // A page that shows the collection inside its text.
        let winter = try await createPage(body: """
            # Winter reading
            A collection can show up inside any page. This one is the \(PageLink.markdown(id: shelf.id, title: "Reading log")) as a gallery:
            ```bit-view collection=p:\(shelf.id) view=gallery
            ```
            And the same books as a table:
            ```bit-view collection=p:\(shelf.id) view=table
            ```
            Use the switcher on the block to change its view, or its menu to remove it. Type /collection to add one.
            """)

        // Writing: the everyday syntax.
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

            ## Quotes and callouts
            > Simplicity is not the absence of clutter.

            > [!tip] Slash commands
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

        // Tables and math.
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

        // Photos and files.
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

        // Korean writing.
        let korean = try await createPage(body: """
            # 한국어로 쓰기
            bit은 한글 입력을 그대로 받아들입니다. 맞춤법 검사기가 자주 틀리는 표현을 알려 줍니다. 예를 들어 몇일 뒤에 만나자고 했는데 금새 잊어버렸다. 밑줄이 그어진 말을 눌러 고칠 수 있습니다.
            검색은 띄어쓰기를 무시합니다. '할수있다'로 찾아도 할 수 있다가 나옵니다. 초성만 입력해도 됩니다(ㅎㄱ → 한국어).
            > [!note] 원고지 매수
            > Aa를 누르면 글자 수와 단어 수를 볼 수 있습니다.
            ## 할 일
            - [ ] 결론 다시 쓰기 @\(day(1))
            """)
        try await setIcon(korean.id, symbol: "character.book.closed", color: IconColor.red.rawValue)

        // Print: a speech with notecards.
        let speech = try await createPage(body: SampleDocuments.printSpeech)
        try await setPrintTemplate(speech.id, "speech")
        try await setIcon(speech.id, symbol: "mic", color: IconColor.purple.rawValue)
        let report = try await createPage(body: SampleDocuments.printKorean)
        try await setPrintTemplate(report.id, "report")
        try await setIcon(report.id, symbol: "doc.richtext", color: IconColor.indigo.rawValue)

        // Start here: the hub, pinned, first in the tree.
        let start = try await createPage(body: """
            # Start here
            A tour of bit. Each page shows a part of it; everything here is ordinary notes, so change or delete anything.
            - \(PageLink.markdown(id: writing.id, title: "Writing in bit")): the everyday syntax, tasks, callouts, footnotes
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

        // Today's note says hello.
        let todayNote = try await dailyPage(today)
        try await updateBody(todayNote.id, body: todayNote.body + "Started with bit today. Begin at \(PageLink.markdown(id: start.id, title: "Start here")).\n")
        return true
    }
}
