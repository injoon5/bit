#if os(macOS)
import AppKit

/// Cursors over what is laid over the text (PLAN §20.6). `NSTextView` sets the
/// I-beam from its own tracking area on every mouse move, even where a subview
/// (a collection pane, a `bit-view` block, the properties grid, a table) or a
/// sibling laid over it (a collection page's rows) is under the mouse. So the
/// text view asks first (`BitTextView.mouseMoved`/`cursorUpdate`), and each
/// overlay keeps its own cursor in step with a tracker: the arrow by default,
/// the I-beam over editable fields, the pointing hand over link-like titles.

/// A view that picks its own cursor. `point` is in the view's coordinates;
/// nil means "ask my superview".
@MainActor
protocol CursorProviding: NSView {
    func cursor(at point: NSPoint) -> NSCursor?
}

/// A borderless button that reads as a link (a row's title, a collection's
/// name, "N more →"): the pointing hand.
final class LinkButton: NSButton, CursorProviding {
    func cursor(at point: NSPoint) -> NSCursor? { isEnabled ? .pointingHand : .arrow }
}

enum OverlayCursor {

    /// The cursor for `hit` (the deepest view under the mouse) at a window point.
    @MainActor
    static func cursor(for hit: NSView, windowPoint: NSPoint) -> NSCursor {
        var v: NSView? = hit
        while let view = v {
            if let p = view as? CursorProviding, let c = p.cursor(at: view.convert(windowPoint, from: nil)) { return c }
            if view is BitTextView { return .iBeam }
            // A field editor (a value being edited) or an editable field.
            if let tv = view as? NSTextView { return tv.isSelectable ? .iBeam : .arrow }
            if let f = view as? NSTextField { return f.isEditable || f.isSelectable ? .iBeam : .arrow }
            if view is NSControl || view is NSScroller { return .arrow }
            v = view.superview
        }
        return .arrow
    }

    /// The deepest view under a window point.
    @MainActor
    static func hitView(in window: NSWindow?, at windowPoint: NSPoint) -> NSView? {
        guard let content = window?.contentView else { return nil }
        return content.hitTest(content.superview?.convert(windowPoint, from: nil) ?? windowPoint)
    }

    /// `-BitShow cursors`: what each point resolves to, for a log line.
    @MainActor
    static func name(_ c: NSCursor) -> String {
        switch c {
        case .arrow: "arrow"
        case .iBeam: "iBeam"
        case .pointingHand: "pointingHand"
        default: "other"
        }
    }
}

/// Keeps an overlay's cursor right while the mouse moves over it: a
/// tracking area (following the visible rect) whose owner sets the cursor the
/// view under the mouse wants. One per overlay root.
final class OverlayCursorTracker: NSResponder {
    private weak var view: NSView?
    private var area: NSTrackingArea?

    init(_ view: NSView) {
        self.view = view
        super.init()
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        view.addTrackingArea(area)
        self.area = area
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func update(_ event: NSEvent) {
        guard let view, let window = view.window else { return }
        guard let hit = OverlayCursor.hitView(in: window, at: event.locationInWindow), hit.isDescendant(of: view) else { return }
        OverlayCursor.cursor(for: hit, windowPoint: event.locationInWindow).set()
    }

    override func mouseMoved(with event: NSEvent) { update(event) }
    override func mouseEntered(with event: NSEvent) { update(event) }
    override func cursorUpdate(with event: NSEvent) { update(event) }
}
#endif

#if os(macOS)
// Overlay roots: whatever of them isn't a field or a link shows the arrow,
// never the text's I-beam behind them.
extension MacCollectionPane: CursorProviding { func cursor(at point: NSPoint) -> NSCursor? { .arrow } }
extension MacPropertiesView: CursorProviding { func cursor(at point: NSPoint) -> NSCursor? { .arrow } }
extension BitTableView: CursorProviding { func cursor(at point: NSPoint) -> NSCursor? { .arrow } }
#endif
