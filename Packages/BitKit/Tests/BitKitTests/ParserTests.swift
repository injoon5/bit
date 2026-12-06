import Foundation
import Testing
@testable import BitKit

@Suite struct ParserTests {

    private func text(_ s: String, _ r: Range<Int>) -> String {
        String(decoding: Array(s.utf16)[r], as: UTF16.self)
    }

    /// Block kinds and the title rule; `> >` is a quote in a quote (every `>` belongs to the
    /// marker, and the line knows its depth); `![name|320](src)` and `|320x200` set an image's
    /// width (height ignored), and a line right after image lines that is wholly emphasized is
    /// their caption. bit has no callouts: `> [!tip] Title` is a quote whose text is
    /// `[!tip] Title`, on every surface.
    @Test func blocksQuotesAndImages()  {
        do {
            let doc = MarkdownDocument("""
            Untitled without hash
            ## Heading
            - [ ] open task
            - [x] done
            * bullet
            12. ordered
            > quote
            ```swift
            let x = **not bold**
            ```

            #tag is not a heading
            """)
            let kinds = doc.lines.map(\.style.block)
            #expect(kinds == [
                .heading(level: 1), .heading(level: 2), .task(indent: 0, checked: false), .task(indent: 0, checked: true),
                .bullet(indent: 0), .ordered(indent: 0, number: 12), .quote, .codeFence, .code, .codeFence, .blank, .paragraph,
            ])
            #expect(doc.lines[0].style.isTitle)
            #expect(doc.lines[0].style.markers.isEmpty)       // no `#` to hide, still H1
            #expect(doc.lines[8].style.runs.isEmpty)           // code is never parsed inline
            #expect(doc.lines[11].style.runs.first?.style == .tag)

            let title = MarkdownDocument("# Title\nbody").lines[0].style
            #expect(title.isTitle && title.contentStart == 2)
            #expect(title.markers.first?.kind == .heading)

            let quotes = MarkdownDocument("T\n> one\n> > two\n>> two again\n>>>three\nplain").lines.map(\.style)
            #expect(quotes.map(\.quoteDepth) == [0, 1, 2, 2, 3, 0])
            #expect(quotes.map(\.contentStart) == [0, 2, 4, 3, 3, 0])
            #expect(quotes[2].markers.first?.range == 0..<4)
            #expect(quotes[2].markers.first?.kind == .quote)

