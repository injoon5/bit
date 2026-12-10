import Foundation
import Testing
@testable import BitKit

/// Expand and shrink a selection, move lines, select a line, Smart Home, Make List and
/// Make Table, and the sections a heading folds (ideas 5.1–5.5, 5.8, 5.11).
@Suite struct StructureCommandsTests {

    private struct Page {
        let text: NSString
        let doc: MarkdownDocument
        let rules: SelectionRules
        init(_ s: String) {
            text = s as NSString
            doc = MarkdownDocument(text: text)
            rules = SelectionRules(document: doc, text: text)
        }
        func at(_ needle: String, _ plus: Int = 0) -> Int {
            let r = text.range(of: needle)
            precondition(r.location != NSNotFound, "\(needle) not in the page")
            return r.location + plus
        }
        func end(_ needle: String) -> Int { at(needle) + (needle as NSString).length }
        func sub(_ r: Range<Int>) -> String { text.substring(with: NSRange(location: r.lowerBound, length: r.count)) }
        func steps(from caret: Int) -> [String] {
            EditCommands.selectionSteps(text: text, document: doc, rules: rules, from: caret..<caret).map(sub)
        }
        func apply(_ e: TextEdit) -> String {
            text.replacingCharacters(in: NSRange(location: e.range.lowerBound, length: e.range.count), with: e.replacement)
        }
    }

    // MARK: - Expand and shrink

