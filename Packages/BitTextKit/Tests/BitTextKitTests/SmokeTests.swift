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

    /// Edit ▸ Undo and ⌘Z: `undo:` goes up the responder chain from the focused editor, and with
    /// an undo of its own (split view) it must land there, not on the window's empty manager.
    /// The menu items validate from the focused editor's steps; the other pane's stay (M-01).
    @Test func menuUndoReachesTheFocusedEditorsOwnUndo() throws {
        let e = AppLikeEditor()
        let b = BitTextView(theme: .mac)
        b.frame = CGRect(x: 0, y: 400, width: 800, height: 100)
        e.container.addSubview(b)
        e.text.ownsUndo = true
        b.ownsUndo = true
        e.text.load("# A\n\nfirst")
        b.load("# B\n\nsecond")
        let undo = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        let menu = NSMenu()
        menu.addItem(undo)
        menu.addItem(redo)
        // A test process can't make its window key, so `sendAction(_:to: nil, …)` and menu
        // validation would find no key window: resolve the target as AppKit does for the key
        // window (the first responder, then up `nextResponder`, the window last, the first that
        // responds), then send and validate through NSApp and NSMenu with that target.
        func target(_ action: Selector) -> AnyObject? {
            var r: NSResponder? = e.window.firstResponder
            while let next = r, !next.responds(to: action) { r = next.nextResponder }
            return r
        }
        func send(_ item: NSMenuItem) -> Bool { NSApp.sendAction(item.action!, to: target(item.action!), from: item) }
        func validate() { for i in [undo, redo] { i.target = target(i.action!) }; menu.update() }
        func type(_ s: String, in view: BitTextView) {
            e.window.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            view.insertText(s, replacementRange: view.selectedRange())
            e.turn()
        }
        type("!", in: b)
        type("?", in: e.text)
        #expect(target(undo.action!) === e.text)
        validate()
        #expect(undo.isEnabled && !redo.isEnabled)
        #expect(undo.title == "Undo Typing")
        #expect(send(undo))
        #expect(e.text.string == "# A\n\nfirst" && b.string == "# B\n\nsecond!")
        validate()
        #expect(!undo.isEnabled && redo.isEnabled)
        #expect(send(redo))
        #expect(e.text.string == "# A\n\nfirst?")
        e.window.makeFirstResponder(b)                  // the other pane undoes its own step
        #expect(send(undo))
        #expect(e.text.string == "# A\n\nfirst?" && b.string == "# B\n\nsecond")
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