            let images = MarkdownDocument("# T\n![a.png|320](blob:x)\n![b|200x100](blob:y)\n*One caption*\n![c|wide](blob:z)\n*part* of it\n![d](blob:w)\n\n*after a gap*")
            let l = images.lines.map(\.style)
            #expect(l[1].imageWidth == 320 && l[2].imageWidth == 200 && l[4].imageWidth == nil)
            #expect(l[1].attachment(Array("![a.png|320](blob:x)".utf16))?.alt == "a.png")
            #expect(l[4].attachment(Array("![c|wide](blob:z)".utf16))?.alt == "c|wide")
            #expect(l[3].isCaption && l[3].block == .paragraph)
            #expect(!l[5].isCaption && !l[8].isCaption)
            // Editing the image line away re-reads the next line.
            var d = MarkdownDocument("# T\n![a](blob:x)\n*cap*")
            #expect(d.lines[2].style.isCaption)
            let edited = Array("# T\nxa](blob:x)\n*cap*".utf16)
            d.applyEdit(replacing: 4..<6, newLength: 1, in: edited)
            #expect(!d.lines[2].style.isCaption)
        }
        do {
            let s = "T\n> [!tip] Read **this**\n> and this"
            let doc = MarkdownDocument(s)
            let line = doc.lines[1]
            #expect(line.style.block == .quote)
            #expect(line.style.markers.map(\.kind).filter { $0 != .inline } == [.quote])
            let units = Array(Array(s.utf16)[line.start..<line.end])
            let visible = line.style.visiblePieces(units).map { piece -> String in
                switch piece { case .text(let t): t; case .run(let t, _): t }
            }.joined()
            #expect(visible == "[!tip] Read this")
            // Share pages and print: a plain quote, the words as typed.
            let html = HTMLRenderer.render(s).html
            #expect(html.contains("<blockquote>") && html.contains("[!tip] Read <strong>this</strong>") && !html.contains("class=\"callout"))
            let typst = TypstRenderer.render(s, options: TypstRenderer.Options(template: .simple))
            #expect(typst.contains("#bit-quote[") && typst.contains("!tip") && !typst.contains("bit-callout("))
        }
    }

    /// Inline runs and their markers. `[text](https://…)`, `==highlight==` and `~~strike~~` are
    /// runs with hidden markers, so the editor shows them as print and share pages do; what is
    /// inside them is still parsed. Emphasis edge cases: nesting, intraword `_`, spaced `*`,
    /// escapes, a Korean particle right after.
    @Test func inlineRunsAndMarkers() throws {
        let s = "Good **quiet** 도구는 *조용*하다 [[Craft|p:01J9]] @2026-11-29 `**x**` #essay"
        let line = MarkdownDocument(s).lines[1 - 1].style   // line 0 is the title; that's fine for inline
        let runs = line.runs.map { (text(s, $0.range), $0.style) }

        #expect(runs.contains { $0 == ("**quiet**", .strong) })
        #expect(runs.contains { $0 == ("*조용*", .emphasis) })
        #expect(runs.contains { $0 == ("Craft", .link) })
        #expect(runs.contains { $0 == ("2026-11-29", .date) })
        #expect(runs.contains { $0 == ("`**x**`", .code) })        // code wins over emphasis
        #expect(runs.contains { $0 == ("#essay", .tag) })
        #expect(line.runs.first { $0.style == .link }?.payload == "p:01J9")

        let markers = line.markers.map { (text(s, $0.range), $0.kind) }
        #expect(markers.filter { $0.0 == "**" }.count == 2)
        #expect(markers.contains { $0 == ("|p:01J9", .linkTarget) })
        #expect(markers.contains { $0 == ("@", .inline) })
        // |p:id never reveals, even with the caret inside the link.
        let target = try #require(line.markers.first { $0.kind == .linkTarget })
        #expect(!target.isRevealed(by: target.range.lowerBound..<target.range.lowerBound))
        // ** shows only while the caret is inside the span's content (inner edges included):
        // not from the outer edges, and never for a range.
        let bold = try #require(line.markers.first { text(s, $0.range) == "**" })
        let outer = try #require(bold.revealRange), inner = try #require(bold.content)
        #expect(inner == (outer.lowerBound + 2)..<(outer.upperBound - 2))
        #expect(bold.isRevealed(by: inner.lowerBound..<inner.lowerBound))
        #expect(bold.isRevealed(by: inner.upperBound..<inner.upperBound))
        #expect(!bold.isRevealed(by: outer.upperBound..<outer.upperBound))
        #expect(!bold.isRevealed(by: outer.lowerBound..<outer.lowerBound))
        #expect(!bold.isRevealed(by: inner))
        // A page link and a date never open by the caret, only when opened on purpose.
        let link = try #require(line.markers.first { text(s, $0.range) == "[[" })
        let linkSpan = try #require(link.revealRange)
        #expect(link.content == nil)
        #expect(!link.isRevealed(by: (linkSpan.lowerBound + 3)..<(linkSpan.lowerBound + 3)))
        #expect(link.isRevealed(by: 0..<0, opened: linkSpan))
        let at = try #require(line.markers.first { text(s, $0.range) == "@" })
        #expect(!at.isRevealed(by: at.range.upperBound..<at.range.upperBound))

        let w = "See [the **docs**](https://example.com/a?b=1), ==marked *well*== and ~~gone~~; not [this](mailto:a@b.c), [^1] or a == b == c."
        let web = MarkdownDocument(w).lines[0].style
        func webRuns(_ style: InlineStyle) -> [String] { web.runs.filter { $0.style.contains(style) }.map { text(w, $0.range) } }
        #expect(webRuns(.url) == ["the ", "**docs**"])
        #expect(web.runs.filter { $0.style.contains(.url) }.allSatisfy { $0.payload == "https://example.com/a?b=1" })
        #expect(webRuns(.strong) == ["**docs**"])
        #expect(webRuns(.highlight).joined() == "==marked *well*==")
        #expect(webRuns(.strike) == ["~~gone~~"])
        // The markers that hide: `[`, `](url)`, the `==` and `~~` pairs (and the emphasis inside).
        let hidden = Set(web.markers.map { text(w, $0.range) })
        #expect(hidden.isSuperset(of: ["[", "](https://example.com/a?b=1)", "==", "~~"]))
        // A mailto link, a footnote and spaced `==` stay text.
        #expect(!web.runs.contains { text(w, $0.range).contains("this") && $0.style.contains(.url) })
        #expect(!hidden.contains("](mailto:a@b.c)"))
        #expect(web.markers.filter { text(w, $0.range) == "==" }.count == 2)
        // What a reader sees: the markers gone.
        let visible = web.visiblePieces(Array(w.utf16)).map { piece -> String in
            switch piece { case .text(let t): t; case .run(let t, _): t }
        }.joined()
        #expect(visible == "See the docs, marked well and gone; not [this](mailto:a@b.c), [^1] or a == b == c.")

        func styles(_ s: String) -> [String] {
            MarkdownDocument("t\n" + s).lines[1].style.runs.map { text("t\n" + s, ($0.range.lowerBound + 2)..<($0.range.upperBound + 2)) }
        }
        #expect(styles("***both***") == ["*", "**both**", "*"])  // nested: the middle is strong+emphasis
        #expect(MarkdownDocument("t\n***b***").lines[1].style.runs[1].style == [.strong, .emphasis])
        #expect(styles("snake_case_name") == [])                  // intraword _ is not emphasis
        #expect(styles("2 * 3 * 4") == [])                         // spaced * is not emphasis
        #expect(styles(#"\*not\*"#) == [])                          // escapes
        #expect(styles("**굵게**는") == ["**굵게**"])                 // Korean particle right after
    }

    /// The incremental parse must always equal a full parse of the same text.
    @Test func incrementalMatchesFullParse() {
        var rng = SplitMix(seed: 42)
        let snippets = ["**", "*", "_", "`", "```", "\n", "\n```\n", "# ", "- [ ] ", "> ", "[[", "]]", "|p:x",
                        "@2026-11-29", "#tag", "한글", "word ", " ", "1. ", "\n\n", "~~~"]
        var text = Array(Fixture.Documents.editorSample.utf16)
        var doc = MarkdownDocument(text: text)
        for step in 0..<2_000 {
            let a = Int.random(in: 0...text.count, using: &rng)
            let b = min(text.count, a + Int.random(in: 0...12, using: &rng))
            let insert: [UInt16] = Bool.random(using: &rng) ? Array(snippets.randomElement(using: &rng)!.utf16) : []
            text.replaceSubrange(a..<b, with: insert)
            doc.applyEdit(replacing: a..<b, newLength: insert.count, in: text)
            if step % 50 == 0 || step == 1_999 {
                let full = MarkdownDocument(text: text)
                #expect(doc.lines == full.lines, "diverged at step \(step)")
                if doc.lines != full.lines { return }
            }
        }
    }
}