    /// 5.1: word → span → line text → line → item with children → list → section → body →
    /// page. A span's whole content is never a step of its own: the selection rules take its
    /// marks with it (copying it keeps it bold), and a selection never shows marks, so it looks
    /// the same.
    @Test func expandStepsOutward() {
        let p = Page("# Title\n## Plans\n- one **big word** here\n  - child\n- two\n\nafter\n## Next\nx")
        let steps = p.steps(from: p.at("word", 1))
        #expect(steps == [
            "word",
            "**big word**",
            "one **big word** here",
            "- one **big word** here",
            "- one **big word** here\n  - child",
            "- one **big word** here\n  - child\n- two",
            "## Plans\n- one **big word** here\n  - child\n- two\n\nafter",
            "## Plans\n- one **big word** here\n  - child\n- two\n\nafter\n## Next\nx",
            "# Title\n## Plans\n- one **big word** here\n  - child\n- two\n\nafter\n## Next\nx",
        ])
        // A single-word span: its content goes with its marks (SelectionRules), so one step.
        let q = Page("# T\nsay **word** now")
        #expect(q.steps(from: q.at("word", 2)).prefix(2) == ["**word**", "say **word** now"])
    }

    /// 5.1: code lines go to the code, then the block with its fences; a quote is one block;
    /// a table is a unit (no step inside it).
    @Test func expandOverBlocks() {
        let p = Page("# T\n```swift\nlet a = 1\nlet b = 2\n```\n> one\n> two\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\nend")
        let code = p.steps(from: p.at("a = 1"))
        #expect(code.prefix(4) == ["a", "let a = 1", "let a = 1\nlet b = 2", "```swift\nlet a = 1\nlet b = 2\n```"])
        #expect(p.steps(from: p.at("one")).prefix(3) == ["one", "> one", "> one\n> two"])
        let table = p.at("| a |")
        let fromTable = EditCommands.expandSelection(text: p.text, document: p.doc, rules: p.rules,
                                                     selection: table..<p.end("| 1 | 2 |"))
        #expect(fromTable.map(p.sub)?.hasPrefix("```swift") == true)
    }

    /// 5.1: shrink walks back down the same steps, to where expanding began.
    @Test func shrinkWalksBack() throws {
        let p = Page("# T\npara **bold text** end")
        let origin = p.at("text", 1)..<p.at("text", 1)
        var sel = origin
        var seen: [Range<Int>] = []
        while let next = EditCommands.expandSelection(text: p.text, document: p.doc, rules: p.rules, selection: sel, origin: origin) {
            seen.append(next)
            sel = next
        }
        #expect(p.sub(seen[0]) == "text")
        #expect(sel == 0..<p.text.length)
        for expected in seen.reversed().dropFirst() {
            sel = try #require(EditCommands.shrinkSelection(text: p.text, document: p.doc, rules: p.rules, selection: sel, origin: origin))
            #expect(sel == expected)
        }
        #expect(EditCommands.shrinkSelection(text: p.text, document: p.doc, rules: p.rules, selection: sel, origin: origin) == origin)
    }

    // MARK: - Move lines

    private func move(_ s: String, _ needle: String, length: Int = 0, up: Bool) -> (text: String, selected: String)? {
        let p = Page(s)
        let a = p.at(needle)
        guard let e = EditCommands.moveLines(text: p.text, document: p.doc, selection: a..<(a + length), up: up) else { return nil }
        let out = p.apply(e) as NSString
        return (out as String, out.substring(with: NSRange(location: e.selection.lowerBound, length: e.selection.count)))
    }

    /// 5.2: a line swaps with the next; the caret follows; the title never moves and nothing goes above it.
    @Test func moveLineUpAndDown() throws {
        let r = try #require(move("# T\na\nb\nc", "b", length: 1, up: true))
        #expect(r.text == "# T\nb\na\nc")
        #expect(r.selected == "b")
        #expect(move("# T\na\nb\nc", "b", up: false)?.text == "# T\na\nc\nb")
        #expect(move("# T\na\nb", "a", up: true) == nil)
        #expect(move("# T\na\nb", "b", up: false) == nil)
        #expect(move("# T\na\nb", "T", up: false) == nil)
        // Several lines move together.
        #expect(move("# T\na\nb\nc\nd", "b\nc", length: 3, up: true)?.text == "# T\nb\nc\na\nd")
    }

    /// 5.2: a list item takes its nested items and passes a sibling with its own.
    @Test func moveListItemWithChildren() {
        let s = "# T\n- a\n  - a1\n- b\n  - b1\n- c"
        #expect(move(s, "- b", up: true)?.text == "# T\n- b\n  - b1\n- a\n  - a1\n- c")
        #expect(move(s, "- a\n", up: false)?.text == "# T\n- b\n  - b1\n- a\n  - a1\n- c")
        // A nested item moves among its siblings.
        #expect(move("# T\n- a\n  - x\n  - y\n- b", "- y", up: true)?.text == "# T\n- a\n  - y\n  - x\n- b")
    }

    /// 5.2: a code block, a table and display math move and are passed whole; it never stops at
    /// a code block. Code lines move inside their block.
    @Test func moveBlocksWhole() {
        let code = "# T\nabove\n```\nx\ny\n```\nbelow"
        #expect(move(code, "below", up: true)?.text == "# T\nabove\nbelow\n```\nx\ny\n```")
        #expect(move(code, "above", up: false)?.text == "# T\n```\nx\ny\n```\nabove\nbelow")
        #expect(move(code, "```", up: true)?.text == "# T\n```\nx\ny\n```\nabove\nbelow")
        #expect(move(code, "y", up: true)?.text == "# T\nabove\n```\ny\nx\n```\nbelow")
        #expect(move(code, "x", up: true) == nil)
        let table = "# T\nabove\n| a | b |\n| --- | --- |\n| 1 | 2 |\nbelow"
        #expect(move(table, "below", up: true)?.text == "# T\nabove\nbelow\n| a | b |\n| --- | --- |\n| 1 | 2 |")
        let math = "# T\nabove\n$$\nx^2\n$$\nbelow"
        #expect(move(math, "above", up: false)?.text == "# T\n$$\nx^2\n$$\nabove\nbelow")
    }

    /// 5.2: ordered lists are numbered again in the same edit, and the caret stays on the moved item.
    @Test func moveRenumbers() throws {
        let r = try #require(move("# T\n1. a\n2. b\n3. c", "b", up: true))
        #expect(r.text == "# T\n1. b\n2. a\n3. c")
        #expect(r.selected == "")
        let p = Page("# T\n1. a\n2. b\n3. c")
        let e = try #require(EditCommands.moveLines(text: p.text, document: p.doc, selection: p.at("b")..<p.at("b"), up: true))
        #expect((p.apply(e) as NSString).substring(with: NSRange(location: e.selection.lowerBound, length: 1)) == "b")
        #expect(move("# T\n5. a\n6. b", "a", up: false)?.text == "# T\n5. b\n6. a")
    }

    // MARK: - Select Line, Paragraph, line text

    @Test func selectLineAndParagraph() throws {
        let p = Page("# T\n- [ ] task one\n- [ ] task two\n\npara")
        let caret = p.at("one")..<p.at("one")
        let line = try #require(EditCommands.selectLine(document: p.doc, rules: p.rules, selection: caret))
        #expect(p.sub(line) == "- [ ] task one")
        let again = try #require(EditCommands.selectLine(document: p.doc, rules: p.rules, selection: line))
        #expect(p.sub(again) == "- [ ] task one\n- [ ] task two")
        let para = try #require(EditCommands.selectParagraph(document: p.doc, rules: p.rules, selection: caret))
        #expect(p.sub(para) == "- [ ] task one\n- [ ] task two")
        let text = try #require(EditCommands.lineText(document: p.doc, rules: p.rules, at: p.at("two")))
        #expect(p.sub(text) == "task two")
    }

    // MARK: - Smart Home

    @Test func smartHome() {
        let p = Page("# T\n- [ ] task\n```\n    indented\n```\nplain")
        let task = p.at("task")
        #expect(EditCommands.smartHome(text: p.text, document: p.doc, rules: p.rules, caret: p.end("task")) == task)
        #expect(EditCommands.smartHome(text: p.text, document: p.doc, rules: p.rules, caret: task) == task)
        let code = p.at("indented")
        #expect(EditCommands.smartHome(text: p.text, document: p.doc, rules: p.rules, caret: p.end("indented")) == code)
        #expect(EditCommands.smartHome(text: p.text, document: p.doc, rules: p.rules, caret: code) == p.at("    indented"))
        #expect(EditCommands.smartHome(text: p.text, document: p.doc, rules: p.rules, caret: p.end("plain")) == p.at("plain"))
    }

    // MARK: - Make List / Table

    @Test func makeListKinds() throws {
        let p = Page("# T\none\n## two\n- three\n\n```\ncode\n```")
        let sel = p.at("one")..<p.end("three")
        #expect(p.apply(try #require(EditCommands.makeList(.bullets, text: p.text, document: p.doc, selection: sel)))
                == "# T\n- one\n- two\n- three\n\n```\ncode\n```")
        #expect(p.apply(try #require(EditCommands.makeList(.tasks, text: p.text, document: p.doc, selection: sel)))
                == "# T\n- [ ] one\n- [ ] two\n- [ ] three\n\n```\ncode\n```")
        #expect(p.apply(try #require(EditCommands.makeList(.numbered, text: p.text, document: p.doc, selection: sel)))
                == "# T\n1. one\n2. two\n3. three\n\n```\ncode\n```")
        // Code stays code; a list that is already one changes nothing.
        let q = Page("# T\n- a\n- b")
        #expect(EditCommands.makeList(.bullets, text: q.text, document: q.doc, selection: q.at("a")..<q.end("b")) == nil)
    }

    @Test func makeTableFromLines() throws {
        let tsv = Page("# T\nName\tAge\nAnn\t30\nBo\t4")
        let e = try #require(EditCommands.makeTable(text: tsv.text, document: tsv.doc, selection: tsv.at("Name")..<tsv.end("4")))
        #expect(tsv.apply(e) == "# T\n| Name | Age |\n| --- | --- |\n| Ann | 30 |\n| Bo | 4 |")
        let csv = Page("# T\na, b\n1, 2")
        #expect(csv.apply(try #require(EditCommands.makeTable(text: csv.text, document: csv.doc, selection: csv.at("a")..<csv.end("2"))))
                == "# T\n| a | b |\n| --- | --- |\n| 1 | 2 |")
        let plain = Page("# T\n- apples\n- pears")
        #expect(plain.apply(try #require(EditCommands.makeTable(text: plain.text, document: plain.doc, selection: plain.at("apples")..<plain.end("pears"))))
                == "# T\n| apples |\n| --- |\n| pears |")
    }

    // MARK: - Folding

    @Test func foldSections() {
        let p = Page("# T\n## A\na1\n### A.1\nx\n\n## B\nb\n## Empty\n## C")
        let a = p.doc.lineIndex(containing: p.at("## A"))
        #expect(Folding.sectionLines(p.doc, heading: a) == (a + 1)..<(a + 4))
        let sub = p.doc.lineIndex(containing: p.at("### A.1"))
        #expect(Folding.sectionLines(p.doc, heading: sub) == (sub + 1)..<(sub + 2))
        #expect(Folding.sectionLines(p.doc, heading: p.doc.lineIndex(containing: p.at("## Empty"))) == nil)
        #expect(Folding.sectionLines(p.doc, heading: 0) == nil)
        #expect(Folding.headings(p.doc, p.text).map(\.key) == ["2 A", "3 A.1", "2 B"])
        #expect(Folding.heading(p.doc, containing: p.doc.lineIndex(containing: p.at("x"))) == sub)
        #expect(Folding.heading(p.doc, containing: p.doc.lineIndex(containing: p.at("b"))) == p.doc.lineIndex(containing: p.at("## B")))
    }

    // MARK: - Link to Section

    @Test func linkToSection() {
        let p = Page("# T\nsee ")
        let e = EditCommands.link(text: p.text, selection: p.text.length..<p.text.length, section: true)
        #expect(p.apply(e) == "# T\nsee [[#")
        #expect(SlashCommand.matches("section").first == .section)
    }
}

