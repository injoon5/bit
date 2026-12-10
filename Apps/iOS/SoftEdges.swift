import UIKit
import ObjectiveC

/// Every scroll edge that content scrolls under is soft: the content fades and
/// blurs into the bars, never a hard cut (the owner: "ignore HIG for edge blur
/// and use it where needed. no hard edges"). iOS 27's `.automatic` draws its
/// own, harder band, so each scroll view's top and bottom edges are set to
/// `.soft` as it joins a window: editors, the day pager's days, the Library,
/// Journal, Tasks, collections, search, Trash, saved searches and every
/// sheet's list, with nothing to remember per screen. A style only shapes an
/// edge a bar or a registered element (`UIScrollEdgeElementContainerInteraction`)
/// actually covers, so a scroll view with nothing over it looks the same.
///
/// One hook on `UIScrollView.didMoveToWindow` (the runtime's public calls; the
/// methods are checked before they're swapped, and without them nothing changes).
@MainActor
enum SoftEdges {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let cls: AnyClass = UIScrollView.self
        let original = #selector(UIView.didMoveToWindow)
        let replacement = #selector(UIScrollView.bit_softEdgesDidMoveToWindow)
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let replacementMethod = class_getInstanceMethod(cls, replacement) else { return }
        // UIScrollView's own didMoveToWindow, or UIView's inherited one: added to
        // UIScrollView first, so UIView's (every view's) is never swapped.
        if class_addMethod(cls, original, method_getImplementation(replacementMethod), method_getTypeEncoding(replacementMethod)) {
            class_replaceMethod(cls, replacement, method_getImplementation(originalMethod), method_getTypeEncoding(originalMethod))
        } else {
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }

    /// Soft top and bottom edges (set again only when they differ).
    static func apply(to scrollView: UIScrollView) {
        if scrollView.topEdgeEffect.style != .soft { scrollView.topEdgeEffect.style = .soft }
        if scrollView.bottomEdgeEffect.style != .soft { scrollView.bottomEdgeEffect.style = .soft }
    }
}

extension UIScrollView {
    /// Swapped with `didMoveToWindow` (`SoftEdges.install`): this calls the original.
    @objc fileprivate func bit_softEdgesDidMoveToWindow() {
        bit_softEdgesDidMoveToWindow()
        if window != nil { SoftEdges.apply(to: self) }
    }
}
