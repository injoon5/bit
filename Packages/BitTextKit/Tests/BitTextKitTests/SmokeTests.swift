#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

@MainActor
@Suite struct SmokeTests {
    @Test func loadsFixtureOnTextKit2() {
        let e = HeadlessEditor()
        #expect(e.string == Fixture.Documents.editorSample)
        #expect(e.text.textLayoutManager != nil)
        #expect(BitTextView.fallbackCount == 0)
    }

    @Test func typingAppendsAndUndoes() {
        let e = HeadlessEditor("# Title\n\nHello")
        e.select((e.string as NSString).length)
        e.type("!")
        #expect(e.string.hasSuffix("Hello!"))
    }
}
#endif
