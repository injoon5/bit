import Foundation
import Testing
@testable import BitKit

/// Print source and share HTML are stored or shipped output: these pin them
/// byte for byte on the sample documents and on pages like the seed and demo
/// ones. The template source and the share CSS are replaced by a marker (they
/// are files, not renderer output). Goldens live in `Tests/Goldens`; run with
/// `BIT_RECORD_GOLDENS=1` to write them after an intended change.
struct RenderGoldenTests {

    static let goldens = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Goldens")

    private func check(_ output: String, _ name: String) throws {
        let url = Self.goldens.appendingPathComponent(name)
        if ProcessInfo.processInfo.environment["BIT_RECORD_GOLDENS"] == "1" {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.write(to: url, atomically: true, encoding: .utf8)
            return
        }
        let expected = try String(contentsOf: url, encoding: .utf8)
        if output != expected {
            let a = output.components(separatedBy: "\n"), b = expected.components(separatedBy: "\n")
            let k = (0..<min(a.count, b.count)).first { a[$0] != b[$0] } ?? min(a.count, b.count)
            Issue.record("\(name) differs at line \(k + 1):\n  got:      \(k < a.count ? a[k] : "<end>")\n  expected: \(k < b.count ? b[k] : "<end>")")
        }
    }

    // MARK: - Typst

    private func typst(_ markdown: String, _ template: PrintTemplate, serif: Bool = true, date: String? = nil) -> String {
        let options = TypstRenderer.Options(template: template, bodyFont: serif ? .serif : .sans, date: date,
                                            imagePath: { $0.hasPrefix("blob:") ? "blobs/\($0.dropFirst(5).prefix(8)).png" : nil })
        let out = TypstRenderer.render(markdown, options: options)
        let face: PrintFont = template.hasFontChoice ? (serif ? .serif : .sans) : .serif
        let source = TypstRenderer.templateSource(template, font: face)
        #expect(out.components(separatedBy: source).count == 2, "the template source appears once")
        return out.replacingOccurrences(of: source, with: "/* template: \(template.file(face)).typ */")
    }

    @Test func typstOfEveryDocument() throws {
        for (name, md) in Fixtures.all {
            try check(typst(md, .simple), "typst/\(name)-simple-serif.typ")
        }
    }

    @Test func typstOfEveryTemplate() throws {
        let docs = [("printEnglish", SampleDocuments.printEnglish), ("printKorean", SampleDocuments.printKorean),
                    ("printSpeech", SampleDocuments.printSpeech), ("kitchen", Fixtures.kitchen)]
        for (name, md) in docs {
            try check(typst(md, .simple, serif: false, date: "2026-11-29"), "typst/\(name)-simple-sans.typ")
            for t in [PrintTemplate.report, .speech, .letter, .handout] {
                try check(typst(md, t, date: "2026-11-29"), "typst/\(name)-\(t.rawValue).typ")
            }
        }
    }

    // MARK: - HTML

