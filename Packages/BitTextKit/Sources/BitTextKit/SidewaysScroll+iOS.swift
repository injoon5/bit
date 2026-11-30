#if os(iOS)
import UIKit

/// A sideways scroller inside a page: a wide table, a collection embed's
/// table or gallery (finding 3 of the rendering audit). The drag's axis is
/// decided once, when it begins, from its velocity: mostly sideways, this
/// scroller takes it and the page's pan doesn't begin
/// (`BitTextView.gestureRecognizerShouldBegin`); mostly up or down, this one
/// doesn't begin and the page scrolls from the first point. So the page never
/// wobbles while a table scrolls, and a vertical drag that starts on a table
/// isn't lost to it.
public final class SidewaysScrollView: UIScrollView {
    /// Whether the content is wider than the view (a narrow table can't scroll, and then never takes a drag).
    public var canScrollSideways: Bool {
        contentSize.width + adjustedContentInset.left + adjustedContentInset.right > bounds.width + 0.5
    }

    /// The one rule both pans use, so exactly one of them begins.
    static func isSideways(_ velocity: CGPoint) -> Bool { abs(velocity.x) > abs(velocity.y) }

    override public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer,
           !canScrollSideways || !Self.isSideways(panGestureRecognizer.velocity(in: self)) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }
}
#endif
