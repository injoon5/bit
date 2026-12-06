#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The caret and components (SPEC S1, S2, S5, S6): driven through the real key bindings.
@MainActor
@Suite struct SelectionTests {
    static let page = """
        # Title
        para one is here
        ![a.png](blob:\(String(repeating: "a", count: 64)))
        after image is here
        $$
        x^2
        $$
        after math
        ---
        after rule
        | a | b |
        | --- | --- |
        last line
        """

    /// S12: the list of subpages under the text is not text. Down from the last line stops
    /// at the end of the text, and Shift-Down and Select All take nothing beyond it.
    @Test func downFromLastLineStopsAtTextEnd() {
        let text = "# T\nfirst\n- item\nlast line"
        let e = HeadlessEditor(text)
        e.focus()
        let end = (text as NSString).length
        e.select(e.at("last", 2))
        e.press(#selector(NSResponder.moveDown(_:)))
        #expect(e.selection == NSRange(location: end, length: 0))
        e.press(#selector(NSResponder.moveDown(_:)), times: 2)
        e.press(#selector(NSResponder.moveRight(_:)))
        #expect(e.selection == NSRange(location: end, length: 0))
        e.select(e.at("item"))
        e.press(#selector(NSResponder.moveDownAndModifySelection(_:)), times: 3)
        #expect(e.selection == NSRange(location: e.at("item"), length: end - e.at("item")))
        e.press(#selector(NSResponder.selectAll(_:)))
        #expect(e.selection == NSRange(location: 0, length: end))
        #expect(e.string == text)
    }

    /// One press selects a component, the next leaves on the far side (B-06, A1-11, A2-05).
    @Test func oneArrowPressCrossesAComponent() {
        let e = HeadlessEditor(Self.page)
        e.select(e.end("para one is here"))
        e.press(#selector(NSResponder.moveRight(_:)))
        #expect(e.selected.hasPrefix("![a.png]") && e.selected.hasSuffix(")"))
        e.press(#selector(NSResponder.moveRight(_:)))
        #expect(e.selection == NSRange(location: e.at("after image"), length: 0))
        e.press(#selector(NSResponder.moveLeft(_:)))
        #expect(e.selected.hasPrefix("![a.png]"))
        e.press(#selector(NSResponder.moveLeft(_:)))
        #expect(e.selection == NSRange(location: e.end("para one is here"), length: 0))
        // Down the page: every block is one stop, the text lines in between are reached.
        var seen: [String] = []
        for _ in 0..<12 {
            e.press(#selector(NSResponder.moveDown(_:)))
            seen.append(e.selection.length > 0 ? String(e.selected.prefix(3)) : "caret")
        }
        #expect(seen.prefix(8) == ["![a", "caret", "$$\n", "caret", "---", "caret", "| a", "caret"])
        // And back up.
        seen = []
        for _ in 0..<8 {
            e.press(#selector(NSResponder.moveUp(_:)))
            seen.append(e.selection.length > 0 ? String(e.selected.prefix(3)) : "caret")
        }
        #expect(seen == ["| a", "caret", "---", "caret", "$$\n", "caret", "![a", "caret"])
    }

    /// Shift-arrow takes a component whole, in one press (B-02).
    @Test func shiftArrowTakesAComponentWhole() {
        let e = HeadlessEditor(Self.page)
        e.select(e.at("after image"))
        e.press(#selector(NSResponder.moveLeftAndModifySelection(_:)))
        #expect(e.selected.hasPrefix("![a.png]") && e.selected.hasSuffix(")\n"))
        e.select(e.at("after math", 3))
        e.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(e.selected.hasPrefix("$$\nx^2\n$$\naft"))
        e.select(e.at("para one", 4))
        e.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.selected.hasPrefix(" one is here\n![a.png]") && e.selected.hasSuffix(")"))
    }

    /// Up and Down keep their column across a component (A2-05).
    @Test func columnKeptAcrossAComponent() {
        let e = HeadlessEditor(Self.page)
        e.select(e.at("para one", 6))
        let x = e.caretRect.minX
        e.press(#selector(NSResponder.moveDown(_:)), times: 2)
        #expect(e.selection.length == 0)
        #expect(e.selection.location > e.at("after image") && e.selection.location < e.end("after image is here"))
        #expect(abs(e.caretRect.minX - x) < 6)
        e.press(#selector(NSResponder.moveUp(_:)), times: 2)
        #expect(abs(e.caretRect.minX - x) < 6)
        #expect(e.selection.location > e.at("para one") && e.selection.location < e.end("para one is here"))
    }

    /// Navigation never edits (B-08): arrows, Home, End and ⌘↓ over a page that ends in a table.
    @Test func arrowKeysNeverChangeText() {
        let text = "# Title\ntext\n| a | b |\n| --- | --- |\n| 1 | 2 |"
        let e = HeadlessEditor(text)
        e.select(e.end("text"))
        for s in [#selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveRight(_:)),
                  #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveToEndOfLine(_:)),
                  #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveToBeginningOfDocument(_:))] {
            e.press(s)
            #expect(e.string == text)
        }
        #expect(e.text.undoManager?.canUndo != true)
        // The last component stays selected when there is nothing below it.
        e.press(#selector(NSResponder.moveToEndOfDocument(_:)))
        #expect(e.selected.hasPrefix("| a | b |"))
        e.press(#selector(NSResponder.moveDown(_:)))
        #expect(e.selected.hasPrefix("| a | b |"))
    }

    /// O-02: Home, ⌘←, ⌃A, Up, Down and Left never put the caret before a marker; typing keeps the line a task.
    @Test func homeNeverLandsBeforeMarker() {
        let text = "# Title\nplain\n- [ ] task item\n- bullet\n> quote\n1. one\n## Head"
        for (line, marker) in [("- [ ] task item", 6), ("- bullet", 2), ("> quote", 2), ("1. one", 3), ("## Head", 3)] {
            let e = HeadlessEditor(text)
            let cs = e.at(line) + marker
            for s in [#selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToLeftEndOfLine(_:)),
                      #selector(NSResponder.moveToBeginningOfParagraph(_:))] {
                e.select(cs + 2)
                e.press(s)
                #expect(e.selection == NSRange(location: cs, length: 0), "\(line) \(s)")
                e.press(s)
                #expect(e.selection == NSRange(location: cs, length: 0), "\(line) \(s) twice")
            }
            // Left from the content start: the end of the line above. Right from there: back.
            e.press(#selector(NSResponder.moveLeft(_:)))
            #expect(e.selection == NSRange(location: e.at(line) - 1, length: 0), "\(line) left")
            e.press(#selector(NSResponder.moveRight(_:)))
            #expect(e.selection == NSRange(location: cs, length: 0), "\(line) right")
            e.type("X")
            #expect(e.string.contains(String(line.prefix(marker)) + "X"), "\(line) typing")
        }
        // Up and Down along the left edge never land in a marker.
        let e = HeadlessEditor(text)
        e.select(e.at("plain"))
        for _ in 0..<5 {
            e.press(#selector(NSResponder.moveDown(_:)))
            #expect(e.selection.location >= e.text.engine.selectionRules.contentStart(ofLineAt: e.selection.location))
        }
    }

    /// S9: while the mouse or a finger drags, no mark shows or hides and no line changes
    /// height; the styles flush once when it lifts.
    @Test func noRevealDuringSelectionGesture() {
        let e = HeadlessEditor("# Title\nsome **bold** word\n$$\nx^2\n$$\nlast")
        e.focus()
        e.select(e.at("last"))
        e.layout()
        func hidden(_ offset: Int) -> Bool {
            ((e.text.textStorage?.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)?.pointSize ?? 99) < 1
        }
        let star = e.at("**bold"), inside = e.at("bold", 2)
        let lineY = e.text.lineFrame(at: e.at("last"))?.minY
        #expect(hidden(star))
        // Mouse down and drag (`stillSelecting`): the caret moves, the marks stay hidden.
        e.text.setSelectedRanges([NSValue(range: NSRange(location: inside, length: 0))], affinity: .downstream, stillSelecting: true)
        #expect(hidden(star))
        e.text.setSelectedRanges([NSValue(range: NSRange(location: inside, length: 0))], affinity: .downstream, stillSelecting: false)
        #expect(!hidden(star))
        // A finger's drag (the iPhone's floating cursor and loupe): the engine keeps what it showed.
        e.select(e.at("last"))
        #expect(hidden(star))
        e.text.engine.revealFrozen = true
        e.select(inside)
        #expect(hidden(star))
        e.select(e.at("some", 2))
        e.layout()
        #expect(e.text.lineFrame(at: e.at("last"))?.minY == lineY)
        e.select(inside)
        e.text.engine.revealFrozen = false
        e.text.flushStyles()
        #expect(!hidden(star))
        // Leaving again hides them: the freeze left nothing behind.
        e.select(e.at("last"))
        #expect(hidden(star))
    }

    /// Typing a block's own source keeps the caret in it as text; leaving it makes it a component.
    @Test func typingABlocksSourceStaysText() {
        let e = HeadlessEditor("# Title\ntext\n")
        e.select((e.string as NSString).length)
        e.type("-"); e.type("-"); e.type("-")
        #expect(e.selection == NSRange(location: (e.string as NSString).length, length: 0))
        e.type("\n")
        e.type("after")
        #expect(e.string == "# Title\ntext\n---\nafter")
        e.press(#selector(NSResponder.moveUp(_:)))
        #expect(e.selected == "---")
    }
}
#endif
