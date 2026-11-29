#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A soft edge where a horizontally scrolling view is clipped (your note):
/// a fade on each side that has hidden content, only while it does; a
/// gradient mask on the scroll view. Call from layout and on every scroll.
public enum EdgeFade {
    #if os(macOS)
    /// AppKit's scroll edge effects only exist for title bars and split item accessories.
    static func update(_ scroll: NSScrollView, width: CGFloat = 28) {
        guard let doc = scroll.documentView else { return }
        let clip = scroll.contentView.bounds
        let left = clip.minX > 0.5
        let right = doc.frame.width - clip.maxX > 0.5
        scroll.wantsLayer = true
        guard left || right, scroll.bounds.width > 2 * width, let layer = scroll.layer else { scroll.layer?.mask = nil; return }
        apply(to: layer, frame: scroll.bounds, width: width, left: left, right: right)
    }
    #else
    /// The system's left/right scroll edge effects don't show without an inset there; the mask follows the bounds.
    public static func update(_ scroll: UIScrollView, width: CGFloat = 18) {
        let b = scroll.bounds
        let left = b.minX > -scroll.adjustedContentInset.left + 0.5
        let right = scroll.contentSize.width + scroll.adjustedContentInset.right - b.maxX > 0.5
        guard left || right, b.width > 2 * width else { scroll.layer.mask = nil; return }
        apply(to: scroll.layer, frame: b, width: width, left: left, right: right)
    }
    #endif

    private static func apply(to layer: CALayer, frame: CGRect, width: CGFloat, left: Bool, right: Bool) {
        let mask = (layer.mask as? CAGradientLayer) ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = frame
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        let f = Double(width / frame.width)
        let clear = CGColor(gray: 0, alpha: 0), solid = CGColor(gray: 0, alpha: 1)
        mask.colors = [left ? clear : solid, solid, solid, right ? clear : solid]
        mask.locations = [0, NSNumber(value: f), NSNumber(value: 1 - f), 1]
        layer.mask = mask
        CATransaction.commit()
    }
}
