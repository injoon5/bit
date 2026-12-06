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