extension ParserTests {
    /// Pipe tables: the lines parse as rows, delimiter and `{: }`; the model
    /// round-trips; one cell edit changes one line; sorting is display-only.
    @Test func pipeTableRoundTrip() throws {
        let text = "# T\nBefore\n| Name | Qty | When |\n| :--- | ---: | :-: |\n| Apple | 3 | @2026-12-01 |\n| Pear \\| Quince | 12 | |\n{: widths=2,1,1 sort=2d}\nAfter"
        let doc = MarkdownDocument(text)
        #expect(doc.lines[2].style.block == .tableRow)
        #expect(doc.lines[3].style.block == .tableDelimiter)
        #expect(doc.lines[6].style.block == .tableAttributes)
        #expect(doc.lines[7].style.block == .paragraph)
        // `{:` only counts right after a table.
        #expect(MarkdownDocument("# T\n{: widths=1}").lines[1].style.block == .paragraph)

        let blocks = doc.tableBlocks(in: Array(text.utf16))
        let block = try #require(blocks.first)
        #expect(blocks.count == 1 && block.lines == 2..<7)
        let t = block.table
        #expect(t.header == ["Name", "Qty", "When"])
        #expect(t.align == [.left, .right, .center])
        #expect(t.rows == [["Apple", "3", "@2026-12-01"], ["Pear | Quince", "12", ""]])
        #expect(t.widths == [2, 1, 1] && t.sort == PipeTable.Sort(column: 1, descending: true))
        #expect(t.displayOrder() == [1, 0])                   // 12 before 3: numbers, descending
        #expect(t.effectiveType(1) == .number)

        // Round trip: written, parsed again, the same table.
        let md = t.markdown()
        #expect(PipeTable.parse(md.components(separatedBy: "\n")) == t)
        #expect(md.contains("| Pear \\| Quince | 12 |  |"))
        // One cell edit → one changed line.
        var edited = t
        edited.rows[0][1] = "4"
        let before = md.components(separatedBy: "\n"), after = edited.markdown().components(separatedBy: "\n")
        #expect(zip(before, after).filter { $0 != $1 }.count == 1)
        // A row without a closing pipe and a short row are filled out.
        #expect(PipeTable.parse(["| a | b |", "|---|---|", "| 1"])?.rows == [["1", ""]])
        // Editing a row inside the table re-parses incrementally like a full parse.
        var live = MarkdownDocument(text)
        let ns = NSMutableString(string: text)
        let at = (text as NSString).range(of: "| 3 |").location + 2
        ns.replaceCharacters(in: NSRange(location: at, length: 1), with: "30")
        live.applyEdit(replacing: at..<(at + 1), newLength: 2, in: ns as NSString)
        #expect(live.lines.map(\.style) == MarkdownDocument(ns as String).lines.map(\.style))
    }
}

