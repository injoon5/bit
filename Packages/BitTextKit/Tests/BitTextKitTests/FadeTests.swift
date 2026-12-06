#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

@MainActor
@Suite(.serialized) struct FadeTests {
    /// The markers a caret reveals fade in at draw time: no storage edit (and so no layout)
    /// at any step of the fade (A1-08).
    @Test func markerFadeEditsNoStorage() async throws {
        guard !MarkerFade.reduceMotion else { return }
        let e = HeadlessEditor("# T\n\nsome **bold** text\n\nmore")
        let storage = e.text.textStorage!
        let fades = e.text.stats.fades
        var edits = 0
        let token = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: nil) { _ in
            edits += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }
        e.window.makeFirstResponder(e.text)
        e.select((e.string as NSString).range(of: "bold").location + 1)
        let afterReveal = edits                  // the restyle that reveals the markers
        try await Task.sleep(for: .milliseconds(300))
        #expect(e.text.stats.fades == fades + 1)
        #expect(edits == afterReveal)
        // At rest the markers are drawn at their own color: nothing is left over.
        var left = 0
        let tlm = e.text.textLayoutManager!
        tlm.enumerateRenderingAttributes(from: tlm.documentRange.location, reverse: false) { _, attributes, _ in
            if attributes[.foregroundColor] != nil { left += 1 }
            return true
        }
        #expect(left == 0)
    }
}
#endif
