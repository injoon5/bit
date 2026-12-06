#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Inline live preview (SPEC S7): a span's marks show only while the caret is inside it, a
/// mark is never a caret stop or half deleted, and a page link or a date is one unit.
@MainActor
@Suite struct InlineTests {
    private static let line = "ab **bold** cd ==mark== ef `code` gh *it* ij ~~gone~~ end"
    private let left = #selector(NSResponder.moveLeft(_:)), right = #selector(NSResponder.moveRight(_:))
    private let backspace = #selector(NSResponder.deleteBackward(_:)), delete = #selector(NSResponder.deleteForward(_:))

    private func hidden(_ e: HeadlessEditor, _ offset: Int) -> Bool {
        ((e.text.textStorage?.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)?.pointSize ?? 99) < 1
    }

    /// The caret's x after each press of `key`, from `start` until it reaches `stop` (or the
    /// selection stops changing).
    private func walk(_ e: HeadlessEditor, from start: Int, to stop: Int, _ key: Selector) -> [(offset: Int, x: CGFloat)] {
        e.select(start)
        e.layout()
        var out = [(start, e.caretRect.minX)]
        for _ in 0..<200 where e.selection.location != stop {
            let before = e.selection
            e.press(key)
            e.layout()
            guard e.selection != before else { break }
            out.append((e.selection.location, e.caretRect.minX))
        }
        return out
    }

    /// P-02: an arrow press never moves the caret against the arrow by more than a mark's
    /// width. Stepping into a span lands one character inside, so the marks that appear cost
    /// at most a mark minus a glyph (11 pt for `==` and `~~` in the Mac's body font; before,
    /// a press could throw the caret 180 pt); stepping out to the right closes the span and
    /// the text slides back by its opening mark.
    @Test func leftArrowNeverMovesCaretRight() {
        let e = HeadlessEditor("# T\n\(Self.line)")
        e.focus()
        let start = e.at("ab"), end = e.end("end")
        // The widest opening mark, measured while it shows (the caret inside its span).
        let widest = [("**bold", 2), ("==mark", 2), ("`code", 1), ("*it", 1), ("~~gone", 2)].map { mark, length -> CGFloat in
            let at = e.at(mark)
            e.select(at + length)
            e.layout()
            let a = e.text.rect(for: NSRange(location: at, length: 0))?.minX ?? 0
            let b = e.text.rect(for: NSRange(location: at + length, length: 0))?.minX ?? 0
            return b - a
        }.max() ?? 0
        #expect(widest > 4 && widest < 24)
        let leftward = walk(e, from: end, to: start, left)
        #expect(leftward.last?.offset == start)
        for (a, b) in zip(leftward, leftward.dropFirst()) {
            #expect(b.x - a.x <= 12, "Left from \(a.offset) to \(b.offset) moved the caret right by \(b.x - a.x)")
        }
        let rightward = walk(e, from: start, to: end, right)
        #expect(rightward.last?.offset == end)
        for (a, b) in zip(rightward, rightward.dropFirst()) {
            #expect(a.x - b.x <= widest + 0.5, "Right from \(a.offset) to \(b.offset) moved the caret left by \(a.x - b.x)")
        }
    }

    /// P-02: no dead presses. Every arrow press changes the selection and the caret is drawn
    /// somewhere else; a hidden mark, a page link, a date and a web link's URL are never a stop.
    @Test func everyArrowPressMovesTheCaretVisibly() {
        let text = "# T\n\(Self.line)\nsee [[Some page|p:01JD8Y2K]] on @2026-12-06 and [site](https://example.com) ok"
        let e = HeadlessEditor(text)
        e.focus()
        let start = e.at("ab"), end = e.end(" ok")
        for (key, from, to) in [(left, end, start), (right, start, end)] {
            let stops = walk(e, from: from, to: to, key)
            #expect(stops.last?.offset == to)
            for (a, b) in zip(stops, stops.dropFirst()) {
                let sameLine = e.text.document.lineIndex(containing: a.offset) == e.text.document.lineIndex(containing: b.offset)
                #expect(!sameLine || abs(b.x - a.x) > 0.5, "the press from \(a.offset) to \(b.offset) did not move the caret")
            }
            // Nothing inside a page link, a date or a web link's URL is a stop.
            let link = e.at("[[")..<e.end("]]"), date = e.at("@2026")..<e.end("@2026-12-06"), url = e.at("](")..<e.end("example.com)")
            for stop in stops {
                #expect(!(stop.offset > link.lowerBound && stop.offset < link.upperBound))
                #expect(!(stop.offset > date.lowerBound && stop.offset < date.upperBound))
                #expect(!(stop.offset > url.lowerBound && stop.offset < url.upperBound))
            }
        }
        #expect(e.string == text)
    }

