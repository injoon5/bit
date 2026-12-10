#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Pasting in the Mac editor (from a private pasteboard, never the person's own).
@MainActor
@Suite struct PasteTests {
    private func pasteboard(_ string: String) -> NSPasteboard {
        let pb = NSPasteboard(name: .init("bit-test-\(UUID().uuidString)"))
        pb.clearContents()
        pb.setString(string, forType: .string)
        return pb
    }

    /// One pass of the run loop: the undo manager closes the event's group, as after ⌘V.
    private func endEvent() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }

    /// A web address pasted over words links them; the first undo gives back the plain
    /// address, the second the words.
    @Test func addressOverSelectionIsALinkInTwoUndoSteps() throws {
        let e = HeadlessEditor("# T\nread the docs today")
        e.focus()
        let undo = try #require(e.text.undoManager)
        e.select(e.at("the docs"), length: 8)
        #expect(e.text.paste(from: pasteboard("https://example.com/docs ")))
        endEvent()
        #expect(e.string == "# T\nread [the docs](https://example.com/docs) today")
        #expect(e.selection == NSRange(location: e.end("docs)"), length: 0))
        undo.undo()
        #expect(e.string == "# T\nread https://example.com/docs today")
        undo.undo()
        #expect(e.string == "# T\nread the docs today")
        #expect(e.selected == "the docs")
        undo.redo()
        undo.redo()
        #expect(e.string == "# T\nread [the docs](https://example.com/docs) today")
        // With nothing selected, or in code, the address goes in as it is.
        e.select(e.end("today"))
        e.text.paste(from: pasteboard("https://x.dev"))
        #expect(e.string == "# T\nread [the docs](https://example.com/docs) todayhttps://x.dev")
        let code = HeadlessEditor("# T\nrun `make` now")
        code.focus()
        code.select(code.at("make"), length: 2)
        code.text.paste(from: pasteboard("https://x.dev"))
        #expect(code.string == "# T\nrun `https://x.devke` now")
    }

    /// Paste, its undos and redos, typing and Move Line far down a long page leave the lines
    /// being edited where they are on screen.
    @Test func editsAndUndoDontJump() throws {
        let a = AppLikeEditor()
        a.window.makeFirstResponder(a.text)
        a.text.load(PageSwitchTests.long); a.turn(); a.turn(0.6)
        let undo = try #require(a.text.undoManager)
        func at(_ s: String) -> Int { (a.text.string as NSString).range(of: s).location }
        func y(_ s: String) -> CGFloat { a.text.rect(for: NSRange(location: at(s), length: 0))!.minY - a.clipY }
        /// Selects, waits for the idle layout to settle, then runs the steps, checking after each.
        func steady(_ select: NSRange, _ steps: [() -> Void]) {
            a.text.setSelectedRange(select); a.turn(); a.turn(0.6)
            let before = y("Paragraph 150 ")
            for step in steps {
                step(); endEvent(); a.turn()
                #expect(abs(y("Paragraph 150 ") - before) < 1)
            }
        }
        a.scrollTo(y("Paragraph 150 ") - 200); a.turn()
        let words = NSRange(location: at("Paragraph 150 ") + ("Paragraph 150 with " as NSString).length, length: 11)
        steady(words, [{ a.text.paste(from: pasteboard("https://example.com")) }, { undo.undo() }, { undo.undo() },
                       { undo.redo() }, { undo.redo() }])
        #expect(a.text.string.contains("Paragraph 150 with [a few words](https://example.com) in it."))
        steady(NSRange(location: at("Paragraph 151 "), length: 0), [{ a.text.paste(from: pasteboard("pasted words ")) }, { undo.undo() }])
        steady(NSRange(location: at("Paragraph 152 "), length: 0), [{ a.text.insertText("typed ", replacementRange: a.text.selectedRange()) },
                                                                     { undo.undo() }])
        steady(NSRange(location: at("Paragraph 156 ") + 3, length: 0), [{ a.text.moveLines(up: true) }, { undo.undo() }, { undo.redo() }])
    }
}
#endif
