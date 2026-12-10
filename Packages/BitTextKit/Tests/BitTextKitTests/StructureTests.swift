#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The caret at hidden syntax (ideas 0.2, 6.1), and moving, selecting and folding by
/// structure (5.1–5.5, 5.8) in the Mac editor.
@MainActor
@Suite struct StructureTests {
    private let left = #selector(NSResponder.moveLeft(_:)), right = #selector(NSResponder.moveRight(_:))
    private let up = #selector(NSResponder.moveUp(_:)), down = #selector(NSResponder.moveDown(_:))

    /// A click (or tap) at `point`, the way the mouse puts the caret there.
    private func click(_ e: HeadlessEditor, at point: CGPoint) {
        e.text.checkActsAsMouse = true
        defer { e.text.checkActsAsMouse = false }
        let index = e.text.characterIndexForInsertion(at: point)
        e.text.setSelectedRange(NSRange(location: index, length: 0))
    }

    private func line(_ e: HeadlessEditor, _ offset: Int) -> Int { e.text.document.lineIndex(containing: offset) }

    // MARK: - 0.2 / 6.1 The caret at hidden syntax

    /// A click past the end of a line that ends in hidden `**`, a page link, a date or a
    /// formula puts the caret at the line's end: after the marks, never inside them.
    @Test func clickPastLineEndLandsAfterHiddenSyntax() throws {
        let e = HeadlessEditor("# T\nsome **bold**\nsee [[Some page|p:01JD8Y2K]]\non @2026-12-06\narea $x^2$\nnext")
        e.focus()
        for needle in ["**bold**", "[[Some page|p:01JD8Y2K]]", "@2026-12-06", "$x^2$"] {
            e.select(e.at("next"))
            e.layout()
            let end = e.end(needle)
            let r = try #require(e.text.rect(for: NSRange(location: end, length: 0)))
            click(e, at: CGPoint(x: r.maxX + 80, y: r.midY))
            #expect(e.selection == NSRange(location: end, length: 0), "a click after \(needle)")
            // And right on the last glyph's far half (a formula's is the formula: a click on it edits it).
            if needle.hasPrefix("$") { continue }
            e.select(e.at("next"))
            e.layout()
            let r2 = try #require(e.text.rect(for: NSRange(location: end, length: 0)))
            click(e, at: CGPoint(x: r2.minX - 1, y: r2.midY))
            #expect(e.selection.location == end || e.selection.location <= e.at(needle), "a click at the end of \(needle) went to \(e.selection.location)")
        }
    }

    /// A drag that ends at the start of a line beginning with a narrow letter takes the whole
    /// line: on the letter's near half and in the margin before it.
    @Test func dragToStartOfNarrowLetterLine() throws {
        let e = HeadlessEditor("# T\nil lit ill\nsecond line here\n- il item")
        e.focus()
        for (needle, expected) in [("il lit", e.at("il lit")), ("il item", e.at("il item"))] {
            let start = e.at(needle)
            let a = try #require(e.text.rect(for: NSRange(location: start, length: 0)))
            let b = try #require(e.text.rect(for: NSRange(location: start + 1, length: 0)))
            for x in [a.minX + (b.minX - a.minX) * 0.4, a.minX - 12] {
                let index = e.text.characterIndexForInsertion(at: CGPoint(x: x, y: a.midY))
                let anchor = e.end("here")
                e.text.checkActsAsMouse = true
                e.text.setSelectedRanges([NSValue(range: NSRange(location: min(index, anchor), length: abs(anchor - index)))],
                                         affinity: .downstream, stillSelecting: true)
                e.text.setSelectedRanges([NSValue(range: NSRange(location: min(index, anchor), length: abs(anchor - index)))],
                                         affinity: .downstream, stillSelecting: false)
                e.text.checkActsAsMouse = false
                if needle == "il lit" {
                    #expect(e.selection.location == expected, "a drag to x \(x) began at \(e.selection.location)")
                }
            }
        }
    }

    /// ← and → step over hidden marks at a line's start and end in one press: every press moves
    /// the caret somewhere else on screen, across the line breaks too.
    @Test func arrowsCrossLineEdgesWithHiddenMarks() {
        let e = HeadlessEditor("# T\nab\n**bold** x\ny **bold**\n`code`\nz")
        e.focus()
        let start = e.at("ab"), end = e.end("\nz")
        for (key, from, to) in [(right, start, end), (left, end, start)] {
            e.select(from)
            e.layout()
            var last = (offset: from, line: line(e, from), x: e.caretRect.minX)
            for _ in 0..<60 where e.selection.location != to {
                e.press(key)
                e.layout()
                let now = (offset: e.selection.location, line: line(e, e.selection.location), x: e.caretRect.minX)
                #expect(now.offset != last.offset, "a dead press at \(last.offset)")
                #expect(now.line != last.line || abs(now.x - last.x) > 0.5, "the press from \(last.offset) to \(now.offset) did not move the caret")
                last = now
            }
            #expect(e.selection.location == to)
        }
    }