    /// S7: the marks show with the caret inside the content (inner edges included), not from
    /// the outer edges and not for a range; a page link and a URL never open by the caret.
    @Test func marksShowOnlyWithTheCaretInside() {
        let e = HeadlessEditor("# T\nab **bold** cd [[Some page|p:01JD8Y2K]] and [site](https://example.com) ok")
        e.focus()
        let star = e.at("**bold"), inner = e.at("bold"), innerEnd = e.end("**bold"), outerEnd = innerEnd + 2
        for (caret, shows) in [(star, false), (inner, true), (inner + 2, true), (innerEnd, true), (outerEnd, false), (e.at("ab"), false)] {
            e.select(caret)
            #expect(hidden(e, star) == !shows, "caret at \(caret)")
        }
        e.select(inner, length: 2)
        #expect(hidden(e, star))
        for caret in [e.at("[["), e.end("]]"), e.at("site", 2), e.end("example.com)")] {
            e.select(caret)
            #expect(hidden(e, e.at("[[")) && hidden(e, e.at("|p:")) && hidden(e, e.at("](https", 2)), "caret at \(caret)")
        }
    }

    /// P-03: Backspace after a page link (Delete before one) selects it; the next press deletes it whole.
    @Test func backspaceAfterPageLinkSelectsPill() {
        let text = "# T\nsee [[Some page|p:01JD8Y2K]] ok"
        let link = "[[Some page|p:01JD8Y2K]]"
        for (key, caret) in [(backspace, text.utf16.count - 3), (delete, 8)] {
            let e = HeadlessEditor(text)
            e.focus()
            e.select(caret)
            e.press(key)
            #expect(e.string == text)
            #expect(e.selected == link)
            e.press(key)
            #expect(e.string == "# T\nsee  ok")
            #expect(e.selection == NSRange(location: 8, length: 0))
        }
    }

    /// P-04: a date goes whole too: Backspace never leaves `@2026-12-0` behind.
    @Test func backspaceAfterDateDeletesChip() {
        let text = "# T\non @2026-12-06 ok"
        for (key, caret) in [(backspace, 18), (delete, 7)] {
            let e = HeadlessEditor(text)
            e.focus()
            e.select(caret)
            e.press(key)
            #expect(e.string == text)
            #expect(e.selected == "@2026-12-06")
            e.press(key)
            #expect(e.string == "# T\non  ok")
        }
    }

    /// P-05: a mark is deleted whole or not at all, and a span left with no content loses its marks.
    @Test func deletingSpanContentRemovesMarkers() {
        // The last character of the content: the marks go with it.
        var e = HeadlessEditor("# T\na **b** c")
        e.focus()
        e.select(e.end("**b"))
        e.press(backspace)
        #expect(e.string == "# T\na  c")
        e = HeadlessEditor("# T\na ==b== c")
        e.focus()
        e.select(e.at("b=="))
        e.press(delete)
        #expect(e.string == "# T\na  c")
        // Backspace right after a closed span deletes its last character, not half of its mark,
        // and the caret stays outside the span.
        e = HeadlessEditor("# T\na **bold** c")
        e.focus()
        e.select(e.end("bold**"))
        e.press(backspace)
        #expect(e.string == "# T\na **bol** c")
        #expect(e.selection.location == e.end("bol**"))
        #expect(hidden(e, e.at("**bol")))
        // Delete right before one deletes its first character.
        e.select(e.at("**bol"))
        e.press(delete)
        #expect(e.string == "# T\na **ol** c")
        #expect(e.selection.location == e.at("**ol"))
        // Backspace at the inner start (Delete at the inner end) unwraps: the text stays.
        e.select(e.at("ol**"))
        e.press(backspace)
        #expect(e.string == "# T\na ol c")
        #expect(e.selection.location == e.at("ol"))
        e = HeadlessEditor("# T\na `code` c")
        e.focus()
        e.select(e.end("`code"))
        e.press(delete)
        #expect(e.string == "# T\na code c")
        #expect(e.selection.location == e.end("code"))
        // Inside the content, Backspace is ordinary.
        e = HeadlessEditor("# T\na **bold** c")
        e.focus()
        e.select(e.at("ld**"))
        e.press(backspace)
        #expect(e.string == "# T\na **bld** c")
    }

