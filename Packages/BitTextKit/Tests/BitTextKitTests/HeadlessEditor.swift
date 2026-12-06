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

/// The Mac app's arrangement (EditorViewController.loadView): scroll view > a flipped document
/// container > the text view, in a window ordered in far off screen, driven by run-loop turns
/// (layout and display, nothing called on TextKit by hand).
@MainActor
final class AppLikeEditor {
    final class Container: NSView {
        weak var text: BitTextView?
        override var isFlipped: Bool { true }
        func layoutContents() {
            guard let text, let clip = enclosingScrollView?.contentView else { return }
            let w = clip.bounds.width
            if text.frame.width != w { text.setFrameSize(NSSize(width: w, height: text.frame.height)) }
            if text.frame.minY != 0 { text.setFrameOrigin(.zero) }
            let h = max(clip.bounds.height, text.frame.maxY + 48)
            if frame.size != NSSize(width: w, height: h) { setFrameSize(NSSize(width: w, height: h)) }
        }
    }
    let window: NSWindow
    let scroll = NSScrollView()
    let container = Container()
    let text = BitTextView(theme: .mac)
    private var observers: [NSObjectProtocol] = []

    init(size: CGSize = CGSize(width: 800, height: 600)) {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -3000, y: -3000), size: size), styleMask: [.titled, .resizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        scroll.frame = CGRect(origin: .zero, size: size)
        scroll.hasVerticalScroller = true
        scroll.autoresizingMask = [.width, .height]
        container.text = text
        container.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        container.autoresizingMask = [.width]
        text.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        text.minSize = .zero
        container.addSubview(text)
        scroll.documentView = container
        window.contentView = scroll
        let c = container
        for object in [text, scroll.contentView] as [NSView] {
            object.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: object, queue: .main) { _ in
                MainActor.assumeIsolated { c.layoutContents() }
            })
        }
        window.orderBack(nil)
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        window.close()
    }

    /// One turn of the app's run loop.
    func turn(_ seconds: Double = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    var clipY: CGFloat { scroll.contentView.bounds.minY }

    func scrollTo(_ y: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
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