    /// ↑ and ↓ pass lines with page links, dates and formulas one line per press: a chip never
    /// holds the caret.
    @Test func upDownPassChips() {
        let e = HeadlessEditor("# T\nabcdefghijklmnopqrstuvwxyz\nsee [[Some page|p:01JD8Y2K]] and @2026-12-06 x\nabcdefghijklmnopqrstuvwxyz\nhere $x^2$ and $y$ z\nabcdefghijklmnopqrstuvwxyz\nend")
        e.focus()
        for column in [2, 6, 10, 16, 22] {
            let first = e.at("abcdef") + column
            e.select(first)
            e.layout()
            let top = line(e, first)
            for k in 1...5 {
                e.press(down)
                e.layout()
                #expect(line(e, e.selection.location) == top + k, "column \(column), press \(k): line \(line(e, e.selection.location))")
            }
            for k in 1...5 {
                e.press(up)
                e.layout()
                #expect(line(e, e.selection.location) == top + 5 - k, "column \(column), up \(k)")
            }
        }
    }

    /// A span's marks showing never move the rows above the caret's row, nor the text before
    /// the caret on its row, when the row has room for them.
    @Test func revealKeepsTheCaretRow() throws {
        let long = String(repeating: "word ", count: 30)
        let e = HeadlessEditor("# T\n\(long)a **bold** b \(long)\nnext")
        e.focus()
        e.select(e.at("next"))
        e.layout()
        let before = try #require(e.text.rect(for: NSRange(location: e.at("a **bold"), length: 0)))
        let startY = try #require(e.text.rect(for: NSRange(location: e.at("word"), length: 0))).minY
        e.select(e.at("bold", 2))
        e.layout()
        let after = try #require(e.text.rect(for: NSRange(location: e.at("a **bold"), length: 0)))
        #expect(abs(after.minY - before.minY) < 0.5)
        #expect(abs(after.minX - before.minX) < 0.5)
        #expect(abs(try #require(e.text.rect(for: NSRange(location: e.at("word"), length: 0))).minY - startY) < 0.5)
        #expect(abs(e.caretRect.minY - before.minY) < 0.5, "the caret's row moved")
    }

    // MARK: - 5.1 Expand and shrink

    @Test func expandAndShrinkInTheView() {
        let e = HeadlessEditor("# T\n## Plans\n- one **big word** here\n- two\nafter")
        e.focus()
        e.select(e.at("word", 1))
        var seen: [String] = []
        while e.text.expandSelection() { seen.append(e.selected) }
        #expect(seen.first == "word")
        #expect(seen.contains("- one **big word** here\n- two"))
        #expect(e.selection == NSRange(location: 0, length: (e.string as NSString).length))
        for expected in seen.reversed().dropFirst() {
            #expect(e.text.shrinkSelection())
            #expect(e.selected == expected)
        }
        #expect(e.text.shrinkSelection())
        #expect(e.selection == NSRange(location: e.at("word", 1), length: 0))
        #expect(!e.text.shrinkSelection())
    }

    // MARK: - 5.2 Move line

