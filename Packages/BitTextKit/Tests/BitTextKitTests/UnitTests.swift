#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Keys on and next to a component (SPEC S2, S3): Backspace and Delete select first, a selected
/// component goes as one named undo step, typing starts a paragraph below, Return opens.
@MainActor
@Suite struct UnitTests {
    static let image = "![a.png](blob:\(String(repeating: "a", count: 64)))"
    static let table = "| a | b |\n| --- | --- |\n| 1 | 2 |"

    private let back = #selector(NSResponder.deleteBackward(_:))
    private let forward = #selector(NSResponder.deleteForward(_:))

    /// B-03, B-05: Backspace after a table selects it and changes nothing; the next one removes it.
    @Test func backspaceAfterTableSelectsThenDeletes() {
        let text = "# T\nabove\n\(Self.table)\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("after"))
        e.press(back)
        #expect(e.string == text)
        #expect(e.selected == Self.table)
        e.press(back)
        #expect(e.string == "# T\nabove\nafter")
        #expect(e.selection == NSRange(location: e.end("above"), length: 0))
        #expect(e.text.undoManager?.undoActionName == "Delete Table")
        // ⌥⌫ and ⌘⌫ follow the same rule.
        for s in [#selector(NSResponder.deleteWordBackward(_:)), #selector(NSResponder.deleteToBeginningOfLine(_:))] {
            let e = HeadlessEditor(text)
            e.select(e.at("after"))
            e.press(s)
            #expect(e.string == text)
            #expect(e.selected == Self.table)
        }
    }

    /// An empty line after a table goes first, and the table is selected.
    @Test func emptyLineAfterTableDeletes() {
        let e = HeadlessEditor("# T\n\(Self.table)\n\nafter")
        e.select(e.at("\nafter"))
        e.press(back)
        #expect(e.string == "# T\n\(Self.table)\nafter")
        #expect(e.selected == Self.table)
        // On the page's last line too.
        let last = HeadlessEditor("# T\n\(Self.table)\n")
        last.select((last.string as NSString).length)
        last.press(back)
        #expect(last.string == "# T\n\(Self.table)")
        #expect(last.selected == Self.table)
    }

    /// A1-06: Backspace after an image never joins the next line to the image's source.
    @Test func backspaceAfterImageKeepsImageLine() {
        let text = "# T\n\(Self.image)\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("after"))
        e.press(back)
        #expect(e.string == text)
        #expect(e.selected == Self.image)
        e.press(back)
        #expect(e.string == "# T\nafter")
        // "Delete Image" when the blob is known to be one; no blob store in this test.
        #expect(e.text.undoManager?.undoActionName == "Delete Attachment")
    }

    /// A2-07: Backspace after display math never eats the closing fence.
    @Test func backspaceAfterMathKeepsFence() {
        let text = "# T\n$$\nx^2\n$$\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("after"))
        e.press(back)
        #expect(e.string == text)
        #expect(e.selected == "$$\nx^2\n$$")
    }

    /// P-07: a rule is one component: Backspace after it selects, then deletes; Delete before it too.
    @Test func backspaceAfterRuleSelectsThenDeletes() {
        let text = "# T\nabove\n---\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("after"))
        e.press(back)
        #expect(e.string == text)
        #expect(e.selected == "---")
        e.press(back)
        #expect(e.string == "# T\nabove\nafter")
        #expect(e.text.undoManager?.undoActionName == "Delete Divider")
        // Forward delete from the end of the line above.
        let f = HeadlessEditor(text)
        f.select(f.end("above"))
        f.press(forward)
        #expect(f.string == text)
        #expect(f.selected == "---")
        f.press(forward)
        #expect(f.string == "# T\nabove\nafter")
        #expect(f.selection == NSRange(location: f.at("after"), length: 0))
    }