    static func shelf() -> CollectionSnapshot {
        let status = PropDef(key: "ks", name: "Status", type: .select, options: ["To read", "Reading", "Done"])
        let pages = PropDef(key: "kp", name: "Pages", type: .number)
        let finished = PropDef(key: "kf", name: "Finished", type: .date)
        let tags = PropDef(key: "kt", name: "Tags", type: .multiSelect, options: ["novel", "classic"])
        let owned = PropDef(key: "ko", name: "Owned", type: .checkbox)
        let link = PropDef(key: "kl", name: "Link", type: .url)
        var page = Page(id: "c1", parentId: nil, sortKey: "a", kind: .collection, body: "# Bookshelf\n", title: "Bookshelf & <co>",
                        icon: nil, iconColor: nil, font: nil, width: nil, printTemplate: nil, pinned: false, createdAt: Date(timeIntervalSince1970: 0),
                        updatedAt: Date(timeIntervalSince1970: 0), trashedAt: nil, dailyDate: nil, clocks: [:], syncedBody: nil)
        page.schema = [status, pages, finished, tags, owned, link]
        page.views = [CollectionView(id: "v1", kind: .table, sort: .init(key: "ks", descending: false)),
                      CollectionView(id: "v2", kind: .gallery), CollectionView(id: "v3", kind: .list, visible: ["kp", "ks"]),
                      CollectionView(id: "v4", kind: .calendar, dateKey: "kf")]
        let rows = [
            CollectionRow(id: "r1", title: "Piranesi", props: ["ks": .select("Reading"), "kp": .number(272), "kt": .multi(["novel"]),
                                                              "ko": .checkbox(true), "kl": .url("https://en.wikipedia.org/wiki/Piranesi_(novel)")],
                          preview: "The Beauty of the House is immeasurable.", firstImage: "blob:" + String(repeating: "e", count: 64), sortKey: "a"),
            CollectionRow(id: "r2", title: "<b>Middlemarch</b>", props: ["ks": .select("To read"), "kp": .number(880), "kl": .url("not a url")],
                          preview: "A study of provincial life.", sortKey: "b"),
            CollectionRow(id: "r3", title: "소년이 온다", props: ["ks": .select("Done"), "kp": .number(216), "kf": .date("2026-11-14"),
                                                            "kt": .multi(["novel", "classic"]), "ko": .checkbox(false)], sortKey: "c"),
            CollectionRow(id: "r4", title: "", props: ["kf": .date("2026-10-02")], sortKey: "d"),
        ]
        return CollectionSnapshot(page: page, rows: rows)
    }

    private func html(_ markdown: String, serif: Bool = false, rich: Bool = true) -> (String, [String]) {
        var options = HTMLRenderer.Options(serif: serif)
        if rich {
            let snap = Self.shelf()
            options = HTMLRenderer.Options(
                serif: serif,
                properties: [("Status", .select("Draft")), ("Tags", .multi(["a & b", "c"])), ("Due", .date("2026-12-03")),
                             ("Budget", .number(1_800_000)), ("Packed", .checkbox(false)), ("Done", .checkbox(true)),
                             ("Site", .url("https://bit.ij5.dev")), ("Note", .text("<plain> \"text\""))],
                math: { latex, display in "<svg data-latex=\"\(display ? "D" : "I")\">\(latex.count)</svg>" },
                image: { $0.hasPrefix("blob:") ? "/s/slug/b/\($0.dropFirst(5).prefix(8))" : nil },
                collection: { $0 == "c1" ? snap : nil },
                footer: "Updated 2026-11-29")
            options.pageURL = { $0 == "shared1" ? "https://bit.ij5.dev/s/other" : nil }
            options.ogImage = "https://bit.ij5.dev/s/slug/b/og"
            options.url = "https://bit.ij5.dev/s/slug"
            options.pageId = "fig1"
            options.icons = true
        }
        let (out, blobs) = HTMLRenderer.render(markdown, options: options)
        #expect(out.components(separatedBy: HTMLRenderer.css).count == 2, "the CSS appears once")
        return (out.replacingOccurrences(of: HTMLRenderer.css, with: "/* css */"), blobs)
    }

    @Test func htmlOfEveryDocument() throws {
        for (name, md) in Fixtures.all {
            let (rich, blobs) = html(md)
            try check(rich + "\n<!-- blobs: \(blobs.joined(separator: ", ")) -->\n", "html/\(name).html")
            let (bare, _) = html(md, serif: true, rich: false)
            try check(bare, "html/\(name)-bare.html")
        }
    }
}

/// Pages for the goldens: the sample documents, pages written like the seed
/// and demo ones (fixed ids and dates), every construct together, and the
/// blocks a page can end inside.
enum Fixtures {
    static let blobA = "blob:" + String(repeating: "a", count: 64)
    static let blobB = "blob:" + String(repeating: "b", count: 64)
    static let blobC = "blob:" + String(repeating: "c", count: 64)
    static let blobD = "blob:" + String(repeating: "d", count: 64)

