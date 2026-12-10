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
/// One hook on `didMoveToWindow` (the runtime's public calls), on UIScrollView and
/// on each UIKit subclass with its own (UICollectionView's and UITableView's don't
/// reach UIScrollView's); without them nothing changes.
@MainActor
enum SoftEdges {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        let selector = #selector(UIView.didMoveToWindow)
        for cls in [UIScrollView.self, UICollectionView.self, UITableView.self, UITextView.self] as [AnyClass] {
            guard let method = class_getInstanceMethod(cls, selector) else { continue }
            // A subclass that inherits the method gets it through its superclass's hook.
            if cls != UIScrollView.self, let parent = class_getSuperclass(cls),
               let inherited = class_getInstanceMethod(parent, selector),
               method_getImplementation(inherited) == method_getImplementation(method) { continue }
            typealias Original = @convention(c) (UIScrollView, Selector) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
            let hook: @convention(block) (UIScrollView) -> Void = { view in
                original(view, selector)
                if view.window != nil { SoftEdges.apply(to: view) }
            }
            let imp = imp_implementationWithBlock(hook)
            // UIView's own (inherited by UIScrollView) is never replaced: added to the class first.
            if !class_addMethod(cls, selector, imp, method_getTypeEncoding(method)) {
                method_setImplementation(method, imp)
            }
        }
    }

    /// Soft top and bottom edges (set again only when they differ).
    static func apply(to scrollView: UIScrollView) {
        if scrollView.topEdgeEffect.style != .soft { scrollView.topEdgeEffect.style = .soft }
        if scrollView.bottomEdgeEffect.style != .soft { scrollView.bottomEdgeEffect.style = .soft }
    }
}
