#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Block markers (SPEC S6): never a caret stop, never raw on the iPhone.
@MainActor
@Suite struct MarkerTests {
    private func hidden(_ e: HeadlessEditor, _ offset: Int) -> Bool {
        ((e.text.textStorage?.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)?.pointSize ?? 99) < 1
    }

    /// B-15, P-19: with the iPhone's theme (no margin to hang them in) a heading's hashes and
    /// the title's never show, wherever the caret is; the line does not move sideways.
    @Test func headingMarkerNeverShowsOnPhone() {
        let e = HeadlessEditor("# Title\ntext\n## Heading\nmore", theme: .iPhone)
        e.focus()
        e.select(e.at("text"))
        e.layout()
        let titleX = e.text.rect(for: NSRange(location: e.at("Title"), length: 0))?.minX
        let headX = e.text.rect(for: NSRange(location: e.at("Heading"), length: 0))?.minX
        for caret in [e.at("Title"), e.at("Title", 3), e.end("Title"), e.at("Heading"), e.end("Heading")] {
            e.select(caret)
            e.layout()
            #expect(hidden(e, 0) && hidden(e, e.at("## Heading")), "caret at \(caret)")
            #expect(e.text.rect(for: NSRange(location: e.at("Title"), length: 0))?.minX == titleX)
            #expect(e.text.rect(for: NSRange(location: e.at("Heading"), length: 0))?.minX == headX)
        }
    }

    /// O-02: Home then typing keeps a task a task (the text goes after the marker).
    @Test func typingAtHomeKeepsTheTask() {
        let e = HeadlessEditor("# T\n- [ ] buy milk\n- [x] done")
        e.select(e.at("milk"))
        e.press(#selector(NSResponder.moveToBeginningOfLine(_:)))
        e.type("X")
        #expect(e.string == "# T\n- [ ] Xbuy milk\n- [x] done")
        if case .task = e.text.document.lines[1].style.block {} else { Issue.record("line 1 is no longer a task") }
        // ⌘↑ then Down along the left edge, then typing: still tasks.
        e.press(#selector(NSResponder.moveToBeginningOfDocument(_:)))
        e.press(#selector(NSResponder.moveDown(_:)), times: 2)
        e.type("Y")
        #expect(e.string.hasSuffix("- [x] Ydone"))
    }

    /// Forward delete at the end of a list item joins the next item's text, not its marker.
    @Test func deleteAtLineEndJoinsWithoutMarker() {
        let e = HeadlessEditor("# T\n- one\n- two\n> quote\nplain\n## Head")
        e.select(e.end("one"))
        e.press(#selector(NSResponder.deleteForward(_:)))
        #expect(e.string == "# T\n- onetwo\n> quote\nplain\n## Head")
        e.select(e.end("plain"))
        e.press(#selector(NSResponder.deleteForward(_:)))
        #expect(e.string == "# T\n- onetwo\n> quote\nplainHead")
        // An empty line just goes.
        let empty = HeadlessEditor("# T\n\n- two")
        empty.select(4)
        empty.press(#selector(NSResponder.deleteForward(_:)))
        #expect(empty.string == "# T\n- two")
    }

    /// M-03: the caret after a list or quote marker stands at the text edge (the line's head
    /// indent), on an empty item (`- ` after Return) and before an item's text. The caret is
    /// drawn from TextKit's selection segments, as `rect(for:)` reads them.
    @Test func caretAfterAMarkerStandsAtTheTextEdge() {
        for (marker, next) in [("- ", "- "), ("- [ ] ", "- [ ] "), ("1. ", "2. "), ("> ", "> "), ("  - ", "  - ")] {
            for tail in ["", "b"] {
                let e = AppLikeEditor()
                e.text.load("# T\n\n\(marker)alpha\n\(next)\(tail)")
                e.window.makeFirstResponder(e.text)
                let ns = e.text.string as NSString
                let caret = ns.length - (tail as NSString).length
                e.text.setSelectedRange(NSRange(location: caret, length: 0))
                e.turn()
                e.text.flushStyles()
                e.turn()
                guard let style = e.text.textStorage?.attribute(.paragraphStyle, at: caret - 1, effectiveRange: nil) as? NSParagraphStyle,
                      let padding = e.text.textContainer?.lineFragmentPadding,
                      let rect = e.text.rect(for: NSRange(location: caret, length: 0)) else {
                    Issue.record("no layout for \(marker.debugDescription)")
                    continue
                }
                let edge = e.text.textContainerOrigin.x + padding + style.headIndent
                #expect(abs(rect.minX - edge) < 1, "\(next.debugDescription)\(tail): caret at \(rect.minX), text edge \(edge)")
            }
        }
    }
}
#endif
