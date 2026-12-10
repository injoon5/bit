#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// `=` results in the Mac editor (3.10): shown after the caret, not in the text; Tab or → puts
/// them in as one undo step; Return stays a newline; two dismissals mute a line.
@MainActor
@Suite struct MathGhostTests {
    private func endEvent() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

    @Test func showsAfterTheCaretAndTabAcceptsIt() throws {
        let e = HeadlessEditor("# T\n")
        e.focus()
        e.select((e.string as NSString).length)
        let undo = try #require(e.text.undoManager)
        endEvent()
        e.type("12 * 3")
        endEvent()
        #expect(e.text.mathGhost.shown == nil)
        e.type(" =")
        #expect(e.text.mathGhost.shown?.insertion == " 36")
        #expect(e.string == "# T\n12 * 3 =")                 // never in the text
        let label = e.text.mathGhost.label
        #expect(!label.isHidden && label.superview === e.text)
        // After the caret, on its line.
        #expect(abs(label.frame.minX - e.caretRect.minX) < 1)
        #expect(label.frame.minY < e.caretRect.maxY && label.frame.maxY > e.caretRect.minY)
        endEvent()
        e.press(#selector(NSResponder.insertTab(_:)))
        #expect(e.string == "# T\n12 * 3 = 36")
        #expect(e.selection.location == (e.string as NSString).length)
        #expect(e.text.mathGhost.shown == nil && label.isHidden)
        endEvent()
        undo.undo()
        #expect(e.string == "# T\n12 * 3 =")
    }

    @Test func rightArrowAcceptsAndReturnStaysANewline() {
        let e = HeadlessEditor("# T\n- 5 mi in km")
        e.focus()
        e.select((e.string as NSString).length)
        e.type(" = ")
        #expect(e.text.mathGhost.shown?.insertion == "8.05 km")
        e.press(#selector(NSResponder.moveRight(_:)))
        #expect(e.string == "# T\n- 5 mi in km = 8.05 km")
        e.type(" + 2 =")
        // Words on the line now: nothing to offer.
        #expect(e.text.mathGhost.shown == nil)
        let f = HeadlessEditor("# T\n2 + 2")
        f.focus()
        f.select((f.string as NSString).length)
        f.type(" =")
        #expect(f.text.mathGhost.shown != nil)
        f.press(#selector(NSResponder.insertNewline(_:)))
        #expect(f.string == "# T\n2 + 2 =\n")
        #expect(f.text.mathGhost.shown == nil)
    }

    @Test func twoDismissalsMuteTheLine() {
        let e = HeadlessEditor("# T\n7 * 6")
        e.focus()
        let end = (e.string as NSString).length
        e.select(end)
        e.type(" =")
        #expect(e.text.mathGhost.shown?.result == "42")
        // Moving away is one; typing something else is two.
        e.select(4)
        #expect(e.text.mathGhost.shown == nil)
        e.select(end + 2)
        #expect(e.text.mathGhost.shown?.result == "42")
        e.type("x")
        #expect(e.text.mathGhost.shown == nil)
        e.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(e.string == "# T\n7 * 6 =")
        #expect(e.text.mathGhost.shown == nil)
        // Another sum still shows.
        e.type("\n3 * 3 =")
        #expect(e.text.mathGhost.shown?.result == "9")
    }

    @Test func neverWhileComposingOrInCode() {
        let e = HeadlessEditor("# T\n```\n1 + 1\n```")
        e.focus()
        e.select(e.end("1 + 1"))
        e.type(" =")
        #expect(e.text.mathGhost.shown == nil)
        let k = HeadlessEditor("# T\n3 + 4 =")
        k.focus()
        k.select((k.string as NSString).length)
        #expect(k.text.mathGhost.shown?.result == "7")
        k.text.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(k.text.mathGhost.shown == nil && k.text.mathGhost.label.isHidden)
        k.press(#selector(NSResponder.insertTab(_:)))
        #expect(!k.string.contains("7"))
    }
}
#endif
