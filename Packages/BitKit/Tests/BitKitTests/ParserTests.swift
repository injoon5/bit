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
        var rng = SeededRandom(seed: 42)
        let snippets = ["**", "*", "_", "`", "```", "\n", "\n```\n", "# ", "- [ ] ", "> ", "[[", "]]", "|p:x",
                        "@2026-11-29", "#tag", "한글", "word ", " ", "1. ", "\n\n", "~~~"]
        var text = Array(SampleDocuments.editorSample.utf16)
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

/// SplitMix64, so the fuzz test is reproducible.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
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
        #expect(SlashCommand.matches("표", includeImage: true).first == .table)
        #expect(SlashCommand.matches("todo", includeImage: true).first == .task)
    }
}
