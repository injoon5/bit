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

            > [!tip] A callout
            > Its body, on the next line.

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
        let samples = ["Ship it @2026-12-04 then `code`, tight (@2026-12-04) and x`code`y.",
                       "마감은 @2026-12-04 그리고 `코드` 입니다, 붙여서 (@2026-12-04) 할일`코드`끝."]
        for sample in samples {
            lines.append(sample)
            for level in 1...6 { lines.append(String(repeating: "#", count: level) + " " + sample) }
            lines += ["- " + sample, "  - " + sample, "1. " + sample, "10. " + sample, "- [ ] " + sample, "- [x] " + sample,
                      "> " + sample, "> > " + sample, ""]
        }
        for n in 1...14 {
            lines.append(String(repeating: "word ", count: n * 2) + "@2026-12-04 `a code span here` 그리고 @2026-12-25 끝.")
        }
        lines.append("Inline math $e^{i\\pi} + 1 = 0$ beside text, and tight$x^2$here.")
        lines += ["", "| Book | Pages |", "| --- | --- |", "| Piranesi | 272 |", "Text right under the table."]
        if let shelf = App.page(matching: "Bookshelf") {
            lines += ["Text right over the embed.", CollectionEmbed.markdown(collection: shelf.id, view: "list"), "Text right under the embed."]
        }
        return try? await App.store.createPage(body: lines.joined(separator: "\n") + "\n").id
    }
}