    @Test func moveLineIsOneUndoStep() {
        let text = "# T\n1. a\n2. b\n3. c"
        let e = HeadlessEditor(text)
        e.focus()
        e.select(e.at("c"))
        #expect(e.text.moveLines(up: true))
        #expect(e.string == "# T\n1. a\n2. c\n3. b")
        #expect(e.selection == NSRange(location: e.at("c"), length: 0))
        // The move and the numbers it fixed are one step.
        e.text.undoManager?.undo()
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.at("c"), length: 0))
        e.select(e.at("a"))
        #expect(!e.text.moveLines(up: true))
        #expect(e.text.moveLines(up: false))
        #expect(e.string == "# T\n1. b\n2. a\n3. c")
    }

    // MARK: - 5.3, 5.4, 5.5

    @Test func selectLineTripleClickAndSmartHome() {
        let e = HeadlessEditor("# T\n- [ ] task one\n- [ ] task two\n```\n    indented\n```")
        e.focus()
        e.select(e.at("one"))
        e.text.selectLine(nil)
        #expect(e.selected == "- [ ] task one")
        e.text.selectLine(nil)
        #expect(e.selected == "- [ ] task one\n- [ ] task two")
        let triple = e.text.selectionRange(forProposedRange: NSRange(location: e.at("two"), length: 0), granularity: .selectByParagraph)
        #expect((e.string as NSString).substring(with: triple) == "task two")
        e.select(e.end("indented"))
        e.press(#selector(NSResponder.moveToLeftEndOfLine(_:)))
        #expect(e.selection.location == e.at("indented"))
        e.press(#selector(NSResponder.moveToLeftEndOfLine(_:)))
        #expect(e.selection.location == e.at("    indented"))
        e.select(e.end("task one"))
        e.press(#selector(NSResponder.moveToLeftEndOfLine(_:)))
        #expect(e.selection.location == e.at("task one"))
    }

    // MARK: - 5.8 Folding

    private func height(_ e: HeadlessEditor) -> CGFloat {
        _ = e.text.finishLayout(before: NSRange(location: (e.string as NSString).length, length: 0))
        return e.text.textLayoutManager?.usageBoundsForTextContainer.height ?? 0
    }

    @Test func foldHidesTheSectionAndNeverTheText() throws {
        let body = (1...30).map { "line \($0)" }.joined(separator: "\n")
        let text = "# T\n## A\n\(body)\n## B\nafter"
        let e = HeadlessEditor(text)
        e.focus()
        e.select(e.at("line 3"))
        let full = height(e)
        e.text.fold(true, all: false)
        #expect(e.string == text)
        // The caret was in the section: it waits at the end of the heading.
        #expect(e.selection == NSRange(location: e.end("## A"), length: 0))
        e.layout()
        let folded = height(e)
        #expect(folded < full - 300, "folded \(folded) of \(full)")
        #expect(e.text.fragmentFrame(at: e.at("line 3")) == nil || e.text.fragmentFrame(at: e.at("line 3"))?.height == 0)
        // Down from the heading goes past the fold.
        e.press(down)
        #expect(line(e, e.selection.location) == line(e, e.at("## B")))
        // An edit above moves the fold with its heading.
        e.select(e.end("# T"))
        e.type("itle")
        #expect(e.text.engine.folds.headings == [e.at("## A")])
        // The caret going in unfolds it, and the height comes back.
        e.select(e.at("line 7"))
        #expect(e.text.engine.folds.headings.isEmpty)
        e.layout()
        #expect(abs(height(e) - full) < 1)
    }

    @Test func foldAllAndKeepPerPage() {
        let key = "test-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "bit.folds." + key) }
        let text = "# T\n## A\na\n### A1\nb\n## B\nc"
        let e = HeadlessEditor(text)
        e.text.load(text, foldKey: key)
        e.focus()
        e.select(e.at("c"))
        e.text.fold(true, all: true)
        #expect(e.text.engine.folds.headings == [e.at("## A"), e.at("### A1"), e.at("## B")])
        #expect(UserDefaults.standard.stringArray(forKey: "bit.folds." + key) == ["2 A", "3 A1", "2 B"])
        e.text.fold(false, all: true)
        #expect(e.text.engine.folds.headings.isEmpty)
        e.select(e.at("b"))
        e.text.fold(true, all: false)
        #expect(UserDefaults.standard.stringArray(forKey: "bit.folds." + key) == ["3 A1"])
        // Another page, then this one again: its fold is back.
        e.text.load("# Other\n## A\nx")
        #expect(e.text.engine.folds.headings.isEmpty)
        e.text.load(text, foldKey: key)
        #expect(e.text.engine.folds.headings == [e.at("### A1")])
        // Find selecting a match in a fold unfolds it.
        e.text.setSelectedRange(NSRange(location: e.at("b"), length: 1))
        #expect(e.text.engine.folds.headings.isEmpty)
    }

    /// The chevron and the "…" are drawn where nothing else is.
    @Test func foldMarksDoNotOverlap() {
        let e = HeadlessEditor("# T\n## A heading\nbody\n### Sub\nmore")
        e.focus()
        e.select(e.at("body"))
        e.text.fold(true, all: true)
        e.text.engine.foldHover = e.at("### Sub")
        e.text.updateFoldMarks()
        e.layout()
        let report = e.text.checkDecorations(revealing: false)
        #expect(report.kinds["fold chevron", default: 0] >= 1)
        #expect(report.kinds["fold dots", default: 0] >= 1)
        #expect(report.failures.isEmpty, "\(report.failures)")
    }
}
#endif
