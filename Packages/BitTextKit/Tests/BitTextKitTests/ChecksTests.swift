#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// The `@_spi(Checks)` probes that work headless, driven here so each has a caller (A1-27, A1-28, B-25).
@MainActor
@Suite(.serialized) struct ChecksTests {
    static let page = "# Links\n\nSee [the docs](https://example.com/docs) for more.\n\nPlain words here."

    /// Where the middle of `needle`'s first character is, in the text view.
    private func point(of needle: String, in e: HeadlessEditor) -> NSPoint {
        let r = e.text.rect(for: NSRange(location: (e.string as NSString).range(of: needle).location + 1, length: 0))!
        return NSPoint(x: r.midX, y: r.midY)
    }

    @Test func decorationsTouchNothing() {
        let e = HeadlessEditor()
        let report = e.text.checkDecorations(revealing: false)
        #expect(report.measured > 0)
        #expect(report.failures.isEmpty, "\(report.failures.prefix(5))")
    }

    @Test func linkRects() {
        let e = HeadlessEditor(Self.page)
        let rects = e.text.checkLinkRects(containing: "the docs")
        #expect(rects.count == 1)
        #expect(rects.allSatisfy { $0.width > 10 && $0.height > 10 })
        #expect(e.text.checkLinkRects(containing: "Plain").isEmpty)
    }

    @Test func spellingMarks() {
        let e = HeadlessEditor(Self.page)
        let r = (e.string as NSString).range(of: "words")
        e.text.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: r)
        #expect(e.text.checkSpellingMarks.contains(integersIn: r.location..<NSMaxRange(r)))
        e.text.setSpellingState(0, range: r)
        #expect(!e.text.checkSpellingMarks.contains(r.location))
    }

    @Test func linkMenuAndEditLink() {
        let e = HeadlessEditor(Self.page)
        let p = point(of: "the docs", in: e)
        let titles = e.text.checkMenuTitles(at: p)
        #expect(titles.contains { $0.hasPrefix("Edit Link") }, "\(titles)")
        #expect(e.text.checkEditLink(at: p))
        // Edit Link puts the caret at the end of the link's text.
        #expect(e.text.selectedRange().location == NSMaxRange((e.string as NSString).range(of: "the docs")))
        #expect(!e.text.checkEditLink(at: point(of: "Plain", in: e)))
    }

    @Test func pressOnPlainText() {
        let e = HeadlessEditor(Self.page)
        let p = e.text.convert(point(of: "Plain", in: e), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: e.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        // A press alone on plain text: not the click recognizer's, and nothing for the text to track.
        // (A drag goes to mouseDown's tracking loop, which an off-screen window never ends.)
        #expect(e.text.checkPress([event(.leftMouseDown)]) == "nothing")
    }

    /// A click on a link goes to the click recognizer, which opens it (`checkOpener` takes it).
    @Test func clickOnALinkOpensIt() {
        let e = HeadlessEditor(Self.page)
        var opened: [String] = []
        BitTextView.checkOpener = { opened.append($0) }
        defer { BitTextView.checkOpener = nil }
        let p = e.text.convert(point(of: "the docs", in: e), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: e.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        #expect(e.text.checkPress([event(.leftMouseDown), event(.leftMouseUp)]) == "the click recognizer")
        #expect(opened.count == 1 && opened.first?.contains("example.com") == true, "\(opened)")
    }
}
#endif