/// The iPhone formatting bar's trailing group (ideas 2D) and its table buttons.
@Suite struct BarContextTests {
    private func context(_ text: String, _ selected: String, length: Int? = nil) -> BarContext {
        let ns = text as NSString
        let r = ns.range(of: selected)
        let doc = MarkdownDocument(text)
        return EditCommands.barContext(text: ns, document: doc, rules: SelectionRules(document: doc, text: ns),
                                       selection: r.location..<(r.location + (length ?? r.length)))
    }

    @Test func contexts() {
        let text = "# T\nplain words\n- item one\n- item two\nrun `code` here\n```\nfenced\n```\n| a | b |\n| --- | --- |\n| 1 | 2 |\nend"
        #expect(context(text, "words", length: 0) == .text)
        #expect(context(text, "one", length: 0) == .list)
        #expect(context(text, "words") == .selection)
        #expect(context(text, "one\n- item") == .lines)
        #expect(context(text, "ode", length: 0) == .code)
        #expect(context(text, "fenced", length: 0) == .code)
        #expect(context(text, "| a | b |\n| --- | --- |\n| 1 | 2 |") == .table)
    }

    @Test func addRowAndColumn() throws {
        let text = "# T\n| a | b |\n| --- | --- |\n| 1 | 2 |\nend"
        let ns = text as NSString
        let doc = MarkdownDocument(text)
        let rules = SelectionRules(document: doc, text: ns)
        let table = ns.range(of: "| a | b |\n| --- | --- |\n| 1 | 2 |")
        let sel = table.location..<NSMaxRange(table)
        let row = try #require(EditCommands.extendTable(text: ns, document: doc, rules: rules, selection: sel, column: false))
        #expect(row.replacement == "| a | b |\n| --- | --- |\n| 1 | 2 |\n|  |  |")
        #expect(row.selection == sel.lowerBound..<(sel.lowerBound + (row.replacement as NSString).length))
        let col = try #require(EditCommands.extendTable(text: ns, document: doc, rules: rules, selection: sel, column: true))
        #expect(col.replacement == "| a | b |  |\n| --- | --- | --- |\n| 1 | 2 |  |")
        let end = ns.range(of: "end").location
        #expect(EditCommands.extendTable(text: ns, document: doc, rules: rules, selection: end..<end, column: true) == nil)
    }
}
