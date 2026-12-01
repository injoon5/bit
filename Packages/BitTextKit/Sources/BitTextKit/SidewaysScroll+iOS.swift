#if os(iOS)
import UIKit

/// A sideways scroller inside a page: a wide table, a collection embed's
/// table or gallery (finding 3 of the rendering audit). The drag's axis is
/// first decided when it begins, from its velocity: mostly sideways, this
/// scroller takes it and the page's pan doesn't begin
/// (`BitTextView.gestureRecognizerShouldBegin`); mostly up or down, this one
/// doesn't begin and the page scrolls from the first point. So the page never
/// wobbles while a table scrolls, and a vertical drag that starts on a table
/// isn't lost to it.
///
/// Then, while a sideways drag goes on, `ScrollAxisLock` decides again (owner):
/// once vertical travel clearly dominates, this scroller stops where it is and
/// the finger scrolls the page; at the lift the page glides on with the
/// drag's vertical speed (momentum keeps the axis the drag ended on).
public final class SidewaysScrollView: UIScrollView {
    /// Whether the content is wider than the view (a narrow table can't scroll, and then never takes a drag).
    public var canScrollSideways: Bool {
        contentSize.width + adjustedContentInset.left + adjustedContentInset.right > bounds.width + 0.5
    }

    /// The one rule both pans use, so exactly one of them begins.
    static func isSideways(_ velocity: CGPoint) -> Bool { abs(velocity.x) > abs(velocity.y) }

    private var lock = ScrollAxisLock()
    private var lastTranslation = CGPoint.zero
    /// Set once the drag went to the page: this scroller's x stays here until the next drag.
    private var frozenX: CGFloat?
    private var inDrag = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        panGestureRecognizer.addTarget(self, action: #selector(panned(_:)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer,
           !canScrollSideways || !Self.isSideways(panGestureRecognizer.velocity(in: self)) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// While the drag is the page's, this scroller doesn't move sideways (its own pan and
    /// deceleration still run, so they're held here).
    override public var contentOffset: CGPoint {
        get { super.contentOffset }
        set {
            var p = newValue
            if let frozenX { p.x = frozenX }
            super.contentOffset = p
        }
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: self)
        switch g.state {
        case .began:
            glide?.link.invalidate()
            glide = nil
            lock.begin()
            lock.move(dx: t.x, dy: t.y)
            lastTranslation = t
            frozenX = nil
            inDrag = true
        case .changed:
            guard inDrag else { return }
            let dx = t.x - lastTranslation.x, dy = t.y - lastTranslation.y
            lastTranslation = t
            let was = lock.axis
            let axis = lock.move(dx: dx, dy: dy)
            if frozenX == nil, was != .vertical, axis == .vertical { frozenX = super.contentOffset.x }
            if frozenX != nil { scrollPage(by: dy) }
        case .ended, .cancelled, .failed:
            inDrag = false
            guard frozenX != nil else { return }
            if g.state == .ended { glidePage(velocity: g.velocity(in: self).y) }
            // The held deceleration ends on its own; the next drag starts free.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                if self?.inDrag == false { self?.frozenX = nil }
            }
        default:
            break
        }
    }

    /// The page this scroller sits in.
    private var page: UIScrollView? {
        var v = superview
        while let x = v {
            if let s = x as? UIScrollView, !(s is SidewaysScrollView) { return s }
            v = x.superview
        }
        return nil
    }

    private func pageRange(_ page: UIScrollView) -> ClosedRange<CGFloat> {
        let low = -page.adjustedContentInset.top
        let high = max(low, page.contentSize.height - page.bounds.height + page.adjustedContentInset.bottom)
        return low...high
    }

    /// The finger moved `dy` (down is positive): the page follows it.
    private func scrollPage(by dy: CGFloat) {
        guard let page, dy != 0 else { return }
        let range = pageRange(page)
        let y = min(range.upperBound, max(range.lowerBound, page.contentOffset.y - dy))
        page.contentOffset = CGPoint(x: page.contentOffset.x, y: y)
    }

    /// The page glides on after the lift, slowing as its own deceleration does (normal rate),
    /// a step per frame so the text's viewport lays out as it goes.
    private var glide: (link: CADisplayLink, velocity: CGFloat, last: CFTimeInterval)?

    private func glidePage(velocity: CGFloat) {
        guard abs(velocity) > 50 else { return }
        glide?.link.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(glideStep(_:)))
        link.add(to: .main, forMode: .common)
        // The finger moving down (positive) scrolls the page up.
        glide = (link, -velocity, CACurrentMediaTime())
    }

    @objc private func glideStep(_ link: CADisplayLink) {
        // A new touch on this scroller or the page stops the glide.
        guard var g = glide, let page, !inDrag, !page.isTracking else { link.invalidate(); glide = nil; return }
        let now = link.timestamp
        let dt = max(0, now - g.last)
        g.last = now
        let range = pageRange(page)
        let y = page.contentOffset.y + g.velocity * dt
        let clamped = min(range.upperBound, max(range.lowerBound, y))
        page.contentOffset = CGPoint(x: page.contentOffset.x, y: clamped)
        g.velocity *= pow(UIScrollView.DecelerationRate.normal.rawValue, dt * 1000)
        if abs(g.velocity) < 20 || clamped != y { link.invalidate(); glide = nil } else { glide = g }
    }
}
#endif
