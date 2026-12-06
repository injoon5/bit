#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

@MainActor
@Suite struct CaretTests {
    /// The caret on a blank line is as tall as on a line of text (A1-10, A2-07): the caret is
    /// TextKit's own selection segment, with no override on either platform.
    @Test func blankLineCaretIsFullHeight() {
        let e = HeadlessEditor("# T\n\nfirst line\n\nsecond line")
        let s = e.string as NSString
        let text = e.text.rect(for: NSRange(location: s.range(of: "first").location + 2, length: 0))!
        let blank = e.text.rect(for: NSRange(location: NSMaxRange(s.range(of: "first line")) + 1, length: 0))!
        #expect(blank.height == text.height)
    }
}
#endif
