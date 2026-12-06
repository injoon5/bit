#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Typing attributes and the smaller editing rules (SPEC S8, S11).
@MainActor
@Suite struct TypingTests {
    private func font(_ e: HeadlessEditor, _ offset: Int) -> NSFont? {
        e.text.textStorage?.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
    }

    /// P-11: undoing a format command brings back the selection it was made on; redo and a
    /// second undo do the same.
    @Test func undoOfFormatRestoresSelection() throws {
        let text = "# T\nsome word here"
        let e = HeadlessEditor(text)
        e.focus()
        let undo = try #require(e.text.undoManager)
        let word = NSRange(location: e.at("word"), length: 4)
        e.select(word.location, length: word.length)
        e.text.formatBold(nil)
        #expect(e.string == "# T\nsome **word** here")
        undo.undo()
        #expect(e.string == text)
        #expect(e.selection == word)
        undo.redo()
        #expect(e.string == "# T\nsome **word** here")
        undo.undo()
        #expect(e.string == text)
        #expect(e.selection == word)
    }

    /// P-12: a Tab that changes nothing registers no undo step.
    @Test func noOpTabRegistersNoUndo() throws {
        let text = "# T\n- one\n  - two"
        let e = HeadlessEditor(text)
        e.focus()
        let undo = try #require(e.text.undoManager)
        e.select(e.end("- one"))
        e.press(#selector(NSResponder.insertTab(_:)))             // the first item has nothing to go under
        e.select(e.end("- two"))
        e.press(#selector(NSResponder.insertTab(_:)))             // already one level deeper
        e.select(e.end("- one"))
        e.press(#selector(NSResponder.insertBacktab(_:)))         // already at the left edge
        #expect(e.string == text)
        #expect(!undo.canUndo)
    }

    /// P-12: indent and outdent are named in the Edit menu.
    @Test func indentUndoIsNamed() throws {
        let e = HeadlessEditor("# T\n- one\n- two")
        e.focus()
        let undo = try #require(e.text.undoManager)
        e.select(e.end("- two"))
        e.press(#selector(NSResponder.insertTab(_:)))
        #expect(e.string == "# T\n- one\n  - two")
        #expect(undo.undoActionName == "Indent")
        e.press(#selector(NSResponder.insertBacktab(_:)))
        #expect(e.string == "# T\n- one\n- two")
        #expect(undo.undoActionName == "Outdent")
    }

    /// P-13, P-14, P-15 through the Return key.
    @Test func returnFollowsTheBlock() {
        var e = HeadlessEditor("# T\n1. a\n2. b\n3. c")
        e.select(e.end("1. a"))
        e.press(#selector(NSResponder.insertNewline(_:)))
        #expect(e.string == "# T\n1. a\n2. \n3. b\n4. c")
        e = HeadlessEditor("# T\ntext\n## Head")
        e.select(e.at("Head"))
        e.press(#selector(NSResponder.insertNewline(_:)))
        #expect(e.string == "# T\ntext\n\n## Head")
        #expect(e.selection.location == e.at("Head"))
        e = HeadlessEditor("# T\n```\n    call()\n```")
        e.select(e.end("call()"))
        e.press(#selector(NSResponder.insertNewline(_:)))
        e.type("x")
        #expect(e.string == "# T\n```\n    call()\n    x\n```")
    }

    /// P-17: code and LaTeX are where autocorrection, capitalisation and spell checking stay out.
    @Test func traitsOffInsideCode() {
        let e = HeadlessEditor("# T\ntext `span` and $x^2$ end\n```\nlet teh = 1\n```\n$$\n\\frac{a}{b}\n$$\nafter")
        for (needle, code) in [("text", false), ("spa", true), ("x^", true), (" end", false), ("let teh", true), ("\\frac", true), ("after", false)] {
            #expect(e.text.isCodeContext(at: e.end(needle)) == code, "\(needle)")
        }
        // The edges of a span are outside it.
        #expect(!e.text.isCodeContext(at: e.at("`span")))
        #expect(!e.text.isCodeContext(at: e.end("span`")))
    }

    /// P-16: Korean typed over a selection is drawn in the style of where it goes, not of
    /// where the caret last was (the title's 32 pt bold).
    @Test func markedTextOverSelectionUsesLocalStyle() throws {
        let e = HeadlessEditor("# Title\nbody word here")
        e.focus()
        e.select(e.at("Title", 2))
        let body = try #require(font(e, e.at("here")))
        let title = try #require(font(e, e.at("Title")))
        #expect(title.pointSize > body.pointSize + 4)
        e.select(e.at("word"), length: 4)
        #expect((e.text.typingAttributes[.font] as? NSFont)?.pointSize == body.pointSize)
        e.text.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.selection)
        let marked = try #require(font(e, e.at("ㅎ")))
        #expect(marked.pointSize == body.pointSize)
        e.text.insertText("한", replacementRange: e.text.markedRange())
        #expect(e.string == "# Title\nbody 한 here")
        #expect(font(e, e.at("한"))?.pointSize == body.pointSize)
        // The text itself is untouched by selecting.
        e.select(e.at("Title"), length: 5)
        #expect(font(e, e.at("Title"))?.pointSize == title.pointSize)
        #expect(font(e, e.at("here"))?.pointSize == body.pointSize)
    }
}
#endif