    /// A stray key on a selected component starts a paragraph below it; nothing is replaced.
    @Test func typingOnUnitStartsParagraphBelow() {
        for unit in [Self.table, Self.image, "---", "$$\nx^2\n$$"] {
            let e = HeadlessEditor("# T\nabove\n\(unit)\nafter")
            e.select(e.at(unit), length: (unit as NSString).length)
            #expect(e.selected == unit)
            e.type("x")
            e.type("y")
            #expect(e.string == "# T\nabove\n\(unit)\nxy\nafter", "\(unit.prefix(5))")
        }
        // At the end of the page.
        let e = HeadlessEditor("# T\n---")
        e.press(#selector(NSResponder.moveToEndOfDocument(_:)))
        #expect(e.selected == "---")
        e.type("x")
        #expect(e.string == "# T\n---\nx")
        // Paste replaces, as on any selection.
        let p = HeadlessEditor("# T\n---\nafter")
        p.select(p.at("---"), length: 3)
        p.text.insertText("new", replacementRange: p.text.selectedRange())
        #expect(p.string == "# T\n---\nnew\nafter")
    }

    /// An image's caption belongs to it: typing goes under the caption, and the caption goes with the image.
    @Test func captionStaysWithItsImage() {
        let text = "# T\n\(Self.image)\n*A caption*\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at(Self.image), length: (Self.image as NSString).length)
        e.type("x")
        #expect(e.string == "# T\n\(Self.image)\n*A caption*\nx\nafter")
        e.select(e.at(Self.image), length: (Self.image as NSString).length)
        e.press(back)
        #expect(e.string == "# T\nx\nafter")
        #expect(e.text.undoManager?.undoActionName == "Delete Attachment")
        // One event here, so one undo group: everything comes back, the caption with its image.
        e.text.undoManager?.undo()
        #expect(e.string == text)
    }

    /// The first keystroke of a Korean composition on a selected component composes on the line below.
    @Test func firstJamoOnUnitStartsParagraphBelow() {
        let e = HeadlessEditor("# T\n\(Self.table)\nafter")
        e.select(e.at(Self.table), length: (Self.table as NSString).length)
        e.text.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.text.selectedRange())
        #expect(e.string == "# T\n\(Self.table)\nㅎ\nafter")
        e.text.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.text.markedRange())
        e.text.insertText("한", replacementRange: e.text.markedRange())
        #expect(e.string == "# T\n\(Self.table)\n한\nafter")
        #expect(e.text.tables.count == 1)
    }

    /// Deleting a selected component is one undo step with its name; undo brings it back whole.
    @Test func deleteUnitIsOneNamedUndo() {
        let text = "# T\nabove\n$$\nx^2\n$$\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("$$"), length: 9)
        e.press(forward)
        #expect(e.string == "# T\nabove\nafter")
        #expect(e.text.undoManager?.undoActionName == "Delete Formula")
        e.text.undoManager?.undo()
        #expect(e.string == text)
        #expect(e.text.undoManager?.canUndo == false)
    }

    /// Return on a formula opens its source with the caret inside; Esc selects the formula
    /// again. Return on a rule starts the paragraph below.
    @Test func returnOpensAndEscCloses() {
        let text = "# T\nabove\n$$\nx^2\n$$\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("$$"), length: 9)
        e.press(#selector(NSResponder.insertNewline(_:)))
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.end("x^2"), length: 0))
        e.type("+")
        e.press(#selector(NSResponder.moveLeft(_:)))
        #expect(e.selection == NSRange(location: e.end("x^2"), length: 0))
        e.press(#selector(NSResponder.cancelOperation(_:)))
        #expect(e.selected == "$$\nx^2+\n$$")
        let r = HeadlessEditor("# T\n---\nafter")
        r.select(r.at("---"), length: 3)
        r.press(#selector(NSResponder.insertNewline(_:)))
        #expect(r.string == "# T\n---\n\nafter")
        #expect(r.selection == NSRange(location: r.at("\nafter"), length: 0))
    }
}
#endif
