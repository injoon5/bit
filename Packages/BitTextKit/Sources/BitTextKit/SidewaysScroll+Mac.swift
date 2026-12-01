#if os(macOS)
import AppKit

/// A sideways scroller inside a page on the Mac (a wide table, a collection's table).
/// AppKit kept a trackpad gesture over it on this scroller whenever it had any sideways
/// travel, so a mostly vertical swipe moved the table, not the page. Now `ScrollAxisLock`
/// decides: the first few points' events are held until the axis is known; a vertical
/// gesture then goes to the page whole (its beginning included), a sideways one stays
/// here, and one that turns vertical partway moves the page for the rest of it and its
/// momentum.
final class SidewaysScroller: NSScrollView {
    private var lock = ScrollAxisLock()
    /// Where this gesture's events go: not yet known (held), this scroller, the page as
    /// events (a gesture vertical from the start: the page scrolls as it always does, with
    /// its stretch and momentum), or the page moved directly (a gesture that turned vertical
    /// partway: the page never saw its beginning).
    private enum Route { case held, own, page, turned }
    private var route = Route.own
    private var held: [NSEvent] = []

    override func scrollWheel(with event: NSEvent) {
        // A mouse wheel (no phases) is AppKit's.
        if event.phase.isEmpty && event.momentumPhase.isEmpty { return super.scrollWheel(with: event) }
        if event.phase.contains(.mayBegin) { return super.scrollWheel(with: event) }
        if event.phase.contains(.began) {
            lock.begin()
            route = .held
            held = []
        }
        // Momentum keeps the axis the gesture ended on.
        if !event.momentumPhase.isEmpty { return send(event) }
        let axis = lock.move(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
        switch (route, axis) {
        case (.held, .undecided):
            held.append(event)
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) { route = .own; flush() }
            return
        case (.held, .vertical): route = .page; held.append(event); return flush()
        case (.held, .sideways): route = .own; held.append(event); return flush()
        case (.own, .vertical): route = .turned
        default: break
        }
        send(event)
        // This scroller's own gesture still ends (so it settles any stretch at its edge).
        if route == .turned, event.phase.contains(.ended) || event.phase.contains(.cancelled) { super.scrollWheel(with: event) }
    }

    private func flush() {
        let events = held
        held = []
        events.forEach(send)
    }

    private func send(_ event: NSEvent) {
        switch route {
        case .held, .own: super.scrollWheel(with: event)
        case .page: nextResponder?.scrollWheel(with: event)
        case .turned: scrollPage(by: event)
        }
    }
    /// The page moves by the event's vertical travel (no stretch at its ends).
    private func scrollPage(by event: NSEvent) {
        guard let page = superview?.enclosingScrollView, let doc = page.documentView else { return }
        let clip = page.contentView
        let flipped = doc.isFlipped
        let dy = event.scrollingDeltaY * (flipped ? -1 : 1)
        let inset = page.contentInsets
        let lowest = -inset.top
        let highest = max(lowest, doc.frame.height - clip.bounds.height + inset.bottom)
        let y = min(highest, max(lowest, clip.bounds.origin.y + dy))
        guard y != clip.bounds.origin.y else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: y))
        page.reflectScrolledClipView(clip)
    }
}
#endif
