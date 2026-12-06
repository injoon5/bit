#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The Mac shows every page of a window in one text view (`load`): nothing of the last page
/// may carry over.
@MainActor
@Suite struct PageSwitchTests {
    static let long = "# Long\n\n" + (0..<300).map { "Paragraph \($0) with a few words in it." }.joined(separator: "\n\n")

    /// A page opened from a scrolled one starts at the top, not 12 pt down (A2-10).
    @Test func pageOpensAtTheTop() {
        let a = AppLikeEditor()
        a.text.load(Self.long); a.turn(); a.turn(0.6)
        a.scrollTo(9000); a.turn()
        a.text.load("# Short\n\nOne paragraph."); a.text.scrollToBeginningOfDocument(nil); a.turn()
        #expect(a.clipY == 0)
        a.text.load(Self.long); a.text.scrollToBeginningOfDocument(nil); a.turn()
        a.scrollTo(15000); a.turn()
        a.text.load(Self.long + "\n\nmore"); a.text.scrollToBeginningOfDocument(nil); a.turn()
        #expect(a.clipY == 0)
    }

    /// A change from elsewhere above what is being read leaves it where it is on screen (A2-11).
    @Test func mergeAboveKeepsTheReadingPosition() {
        let a = AppLikeEditor()
        a.text.load(Self.long); a.turn(); a.turn(0.6)
        let needle = "Paragraph 150 "
        func y() -> CGFloat { a.text.rect(for: NSRange(location: (a.text.string as NSString).range(of: needle).location, length: 0))!.minY - a.clipY }
        a.scrollTo(a.text.rect(for: NSRange(location: (a.text.string as NSString).range(of: needle).location, length: 0))!.minY - 100); a.turn()
        let before = y()
        let lines = "A line from another device, long enough to wrap onto a second line in this column of text.\n\n"
        a.text.applyExternalText(a.text.string.replacingOccurrences(of: "Paragraph 3 ", with: lines + lines + "Paragraph 3 "))
        a.turn()
        #expect(abs(y() - before) < 1)
        a.turn(0.6)
        #expect(abs(y() - before) < 1)
    }

    /// Embed heights are by block number: a new page's embed doesn't start at the height the
    /// last page's embed at that number had (C-20).
    @Test func embedHeightsDontCarryOver() {
        let e = HeadlessEditor("# A\n\n```bit-view\npage: x\n```\n")
        for id in 0..<16 { e.text.embedHeights[id] = 777 }
        e.text.load("# B\n\n```bit-view\npage: y\n```\n")
        #expect(!e.text.embedHeights.values.contains(777))
    }
}
#endif