    /// S7: while text is being composed, what shows and what hides stays as it was.
    @Test func revealFrozenWhileMarked() {
        let e = HeadlessEditor("# T\n가 **굵게** 나")
        e.focus()
        let star = e.at("**굵게")
        // Composing at the inner end of an open span: the marks stay.
        e.select(e.end("**굵게"))
        #expect(!hidden(e, star))
        e.text.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.selection)
        #expect(!hidden(e, star))
        e.text.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.text.markedRange())
        #expect(!hidden(e, star))
        e.text.insertText("한", replacementRange: e.text.markedRange())
        #expect(e.string == "# T\n가 **굵게한** 나")
        #expect(!hidden(e, star))
        // Composing right after a closed span: the marks stay hidden and the text lands outside.
        e.select(e.end("굵게한**"))
        #expect(hidden(e, star))
        e.text.setMarkedText("ㄷ", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.selection)
        #expect(hidden(e, star))
        e.text.setMarkedText("다", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.text.markedRange())
        #expect(hidden(e, star))
        e.text.insertText("다", replacementRange: e.text.markedRange())
        #expect(e.string == "# T\n가 **굵게한**다 나")
        #expect(hidden(e, star))
    }

    /// S7: a link's source opens only on purpose (Edit Link), is plain text while the caret is
    /// in it, and closes when the caret leaves.
    @Test func editLinkOpensTheSource() throws {
        let e = HeadlessEditor("# T\nsee [site](https://example.com) ok")
        e.focus()
        e.select(e.at("see"))
        e.layout()
        let bracket = e.at("[site"), url = e.at("https")
        #expect(hidden(e, bracket) && hidden(e, url))
        let rect = try #require(e.text.rect(for: NSRange(location: e.at("site", 2), length: 0)))
        let hit = try #require(e.text.linkHit(at: CGPoint(x: rect.minX, y: rect.midY), insertion: e.at("site", 2)))
        e.text.editLink(hit)
        #expect(e.selection == NSRange(location: e.end("site"), length: 0))
        #expect(!hidden(e, bracket) && !hidden(e, url))
        // Every offset of the source is a caret stop while it is open, and typing edits the URL.
        e.press(right, times: 3)
        #expect(e.selection.location == e.at("https", 1))
        #expect(!hidden(e, url))
        e.select(e.end("example"))
        e.type("s")
        #expect(e.string == "# T\nsee [site](https://examples.com) ok")
        #expect(!hidden(e, bracket) && !hidden(e, e.at("https")))
        // Leaving closes it.
        e.select(e.at("see"))
        #expect(hidden(e, bracket) && hidden(e, e.at("https")))
        e.select(e.at("ok"))
        e.press(left, times: 2)
        #expect(e.selection.location == e.end("sit"))
    }

    /// Q-08: a selected bold word typed over stays bold (the selection of its content grows
    /// to the marks; the typing keeps them), and typing goes on inside the span.
    @Test func typingOverSelectedBoldWordKeepsBold() {
        let e = HeadlessEditor("# T\nsay **word** now")
        e.focus()
        e.select(e.at("word"), length: 4)
        #expect(e.selected == "**word**")
        e.type("Q")
        e.type("r")
        #expect(e.string == "# T\nsay **Qr** now")
        #expect(e.selection == NSRange(location: e.end("**Qr"), length: 0))
        e.text.undoManager?.undo()
        e.text.undoManager?.undo()
        #expect(e.string == "# T\nsay **word** now")
    }

    /// Q-02: Return at the inner end of a bold span leaves the span whole on its line.
    @Test func returnAtInnerEndOfSpanKeepsItWhole() {
        let e = HeadlessEditor("# T\nzzz**abc** x")
        e.focus()
        e.select(e.end("**abc"))
        e.press(#selector(NSResponder.insertNewline(_:)))
        #expect(e.string == "# T\nzzz**abc**\n x")
    }
}
#endif