    static let all: [(String, String)] = [
        ("editorSample", SampleDocuments.editorSample),
        ("printEnglish", SampleDocuments.printEnglish),
        ("printKorean", SampleDocuments.printKorean),
        ("printSpeech", SampleDocuments.printSpeech),
        ("seedMath", seedMath), ("seedReading", seedReading), ("seedWinter", seedWinter),
        ("demoWriting", demoWriting), ("demoTables", demoTables), ("demoPhotos", demoPhotos), ("demoKorean", demoKorean),
        ("kitchen", kitchen),
        ("figures", figures),
        ("endInCode", "# Ends in code\ntext\n```swift\nlet a = \"<1>\""),
        ("endInMath", "# Ends in math\ntext\n$$\nx^2\n+ y"),
        ("endInEmbed", "# Ends in an embed\n```bit-view collection=p:c1 view=v1"),
        ("endInList", "# Ends in a list\n- a\n  - b\n1. c"),
        ("titleOnly", "Just a title with *style* and $x$"),
        ("empty", ""),
    ]

    static let seedMath = #"""
        # Notes on math
        A circle of radius $r$ has area $A = \pi r^2$, and the mean is $\bar{x} = \frac{1}{n}\sum x_i$ for short.
        $$
        \sum_{i=1}^{n} i = \frac{n(n+1)}{2}
        $$
        Prices like $5 and $10 stay text. 원의 넓이는 $\pi r^2$ 이다.
        """#

    static let seedReading = """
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
        """

    static let seedWinter = """
        # Winter reading
        What's on the shelf this winter, from the [[Bookshelf|p:c1]]:
        ```bit-view collection=p:c1 view=gallery
        ```
        Next: pick two for the trip.
        """

    static let demoWriting = """
        # Writing in bit
        Every line is its own paragraph. Markdown shows as you type and hides when you move on: **bold**, *italic*, `code`, ==highlights==, and links to other pages like [[Winter reading|p:shared1]]. Dates like @2026-11-29 link to that day's note. Tags like #demo are searchable.

