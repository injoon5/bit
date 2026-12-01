import Foundation
import BitKit

/// The design review's pages (`-BitSeedElements YES` on a `-BitSeed` store,
/// research/design-review): "Markdown elements", every element the editor
/// draws on one page, made once.
enum DesignSamples {
    static let elementsTitle = "Markdown elements"

    static func seed(_ store: Store) async {
        guard !store.summaries().contains(where: { $0.title == elementsTitle }) else { return }
        let photos = SamplePhotos.make()
        let image = photos.isEmpty ? "" : ((try? await store.addBlob(photos[0].data, mime: photos[0].mime, name: photos[0].name)) ?? "")
        let shelf = store.summaries().first { $0.title == "Bookshelf" }
        let sample = store.summaries().first { $0.title == SampleDocuments.Titles.sample }
        let link = sample.map { PageLink.markdown(id: $0.id, title: $0.title) } ?? "[[On writing slowly]]"
        let today = DailyNotes.today()
        let soon = DailyNotes.adding(days: 3, to: today)
        let embed = shelf.map { CollectionEmbed.markdown(collection: $0.id, view: "table") } ?? ""
        let body = """
            # \(elementsTitle)
            A paragraph in Latin, long enough to wrap onto a second line at the iPhone's width and at a narrow Mac window.
            한국어 문단입니다. 줄이 바뀔 만큼 길게 써서 두 번째 줄에서 글자 사이와 줄 간격이 어떻게 보이는지 확인합니다.
            Mixed in one line: the sync engine 동기화 엔진 keeps 메모 in markdown, 그대로.
            # Heading 1
            ## Heading 2
            ### Heading 3
            #### Heading 4
            ##### Heading 5
            ###### Heading 6
            Inline: **bold**, *italic*, ~~strike~~, ==highlight==, `inline code`, a [web link](https://example.com), a page link \(link), a tag #reading, a date @\(today) and @\(soon).
            - A bullet
            - Another bullet
              - Nested once
                - Nested twice
            1. First
            2. Second
               1. Nested number
            - [ ] An open task @\(soon)
            - [x] A done task
            - [ ] 한국어 할 일
            > A one-line quote.

            > A quote over
            > several lines,
            > > with a nested quote inside.

            > [!tip] bit has no callouts: this is the quote's text.
            > Its second line.

            ```swift
            let greeting = "Hello, 세계"
            print(greeting)
            ```
            | Book | Author | Pages |
            | --- | --- | ---: |
            | The Remains of the Day | Kazuo Ishiguro | 258 |
            | 소년이 온다 | 한강 | 216 |

            ---
            \(image)
            *A caption under the image*
            Inline math $e^{i\\pi} + 1 = 0$ in a sentence.
            $$
            \\int_0^1 x^2 \\, dx = \\frac{1}{3}
            $$
            A sentence with a footnote.[^1]
            \(embed)
            [^1]: The footnote's text.
            The end.
            """
        _ = try? await store.createPage(body: body + "\n")
    }
    /// "Overlaps" (made once on a `-BitSeed` store, `-BitShow overlaps`): what the editor draws
    /// behind or over text, next to Latin and to Korean, at every heading and body size, in
    /// every kind of block, and pushed along a line a word at a time so that some land at a
    /// line's end and some at its start, whatever the width.
    static func overlapsPage() async -> String? {
        let title = "Overlaps"
        if let page = App.page(matching: title) { return page.id }
        var lines = ["# \(title)"]
        let samples = ["Ship it @2026-12-04 then `code`, tight (@2026-12-04) and x`code`y, a [link](https://example.com)x and y==marked==z.",
                       "마감은 @2026-12-04 그리고 `코드` 입니다, 붙여서 (@2026-12-04) 할일`코드`끝, [링크](https://example.com)끝 그리고 앞==형광==뒤."]
        for sample in samples {
            lines.append(sample)
            for level in 1...6 { lines.append(String(repeating: "#", count: level) + " " + sample) }
            lines += ["- " + sample, "  - " + sample, "1. " + sample, "10. " + sample, "- [ ] " + sample, "- [x] " + sample,
                      "> " + sample, "> > " + sample, ""]
        }
        for n in 1...14 {
            lines.append(String(repeating: "word ", count: n * 2) + "@2026-12-04 `a code span here` 그리고 @2026-12-25 끝.")
            lines.append(String(repeating: "word ", count: n * 2) + "[a link of a few words](https://example.com) ==a highlight of a few words== 끝.")
        }
        lines += ["> A quote with `code` and [a link](https://example.com)", "> Its second line, ==marked==.", "", "> 인용 @2026-12-04 (@2026-12-04).", ""]
        // Marks of one kind on one line, each starting on a different run, and one that wraps.
        let level = ["Level: ==plain== and ==**bold** first== and ==_italic_ first== and ==`code` first== and ==[a link](https://example.com) first==, then one that wraps: ==a stroke that starts on one line and **runs on** to the next, however wide the page is, with `code` in it and more words after that==, a date @2026-12-04, `code` and **`bold code`**.",
                     "한 줄에: ==보통== 과 ==**굵게** 먼저== 와 ==_기울여_ 먼저== 와 ==`코드` 먼저== 와 ==[링크](https://example.com) 먼저== 그리고 긴 것: ==한 줄에서 시작해 **다음 줄**까지 이어지는 형광펜, 창이 아무리 넓어도 `코드`와 함께 끝까지 이어집니다==, 날짜 @2026-12-04, `코드` 와 **`굵은 코드`**."]
        for sample in level { lines += [sample, "## " + sample, "- " + sample, "> " + sample, ""] }
        lines.append("Inline math $e^{i\\pi} + 1 = 0$ beside text, and tight$x^2$here.")
        lines += ["", "| Book | Pages |", "| --- | --- |", "| Piranesi | 272 |", "Text right under the table."]
        if let shelf = App.page(matching: "Bookshelf") {
            lines += ["Text right over the embed.", CollectionEmbed.markdown(collection: shelf.id, view: "list"), "Text right under the embed."]
        }
        return try? await App.store.createPage(body: lines.joined(separator: "\n") + "\n").id
    }
    /// "Links and highlights" (made once on a `-BitSeed` store): web links, highlights, struck
    /// text and quotes, in Latin and Korean, in a heading, a list and a quote, and long enough
    /// to wrap, for the design review's screenshots.
    static func linksPage() async -> String? {
        let title = "Links and highlights"
        if let page = App.page(matching: title) { return page.id }
        let body = """
            # \(title)
            Read [the TextKit notes](https://developer.apple.com/documentation/uikit/textkit) before the next draft, then ==mark what matters== and move on.
            한국어 문장 안의 [웹 링크](https://example.com/ko)와 ==형광펜으로 그은 부분==도 같은 줄에 섭니다.
            ## A heading with [a link](https://example.com) and ==a highlight==
            A long line whose link has to wrap: the words run on until [a link that is long enough to break across two lines of the column, whatever its width](https://example.com/long), and a highlight that does the same: ==a stroke that starts on one line and ends on the next one, as a marker would, however wide the page is==.
            - A list item with [a link](https://example.com), ==a highlight==, ==**bold** in a highlight== and ~~struck text~~.
            - [ ] A task with [a link](https://example.com) @2026-12-04

            > A quote with [a link](https://example.com) and ==a highlight== inside,
            > over two lines.

            > A plain quote,
            > > with a quote in it.
            """
        // A page link too, for the clicks' check and the preview's (to a page longer than a preview holds).
        let other = (App.page(matching: elementsTitle) ?? App.page(matching: "Bookshelf")).map {
            "\nA page link to \(PageLink.markdown(id: $0.id, title: "the other page")) in a line of text.\n\nA tall line with a link, to click high and low: [a link in a heading's line](https://example.com/tall)."
        } ?? ""
        return try? await App.store.createPage(body: body + other + "\n").id
    }
    /// The words `nonWordsPage` misspells in prose (to be marked) and the ones that are not
    /// words at all (never to be marked).
    static let misspelled = ["sentense", "mispelled"]
    static let nonWords = ["exampel", "qwertzu", "asdfgh", "zxcvbn", "somone", "a7f1d7c31aa85f51347d27fae0b72dfdede4f5d99f3ba69e0be92b834f8c3eb7",
                           "zxcvqw", "p0", "codde", "spann", "mathh", "taggword", "classs", "wrappr", "nbspp", "funcc", "brokken", "fraac"]
    /// "Not words" (made once on a `-BitSeed` store): a misspelling in prose, and everything a
    /// page holds that isn't prose (addresses, `blob:` references, link and image destinations,
    /// code, math, a tag, a date, a page link, HTML), each with letters no dictionary has.
    static func nonWordsPage() async -> String? {
        let title = "Not words"
        if let page = App.page(matching: title) { return page.id }
        let hash = nonWords[5]
        let link = (App.page(matching: "Bookshelf") ?? App.page(matching: elementsTitle)).map { PageLink.markdown(id: $0.id, title: "qwertzu asdfgh") } ?? ""
        let body = """
            # \(title)
            A sentense with a mispelled word, to be marked.
            See https://exampel.com/qwertzu/asdfgh and www.exampel.org/zxcvbn or mailto:somone@exampel.com, or write to somone@exampel.com.
            A reference, blob:\(hash), in a line of text.
            A [web link](https://exampel.com/zxcvqw) and ![p0.jpg](blob:\(hash)) inline.
            Inline `codde spann` and $mathh^2$ and #taggword and @2026-12-04 and \(link).
            Some <div classs="wrappr">markup</div> and &nbspp; here.
            ![p0.jpg](blob:\(hash))
            ```swift
            funcc brokken() {}
            ```
            $$
            \\fraac{a}{b}
            $$
            """
        return try? await App.store.createPage(body: body + "\n").id
    }
    /// "Prints" (made once on a `-BitSeed` store): a small collection whose rows are four pages
    /// with a photo and three with text only (Latin, Korean, a long one), for the gallery cards'
    /// screenshots (`-BitShow gallery`, with `-BitCollectionKind gallery`).
    static func printsShelf() async -> String? {
        let title = "Prints"
        if let page = App.page(matching: title) { return page.id }
        guard let shelf = try? await App.store.createCollection(title: title) else { return nil }
        let photos = SamplePhotos.make()
        let captions = ["Temple at dusk": "The stage in the last light.", "Moss garden": "After the rain, before the crowds.",
                        "Raked sand": "Fifteen stones, never all in view.", "Pond in winter": "A heron, standing very still."]
        for (photo, entry) in zip(photos, captions.sorted { $0.key > $1.key }) {
            guard let row = try? await App.store.addRow(to: shelf.id, title: entry.key),
                  let image = try? await App.store.addBlob(photo.data, mime: photo.mime, name: photo.name) else { continue }
            _ = try? await App.store.updateBody(row.id, body: "# \(entry.key)\n\(image)\n\(entry.value)\n")
        }
        let notes = [
            ("Notes on paper", "Cotton rag holds a deeper black than anything coated. It wants a slower print and a day to dry.\nMat board: four ply, off-white, never bright white.\nSign in pencil, bottom right, under the image."),
            ("인화 메모", "면지는 코팅지보다 검정이 깊다. 천천히 뽑고 하루 말린다.\n매트는 4겹, 미색으로.\n서명은 연필로, 사진 아래 오른쪽에."),
            ("To frame", "- [ ] Order two 40 × 50 frames\n- [ ] Pick up the mats"),
        ]
        for (name, text) in notes {
            guard let row = try? await App.store.addRow(to: shelf.id, title: name) else { continue }
            _ = try? await App.store.updateBody(row.id, body: "# \(name)\n\(text)\n")
        }
        return shelf.id
    }
}
