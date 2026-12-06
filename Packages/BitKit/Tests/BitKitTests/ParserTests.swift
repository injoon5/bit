import Foundation
import Testing
@testable import BitKit

@Suite struct ParserTests {

    private func text(_ s: String, _ r: Range<Int>) -> String {
        String(decoding: Array(s.utf16)[r], as: UTF16.self)
    }

    @Test func blocksAndTitleRule() {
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
    }

    /// `> >` is a quote in a quote: every `>` belongs to the marker (none shows as text) and the line knows its depth.
    @Test func nestedQuotesHaveADepth() {
        let doc = MarkdownDocument("T\n> one\n> > two\n>> two again\n>>>three\nplain")
        let lines = doc.lines.map(\.style)
        #expect(lines.map(\.quoteDepth) == [0, 1, 2, 2, 3, 0])
        #expect(lines.map(\.contentStart) == [0, 2, 4, 3, 3, 0])
        #expect(lines[2].markers.first?.range == 0..<4)
        #expect(lines[2].markers.first?.kind == .quote)
    }

    /// `[text](https://…)`, `==highlight==` and `~~strike~~` are runs with hidden markers, so the
    /// editor shows them as print and share pages do; what is inside them is still parsed.
    @Test func webLinksHighlightsAndStrikes() {
        let s = "See [the **docs**](https://example.com/a?b=1), ==marked *well*== and ~~gone~~; not [this](mailto:a@b.c), [^1] or a == b == c."
        let line = MarkdownDocument(s).lines[0].style
        func runs(_ style: InlineStyle) -> [String] { line.runs.filter { $0.style.contains(style) }.map { text(s, $0.range) } }
        #expect(runs(.url) == ["the ", "**docs**"])
        #expect(line.runs.filter { $0.style.contains(.url) }.allSatisfy { $0.payload == "https://example.com/a?b=1" })
        #expect(runs(.strong) == ["**docs**"])
        #expect(runs(.highlight).joined() == "==marked *well*==")
        #expect(runs(.strike) == ["~~gone~~"])
        // The markers that hide: `[`, `](url)`, the `==` and `~~` pairs (and the emphasis inside).
        let hidden = Set(line.markers.map { text(s, $0.range) })
        #expect(hidden.isSuperset(of: ["[", "](https://example.com/a?b=1)", "==", "~~"]))
        // A mailto link, a footnote and spaced `==` stay text.
        #expect(!line.runs.contains { text(s, $0.range).contains("this") && $0.style.contains(.url) })
        #expect(!hidden.contains("](mailto:a@b.c)"))
        #expect(line.markers.filter { text(s, $0.range) == "==" }.count == 2)
        // What a reader sees: the markers gone.
        let visible = line.visiblePieces(Array(s.utf16)).map { piece -> String in
            switch piece { case .text(let t): t; case .run(let t, _): t }
        }.joined()
        #expect(visible == "See the docs, marked well and gone; not [this](mailto:a@b.c), [^1] or a == b == c.")
    }

    /// bit has no callouts: `> [!tip] Title` is a quote whose text is `[!tip] Title`, on every surface.
    @Test func calloutSyntaxStaysPlainTextInAQuote() {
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
        // ** reveals when the caret touches the span's edge.
        let bold = try #require(line.markers.first { text(s, $0.range) == "**" })
        let after = bold.revealRange!.upperBound
        #expect(bold.isRevealed(by: after..<after))
        #expect(!bold.isRevealed(by: (after + 1)..<(after + 1)))
    }

    @Test func emphasisEdgeCases() {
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
    /// `/` opens slash commands only at a line start or after a space, and a
    /// command rewrites the line as plain markdown.
    @Test func slashCommandsEditTheLine() throws {
        func run(_ text: String, _ command: SlashCommand) throws -> String {
            let ns = text as NSString
            let doc = MarkdownDocument(text)
            let trigger = try #require(EditCommands.completionTrigger(text: ns, document: doc, caret: ns.length))
            guard case .slash = trigger else { Testing.Issue.record("not a slash trigger: \(trigger)"); return text }
            let edit = try #require(EditCommands.slash(command, text: ns, document: doc, trigger: trigger.range))
            return ns.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement)
        }
        #expect(try run("# T\n/ta", .table) == "# T\n| Column | Column |\n| --- | --- |\n|  |  |")
        #expect(try run("# T\nBuy milk /task", .task) == "# T\n- [ ] Buy milk")
        #expect(try run("# T\n- /h", .heading) == "# T\n## ")
        #expect(try run("# T\nE = mc /math", .math) == "# T\nE = mc\n$$\n\n$$")
        #expect(try run("# T\n오늘 /날짜", .date) == "# T\n오늘 @")
        for text in ["# T\nand/or", "# T\nhttps://x", "# T\n`a /b`", "# T\n/two words"] {
            let ns = text as NSString
            let t = EditCommands.completionTrigger(text: ns, document: MarkdownDocument(text), caret: ns.length)
            if case .slash = t { Testing.Issue.record("\(text) opened slash commands") }
        }
        #expect(SlashCommand.matches("표").first == .table)
        #expect(SlashCommand.matches("todo").first == .task)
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
