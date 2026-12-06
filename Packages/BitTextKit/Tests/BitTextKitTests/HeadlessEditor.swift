#if os(macOS)
import AppKit
@_spi(Checks) @testable import BitTextKit
import BitKit

/// A `BitTextView` in a scroll view inside an off-screen window, loaded with fixture text.
/// The window is never ordered in, so the tests run without showing anything.
@MainActor
struct HeadlessEditor {
    let window: NSWindow
    let scroll: NSScrollView
    let text: BitTextView

    /// The editor on `markdown` (default: the fixture editor sample), laid out in a `size` window.
    init(_ markdown: String = Fixture.Documents.editorSample, size: CGSize = CGSize(width: 800, height: 600)) {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        scroll = NSScrollView(frame: CGRect(origin: .zero, size: size))
        scroll.hasVerticalScroller = true
        text = BitTextView(theme: .mac)
        text.frame = CGRect(origin: .zero, size: CGSize(width: size.width, height: 0))
        scroll.documentView = text
        window.contentView = scroll
        text.load(markdown)
        layout()
    }

    /// Lays out the visible part, the way a display pass would.
    func layout() {
        window.contentView?.layoutSubtreeIfNeeded()
        text.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    var string: String { text.string }

    /// Places the caret (or a selection) by UTF-16 offset.
    func select(_ location: Int, length: Int = 0) {
        text.setSelectedRange(NSRange(location: location, length: length))
    }

    /// Types `s` the way the keyboard does (through `insertText`, so undo and the styler run).
    func type(_ s: String) {
        text.insertText(s, replacementRange: text.selectedRange())
    }
}
#endif
