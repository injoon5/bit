import BitKit
import Foundation

/// The Examples showcase: a top-level "Examples" page whose subpages show what
/// bit does. Made with the calls the app's UI makes (create, type the body,
/// set properties, views, icons, attach images), so it syncs as normal ops.
/// Skipped when a top-level "Examples" exists.
enum Examples {
    static func make(in store: Store) async throws {
        if store.summaries().contains(where: { $0.parentId == nil && $0.kind == .note && $0.title == "Examples" }) {
            print("Examples exists: skipped"); return
        }
        let today = DailyNotes.today()
        func day(_ n: Int) -> String { DailyNotes.adding(days: n, to: today) }
        func link(_ p: Page) -> String { PageLink.markdown(id: p.id, title: p.title) }

        // The tree first, titles only (as you'd make the pages), then their text.
        let examples = try await store.createPage(title: "Examples")
        try await store.move(examples.id, toParent: nil, index: 0)
        let writing = try await store.createPage(title: "Writing", parentId: examples.id)
        let links = try await store.createPage(title: "Links and backlinks", parentId: examples.id)
        let photos = try await store.createPage(title: "Photos", parentId: examples.id)
        let trips = try await store.createCollection(title: "Trips", parentId: examples.id)
        let board = try await store.createPage(title: "Travel board", parentId: examples.id)
        let packing = try await store.createPage(title: "Packing list", parentId: board.id)
        let jeju = try await store.createPage(title: "제주 여행 준비", parentId: examples.id)
        let projects = try await store.createPage(title: "Projects", parentId: examples.id)
        let redesign = try await store.createPage(title: "Website redesign", parentId: projects.id)
        let launch = try await store.createPage(title: "Launch checklist", parentId: redesign.id)

        // Pictures, attached as a paste or drop attaches them.
        func attach(_ l: Landscape) async throws -> String { try await store.addBlob(l.png(), mime: "image/png", name: l.name) }
        let cover = [
            "jeju": try await attach(.jeju), "kyoto": try await attach(.kyoto), "busan": try await attach(.busan),
            "lisbon": try await attach(.lisbon), "reykjavik": try await attach(.reykjavik), "gangneung": try await attach(.gangneung),
        ]
        let ridge = try await attach(.ridge)
        func sized(_ image: String, _ width: Int) -> String { image.replacingOccurrences(of: "](", with: "|\(width)](") }

        // MARK: Trips (a collection)
        let status = PropDef(name: "Status", type: .select, options: ["Idea", "Planning", "Booked", "Done"])
        let leaves = PropDef(name: "Leaves", type: .date)
        let nights = PropDef(name: "Nights", type: .number)
        let budget = PropDef(name: "Budget", type: .number)
        let tags = PropDef(name: "Tags", type: .multiSelect, options: ["korea", "japan", "europe", "sea", "food", "coffee", "temples", "aurora"])
        let guide = PropDef(name: "Guide", type: .page)
        try await store.setSchema(trips.id, [status, leaves, nights, budget, tags, guide])
        try await store.updateBody(trips.id, body: """
            # Trips
            Every trip is a page under this one. Open one to write in it, or change its properties right in the table. Switch views above: a table, a list of what's coming up, the covers as a gallery, and a calendar.
            """)
        struct Trip { var title, status: String; var leaves: Int; var nights: Int; var budget: Int; var tags: [String]; var guide: Page?; var cover: String; var text: String }
        let rows: [Trip] = [
            Trip(title: "강릉 커피 거리", status: "Booked", leaves: 3, nights: 1, budget: 180_000, tags: ["korea", "coffee", "sea"], guide: nil,
                 cover: "gangneung", text: "안목해변을 따라 늘어선 카페에서 바다를 보며 하루를 보낼 계획. 돌아오는 길에 초당 순두부."),
            Trip(title: "제주 겨울 바다", status: "Booked", leaves: 16, nights: 3, budget: 480_000, tags: ["korea", "sea", "food"], guide: jeju,
                 cover: "jeju", text: "Three days on the island in the windy season. Sunrise at Seongsan, the forest at Bijarim, tangerines from the market."),
            Trip(title: "Kyoto in the snow", status: "Planning", leaves: 26, nights: 4, budget: 1_150_000, tags: ["japan", "temples"], guide: packing,
                 cover: "kyoto", text: "If it snows, Kinkaku-ji first thing in the morning. Otherwise the long walk from Ginkaku-ji down the Philosopher's Path."),
            Trip(title: "부산 주말", status: "Done", leaves: -10, nights: 2, budget: 260_000, tags: ["korea", "sea", "food"], guide: nil,
                 cover: "busan", text: "Haeundae at dawn, milmyeon for lunch, and the slow bus along the coast to Gijang. 다음에는 흰여울마을도."),
            Trip(title: "Lisbon", status: "Idea", leaves: 60, nights: 6, budget: 2_300_000, tags: ["europe", "food"], guide: nil,
                 cover: "lisbon", text: "Tram 28 once, then on foot. Pastéis de nata in Belém, sardines in Alfama, a day trip to Sintra."),
            Trip(title: "Reykjavík", status: "Idea", leaves: 100, nights: 5, budget: 2_900_000, tags: ["europe", "aurora"], guide: nil,
                 cover: "reykjavik", text: "Late winter, for the northern lights. A car for the south coast, and a night away from the city lights."),
        ]
        for t in rows {
            var props: [String: PropValue] = [status.key: .select(t.status), leaves.key: .date(day(t.leaves)), nights.key: .number(Double(t.nights)),
                                              budget.key: .number(Double(t.budget)), tags.key: .multi(t.tags)]
            if let g = t.guide { props[guide.key] = .pages([PageRef(id: g.id, title: g.title)]) }
            let row = try await store.addRow(to: trips.id, title: t.title, props: props)
            try await store.updateBody(row.id, body: "# \(t.title)\n\(cover[t.cover]!)\n\(t.text)\n")
        }
        let views = [
            CollectionView(id: "all", name: "All trips", kind: .table, sort: .init(key: leaves.key, descending: false)),
            CollectionView(id: "upcoming", name: "Coming up", kind: .list, sort: .init(key: leaves.key, descending: false),
                           filters: [.init(key: status.key, op: .isNot, value: "Done")]),
            CollectionView(id: "covers", name: "Covers", kind: .gallery, sort: .init(key: leaves.key, descending: false)),
            CollectionView(id: "calendar", name: "Calendar", kind: .calendar, dateKey: leaves.key),
        ]
        try await store.setViews(trips.id, views)

        // MARK: Writing
        try await store.updateBody(writing.id, body: #"""
            # Writing
            Everything here is plain Markdown underneath. Put the caret on a line to see its marks; move away and they hide again.
            ## Text
            Some **bold**, some *italic*, a ==highlight== for what matters, a ~~first idea~~ crossed out, and `inline code` for names like `Store.trash`. 한글도 **굵게**, *기울여서*, ==형광펜으로== 똑같이 씁니다.
            Links to the web show a small arrow: [The Swift Programming Language](https://docs.swift.org/swift-book/) or [표준국어대사전](https://stdict.korean.go.kr). Tags like #writing and #examples gather pages in search.
            ### A third-level heading
            Headings make the outline, and other pages can link straight to one: \#(PageLink.markdown(id: links.id, title: "Links and backlinks", heading: "Backlinks")).
            ## Lists
            - Bullets for loose thoughts
              - nested with Tab
                - and once more
            - 다시 바깥 단계로
            1. Numbered steps
            2. continue on Return
               1. and nest, too
            3. back at the top
            ## Tasks
            - [ ] Send the draft to Mina @\#(day(-3))
            - [ ] Renew the library card @\#(day(-1))
            - [ ] Call the framer about the prints @\#(today)
            - [ ] 연말정산 서류 모으기 @\#(day(2))
            - [ ] Print the photos from Busan @\#(day(5))
            - [x] Water the fig tree
            A task with a date shows in that day's journal, and an overdue one waits in today's until it's done.
            ## Quotes
            > Thursday works. I'll bring the printouts.
            > > Can we move the review to Thursday?
            ## Code
            ```swift
            struct Trip {
                var city: String
                var nights: Int
            }

            let winter = [Trip(city: "Jeju", nights: 3), Trip(city: "Kyoto", nights: 4)]
            print(winter.map(\.nights).reduce(0, +))  // 7
            ```
            ## Tables and math
            | Trip | Nights | Budget |
            | --- | ---: | ---: |
            | 강릉 | 1 | ₩180,000 |
            | 제주 | 3 | ₩480,000 |
            | Kyoto | 4 | ₩1,150,000 |
            Math uses the same engine as print. Inline, $e^{i\pi} + 1 = 0$; as a block:
            $$
            \int_0^1 x^2\,dx = \frac{1}{3}
            $$
            Prices like $5 and $10 stay text.
            ---
            Every page is stored as Markdown,[^1] so it exports as it is.
            [^1]: Plain text with a few additions: highlights, math, dates, and links to pages.
            """#)

        // MARK: Links and backlinks
        try await store.updateBody(links.id, body: """
            # Links and backlinks
            Type [[ to link to any page. Rename the page and every link to it follows.
            - The plan lives in \(link(redesign)), and its last week in \(link(launch)).
            - A link can point at a heading: \(PageLink.markdown(id: writing.id, title: "Writing", heading: "Tasks")) opens the task list itself.
            - Dates are links too: @\(today) opens today's note.
            ## Backlinks
            Open \(link(redesign)) and look at the end of the page: this page is listed under Backlinks, because it links there. Every page knows what links to it.
            ## Unlinked mentions
            The Packing list is named on this line in plain text, without brackets. Open the Packing list and this line shows under Unlinked mentions, ready to become a link.
            """)

        // MARK: Photos
        try await store.updateBody(photos.id, body: """
            # Photos
            Paste or drop an image anywhere in a page (on iPhone, the photo button above the keyboard). On a line of its own it shows at its own shape; drag its edge to resize it.
            \(sized(ridge, 460))
            *Evening over the ridge*
            Images on consecutive lines become a gallery:
            \(cover["jeju"]!)
            \(cover["kyoto"]!)
            \(cover["reykjavik"]!)
            *Covers from \(link(trips))*
            Click or tap any of them to see it full size.
            """)

        // MARK: Travel board (an embed) and Packing list
        try await store.updateBody(board.id, body: """
            # Travel board
            A collection can show up inside any page. Here are the \(link(trips)) as a gallery:
            \(CollectionEmbed.markdown(collection: trips.id, view: "covers"))
            And on a calendar:
            \(CollectionEmbed.markdown(collection: trips.id, view: "calendar"))
            Change a trip in either place and both follow. Before any of them, the \(link(packing)).
            """)
        try await store.updateBody(packing.id, body: """
            # Packing list
            The short version, for any trip. #travel
            ## Clothes
            - [ ] Rain shell
            - [ ] Two warm layers
            - [ ] 목도리와 장갑
            ## Papers
            - [ ] Passport
            - [ ] Rail pass @\(day(20))
            ## Gear
            - [ ] Charger and adapter
            - [ ] A notebook and two pens
            """)

        // MARK: Korean
        try await store.updateBody(jeju.id, body: """
            # 제주 여행 준비
            12월 셋째 주, 2박 3일. 바람이 세니까 따뜻하게 입을 것. #travel #여행
            ## 일정
            1. 첫째 날: 공항에서 차를 빌려 애월 해안도로를 따라 서쪽으로
            2. 둘째 날: 아침 일찍 성산일출봉, 오후에는 비자림 산책
            3. 셋째 날: 동문시장에서 귤 한 상자를 사서 집으로 부치기
            ## 할 일
            - [ ] 렌터카 예약하기 @\(day(4))
            - [ ] 숙소에 체크인 시간 물어보기 @\(day(9))
            - [x] 항공권 결제
            ## 검색해 보기
            검색은 띄어쓰기를 따지지 않습니다. '여행준비'라고 붙여 써도 이 페이지가 나오고, 초성만 쳐도 됩니다: ㅈㅈㅇㅎ
            > 귤은 껍질이 얇고 꼭지가 작은 것이 달다.

            \(link(trips))에 이 여행이 있고, 짐은 \(link(packing))를 따릅니다.
            """)

        // MARK: Projects (three levels)
        try await store.updateBody(projects.id, body: """
            # Projects
            Pages nest as deep as you like. Drag one onto another in the sidebar to make it a subpage.
            - \(link(redesign))
              - \(link(launch))
            - Next year, maybe: a small zine, a typeface, a vegetable garden.
            """)
        try await store.updateBody(redesign.id, body: """
            # Website redesign
            Moving the studio site off its old template before the new year. #work
            ## Goals
            - One page per project, with large images
            - Under a second to load on a phone
            - 한국어와 English 페이지를 같은 구조로
            ## Timeline
            - [x] Collect references
            - [ ] First draft of the home page @\(day(2))
            - [ ] Review with Mina @\(day(6))
            The last week is its own page: \(link(launch)).
            """)
        try await store.updateBody(launch.id, body: """
            # Launch checklist
            - [ ] Redirect the old addresses @\(day(12))
            - [ ] Check every page on a phone
            - [ ] Compress the images
            - [ ] Switch the domain over @\(day(14))
            Back to \(link(redesign)), or up to \(link(projects)).
            """)

        // MARK: The hub
        try await store.updateBody(examples.id, body: """
            # Examples
            A short tour of bit, written as ordinary pages: change anything, or move the whole folder to the Trash when you're done.
            - \(link(writing)): headings, emphasis, lists, tasks with dates, quotes, code, tables, math and footnotes
            - \(link(links)): links between pages and to headings, backlinks, unlinked mentions
            - \(link(photos)): images and a gallery
            - \(link(trips)): a collection with properties and four views
            - \(link(board)): the same collection inside a page
            - \(link(jeju)): 한국어로 쓴 페이지, 띄어쓰기 없이도 초성으로도 찾는 검색
            - \(link(projects)): pages inside pages, three levels deep
            The saved search Travel in the sidebar finds every page tagged #travel.
            """)

        // Icons, as the icon picker sets them.
        let icons: [(Page, String, IconColor)] = [
            (examples, "star", .yellow), (writing, "pencil.and.ruler", .blue), (links, "bookmark", .indigo),
            (photos, "camera", .orange), (trips, "airplane", .teal), (board, "map", .green), (packing, "checklist", .brown),
            (jeju, "leaf", .mint), (projects, "folder", .gray), (redesign, "paintbrush", .purple), (launch, "flag", .red),
        ]
        for (p, symbol, color) in icons { try await store.setIcon(p.id, symbol: symbol, color: color.rawValue) }

        // A saved search.
        if !store.savedSearches().contains(where: { $0.query == "#travel" }) {
            _ = try await store.createSearch(name: "Travel", query: "#travel")
        }
    }
}
