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
    init(_ markdown: String = Fixture.Documents.editorSample, size: CGSize = CGSize(width: 800, height: 600), theme: EditorTheme = .mac) {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        scroll = NSScrollView(frame: CGRect(origin: .zero, size: size))
        scroll.hasVerticalScroller = true
        text = BitTextView(theme: theme)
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

#if os(macOS)
extension HeadlessEditor {
    /// Runs a key binding's command (`moveRight(_:)`, `deleteBackward(_:)`, …) the way a key press does.
    func press(_ selector: Selector, times: Int = 1) {
        for _ in 0..<times { text.doCommand(by: selector) }
    }

    var selection: NSRange { text.selectedRange() }

    /// The offset where `needle` starts (plus `plus`).
    func at(_ needle: String, _ plus: Int = 0) -> Int {
        let r = (string as NSString).range(of: needle)
        precondition(r.location != NSNotFound, "\(needle) is not in the text")
        return r.location + plus
    }

    func end(_ needle: String) -> Int { at(needle) + (needle as NSString).length }

    /// The selected text.
    var selected: String { (string as NSString).substring(with: selection) }

    /// Makes the text view the first responder, so marks reveal as they do while editing.
    func focus() {
        window.makeFirstResponder(text)
        text.flushStyles()
    }

    /// The caret's rectangle in view coordinates.
    var caretRect: CGRect { text.rect(for: NSRange(location: selection.location, length: 0)) ?? .zero }
}
#endif