        ## Lists and tasks
        - Bullets nest with Tab
          - like this
        1. Numbered lists continue on Return
        - [ ] A task due today shows in today's note @2026-11-29
        - [ ] An overdue one shows there too, with its date @2026-11-28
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
        """

    static let demoTables = #"""
        # Tables and math
        Tables are plain pipe text underneath. Click a cell to edit it (on iPhone, tap it; tap the header row for columns). Tab moves on, and Tab past the last cell adds a row. Click a header to sort.
        | App | Started | Notes | Price |
        | --- | --- | ---: | ---: |
        | Notion | 2016 | 1,240 | $10 |
        | Obsidian | 2020 | 860 | $0 |
        | bit | 2026 | 214 | $0 |
        {: widths=3,2,2,2}
        Math renders with the same engine as print. Inline: the area of a circle is $A = \pi r^2$. A block:
        $$
        \sum_{k=1}^{n} k = \frac{n(n+1)}{2}
        $$
        Prices like $5 and $10 stay text.
        """#

    static let demoPhotos = """
        # Photos and files
        Paste or drop images (on iPhone: the photo button above the keyboard). One image shows at its own shape:
        ![IMG_0001.jpeg](\(blobA))
        Images on consecutive lines make a gallery:
        ![IMG_0002.jpeg](\(blobB))
        ![IMG_0003.heic](\(blobC))
        ![IMG_0001.jpeg](\(blobA))
        Other files, like this PDF, show as a chip. Click or tap any of them for Quick Look.
        ![Report.pdf](\(blobD))
        """

    static let demoKorean = """
        # 한국어로 쓰기
        bit은 한글 입력을 그대로 받아들입니다. 맞춤법 검사기가 자주 틀리는 표현을 알려 줍니다. 예를 들어 몇일 뒤에 만나자고 했는데 금새 잊어버렸다. 밑줄이 그어진 말을 눌러 고칠 수 있습니다.
        검색은 띄어쓰기를 무시합니다. '할수있다'로 찾아도 할 수 있다가 나옵니다. 초성만 입력해도 됩니다(ㅎㄱ → 한국어).
        > [!note] 원고지 매수
        > Aa를 누르면 글자 수와 단어 수를 볼 수 있습니다.
        > [!note]
        ## 할 일
        - [ ] 결론 다시 쓰기 @2026-11-30
        > [!warning]
        > 경고 본문
        """

    /// M7: heading links (here, to a shared page, to an unshared one), image widths, captions under an image and a gallery.
    static let figures = """
        # Figures and headings
        See [[Setup|p:fig1#Setup]] below, [[Shared page › Notes|p:shared1#Notes]] and [[Some page › Gone|p:abc123#Gone]].
        ## Setup
        ![wide.png|320](\(blobA))
        *The bench, from the **left***
        ## Setup
        ![a.jpg](\(blobB))
        ![b.jpg|200x100](\(blobC))
        *Two views, one caption*
        ![c.png](\(blobD))
        not a caption: *only part* of the line
        ### 도쿄 & Kyoto!
        text
        """

    static let kitchen = #"""
        # Kitchen sink & <escapes> "quoted" 'single' #notatag
        Plain text with **bold**, *italic*, ***both***, `code with $ and *`, and _under_.
        Links: [[Some page|p:abc123]], [[Shared page|p:shared1]], an embed ![[Embedded|p:emb1]], and [[No target]].
        External: [the site](https://example.com/a?b=c&d=e), [mail me](mailto:a@b.co), bare https://bit.ij5.dev/path, and (https://example.com/x).
        Dates @2026-11-29 and tags #tag/sub #한글태그, ==highlighted== text, a note[^a] and again[^a], a second[^b], and a missing one[^zz].
        Math inline $x^2 + y_1$ and $\frac{1}{2}$, escaped \$5 and \*stars\*.
        Typst specials: # * _ ` $ < > @ [ ] = - + / ~ \ and HTML: < > & " '

        ## Heading two
        ### Heading three
        #### Heading four
        ##### Heading five
        ###### Heading six

        - Bullet one
        - Bullet two with **bold**
          - Nested bullet
            - Deeper bullet
          - Back to nested
        - Bullet three
        * Star bullet
        + Plus bullet

        1. First
        2. Second
           1. Nested ordered
        3. Third

        5. Starts at five
        6) Six

        - [ ] Open task @2026-12-01
        - [x] Done task
          - [ ] Nested task
        - [ ] Task with a [[link|p:abc123]]
        1. Ordered right after tasks
        - bullet after ordered
        A paragraph right after a list.
        - [X] Capital X

        > A plain quote with *emphasis*.
        > Second line of the quote.

        > [!note]
        > A note without a title.

        > [!tip] A tip title with **bold**
        > Tip body.
        > Second tip line.

        > [!warning]- Folded warning
        > Careful.

        > [!abstract] Summary first
        > The abstract body.

        > [!success]
        > Done well.

        > [!custom] Custom kind
        > Unknown kinds fall back.

        > [!summary]
        > A second summary-like callout.
        >
        > [!note] Not a callout header on a later line.

        ```swift
        let x = "<tag> & \"quotes\""
        print(x) // done
        ```
        ~~~
        tilde fence with ``` inside
        ~~~
        ```
        no language
        ```
        ```` md extra words
        nested ``` fence
        ````

        | Name | Count | Date |
        | :--- | :---: | ---: |
        | **Alpha** | 3 | @2026-01-02 |
        | Beta [[p|p:abc123]] | 10 | |
        | Gamma $x$ | 2 | @2025-12-31 |
        {: widths=3,1,2 sort=2d}

        | Just | pipes |
        | no delimiter |

        | A | B |
        | --- | --- |
        | 1 | 2 \| 3 |

        Text between tables.
        ---
        ***
        ___
        - - -
        Paragraph after rules.

        $$
        \sum_{i=1}^{n} i = \frac{n(n+1)}{2}
        $$
        $$E = mc^2$$
          $$a+b$$
        $$
        $$

        ![photo](blob:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)
        ![second photo](blob:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)
        ![report.pdf](blob:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc)

        ![single](https://example.com/one.png)
          ![indented two](blob:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd)

        ![](blob:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd)
        Paragraph after image.

        — Ada Lovelace
        -- Charles Babbage
        – En dash name

        ```bit-view collection=p:c1 view=v1
        ```
        ```bit-view collection=p:missing view=table
        ```
        ```bit-view collection=p:c1 view=v3
        ```
        ```bit-view collection=p:c1 view=v4
        ```
        ```bit-view collection=c1
        ```
        ```bit-view
        ```

        [^a]: Footnote **a** with a [link](https://example.com) and $y$ and ![[x|p:emb2]].
        [^b]: Footnote b, ==marked==.
        Last line.
        """#
}
