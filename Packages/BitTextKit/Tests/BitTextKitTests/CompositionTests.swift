#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Nothing restyles during marked (Korean IME) text (A1-06, A1-07, A2-08); what waited
/// is applied once the composition ends.
@MainActor
@Suite struct CompositionTests {
    private func composing() -> HeadlessEditor {
        let e = HeadlessEditor("# Title\n\nSome text\n\n![a.png](blob:x)\n\nend")
        e.select((e.string as NSString).length)
        e.text.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: e.text.selectedRange())
        #expect(e.text.hasMarkedText())
        return e
    }

    @Test func themeChangeWaitsForComposition() {
        let e = composing()
        var theme = e.text.engine.theme
        theme.bodySize += 2
        e.text.engine.theme = theme
        #expect(e.text.stats.restylesWhileComposing == 0)
    }

    @Test func titleGapWaitsForComposition() {
        let e = composing()
        e.text.engine.titleAccessoryHeight = 80
        #expect(e.text.stats.restylesWhileComposing == 0)
    }

    @Test func columnWidthWaitsForComposition() {
        let e = composing()
        e.text.engine.containerWidth += 120
        #expect(e.text.stats.restylesWhileComposing == 0)
    }

    @Test func spellingRestyleIsKeptUntilCommit() {
        let e = composing()
        e.text.engine.restyleLines([2])
        #expect(e.text.stats.restylesWhileComposing == 0)
        e.text.insertText("하", replacementRange: e.text.selectedRange())   // commits the composition
        #expect(!e.text.hasMarkedText())
    }
}
#endif
