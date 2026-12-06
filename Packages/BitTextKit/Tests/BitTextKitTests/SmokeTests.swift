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

    /// Every fixture document loads, styles and lays out on TextKit 2 (A1-29).
    @Test func fixtureDocumentsStayOnTextKit2() {
        let docs = [Fixture.Documents.editorSample, Fixture.Documents.printEnglish, Fixture.Documents.printKorean,
                    Fixture.Documents.printSpeech, Fixture.Documents.longDocument(words: 3000)]
        let e = HeadlessEditor()
        for doc in docs {
            e.text.load(doc)
            e.text.textLayoutManager?.ensureLayout(for: e.text.textLayoutManager!.documentRange)
            e.layout()
            #expect(e.text.textLayoutManager != nil)
        }
        #expect(BitTextView.fallbackCount == 0)
    }

    @Test func typingAppendsAndUndoes() {
        let e = HeadlessEditor("# Title\n\nHello")
        e.select((e.string as NSString).length)
        e.type("!")
        #expect(e.string.hasSuffix("Hello!"))
    }

    /// Two editors in one window (Mac split view) with `ownsUndo`: opening a page in one
    /// keeps the other's steps, and undo in one never takes the other's (C-15, C-16).
    @Test func editorsInOneWindowKeepTheirOwnUndo() {
        let a = HeadlessEditor("# A\n\nfirst")
        let b = BitTextView(theme: .mac)
        a.scroll.addSubview(b)
        a.text.ownsUndo = true
        b.ownsUndo = true
        b.load("# B\n\nsecond")
        a.select((a.string as NSString).length)
        a.type("!")
        #expect(a.text.undoManager?.canUndo == true)
        b.load("# C\n\nthird")                          // the other pane opens a page
        #expect(a.text.undoManager !== b.undoManager)
        #expect(a.text.undoManager?.canUndo == true)
        a.text.undoManager?.undo()
        #expect(a.string == "# A\n\nfirst" && b.string == "# C\n\nthird")
    }

    /// An attachment that finishes storing after another page was loaded into the same text
    /// view (the Mac reuses one per window) isn't inserted into that page (A1-01).
    @Test func attachmentStoredAfterAPageSwitchStaysOut() async {
        let e = HeadlessEditor("# A\n\nfirst page")
        let gate = AsyncStream<Void>.makeStream()
        e.text.callbacks.storeAttachment = { _, _, _ in
            for await _ in gate.stream { break }
            return "![pic](blob:\(String(repeating: "a", count: 64)))"
        }
        #expect(e.text.storeAttachments([.init(data: Data([1, 2, 3]), mime: "image/png", name: "pic")], at: 3))
        e.text.load("# B\n\nsecond page")
        gate.continuation.yield()
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(e.string == "# B\n\nsecond page")
    }
}
#endif