extension ParserTests {
    /// `$…$` and `$$` blocks parse as math (prices don't), and LaTeX becomes
    /// Typst math for print and on-screen rendering.
    @Test func mathParsesAndConvertsToTypst() {
        func runs(_ s: String) -> [StyleRun] { MarkdownDocument("# T\n" + s).lines[1].style.runs.filter { $0.style.contains(.math) } }
        #expect(runs("Area $x^2$ here").map(\.payload) == ["x^2"])
        #expect(runs("It cost $5 and $10 today").isEmpty)
        #expect(runs("Not $ x $ either").isEmpty)
        let doc = MarkdownDocument("# T\n$$\n\\frac{a}{b}\n$$\nafter\n$$E=mc^2$$")
        #expect(doc.lines.map(\.style.block) == [.heading(level: 1), .mathFence, .math, .mathFence, .paragraph, .mathLine])

        #expect(MathConvert.typst(#"\frac{a+b}{2}"#) == "frac(a+b, 2)")
        #expect(MathConvert.typst(#"x^{2} + y_1"#) == "x^2 + y_1")
        #expect(MathConvert.typst(#"\sum_{i=1}^{n} i"#) == "sum_(i=1)^n i")
        #expect(MathConvert.typst(#"\alpha\beta"#) == "alpha beta")
        #expect(MathConvert.typst(#"ab"#) == "a b")
        #expect(MathConvert.typst(#"\sqrt[3]{x}"#) == "root(3, x)")
        #expect(MathConvert.typst(#"\mathbb{R} \to \infty"#) == "bb(R) -> infinity")
        #expect(MathConvert.typst(#"\text{if } x \le 0"#) == "\"if \" x <= 0")
        #expect(MathConvert.typst(#"\begin{pmatrix} a & b \\ c & d \end{pmatrix}"#) == #"mat(delim: "(", a, b; c, d)"#)
        #expect(MathConvert.typst(#"\hat{x} + \unknown"#) == "hat(x) + \"unknown\"")
    }
}

extension ParserTests {
    /// `p:id#Heading` links the page (the link index ignores the anchor); the heading resolves
    /// by its text, NFC and any case, the first match wins, and a heading the page lacks
    /// resolves to nothing (its top).
    @Test func headingLinksParseAndResolve() throws {
        let link = PageLink.markdown(id: "abc", title: "Trip", heading: "Day | 1")
        #expect(link == "[[Trip › Day - 1|p:abc#Day - 1]]")
        #expect(PageLink.markdown(id: "me", title: nil, heading: "Plan") == "[[Plan|p:me#Plan]]")

        let body = "# Notes\nSee \(link) and [[Trip|p:abc]].\n## 서울 *Day*\ntext\n## day - 1\n## Day - 1"
        let (links, _) = PageText.index(body)
        #expect(links.filter { $0.kind == .page }.map(\.target) == ["abc"])
        let line = MarkdownDocument(body).lines[1]
        let run = try #require(line.style.runs.first { $0.style.contains(.link) })
        #expect(PageLink.target(try #require(run.payload))! == ("abc", "Day - 1"))
        #expect(PageLink.target("p:abc")! == ("abc", nil))

        // NFC (decomposed Hangul from a file), any case, first match.
        let decomposed = "서울 day".decomposedStringWithCanonicalMapping
        let headings = PageHeadings.list(body)
        #expect(headings.map(\.text) == ["서울 Day", "day - 1", "Day - 1"])
        #expect(PageHeadings.location(of: decomposed, in: body) == headings[0].location)
        #expect(PageHeadings.location(of: "DAY - 1", in: body) == headings[1].location)
        #expect((body as NSString).substring(from: headings[1].location).hasPrefix("day - 1"))
        #expect(PageHeadings.location(of: "Gone", in: body) == nil)
        #expect(PageHeadings.slugs(headings) == ["서울-day", "day---1", "day---1-1"])
    }
}
