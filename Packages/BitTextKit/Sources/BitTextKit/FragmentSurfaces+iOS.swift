#if os(iOS)
import UIKit
import ObjectiveC

/// Keeps UIKit from drawing every paragraph on screen again on every scroll step.
///
/// On iOS 27 a text view shows each layout fragment in a view of its own
/// (`_UITextLayoutFragmentView`) and keeps those views while their fragments stay in the
/// viewport. But every viewport layout, so every scroll step, marks each of them for display
/// again, whether or not anything about it changed. A stock text view does the same.
///
/// Why a private hook: the documented way to keep a fragment's drawing (the rendering-surface
/// API of WWDC26 session 370, 9:17-11:27) can't be used: `renderingSurfaceForKey:` is marked
/// unavailable in the iOS 27.3 SDK. Without this hook, a Release build on the iPhone 17
/// Simulator (`-BitPage long -BitBench pagescroll`, 3 runs, 18,750 steps of 24 pt, budget
/// 8.33 ms) took p50 10.2 / p95 20.6 / p99 26.4 ms a step, max 199 ms, 12,000+ steps over
/// budget; with it p50 0.46 / p95 2.0 / p99 2.7 ms, max 19.5 ms, 0 to 5 steps over.
///
/// A view that already holds the drawing of the very fragment it is being configured for, at
/// the size it has, doesn't need that mark. This drops it, and only it:
///
/// - only for a view `BitTextView` has just seen UIKit configure for that fragment, and that
///   still says it shows it;
/// - only if the view last drew this same fragment object (a fragment whose text, attributes
///   or layout changed is a new object), at this size, and still has its drawing;
/// - never the editor's own redraw of a fragment (`redraw(_:)`: an image arrived, a fade step,
///   the link under a finger, a selection over a block); a fragment it can't find a view for
///   now draws again wherever it shows next;
/// - never across something that changes how fragments draw without making new ones: the
///   layout delegate's draw state (selection, active link, spelling marks, marker fade), light
///   and dark, the tint, rendering attributes, a layout invalidated, the text view put back in a
///   window: `invalidate()` makes every view draw once more.
///
/// The hook is an override of `setNeedsDisplay` added to that one private class. If the class
/// isn't there, or its views don't say which fragment they show, nothing is dropped and the
/// text view behaves as stock.
@MainActor
@_spi(Checks) public enum FragmentSurfaces {

    /// What a fragment view holds: the fragment it drew, the size, and when.
    private final class Drawn {
        weak var fragment: NSTextLayoutFragment?
        var size: CGSize = .zero
        var generation = 0
    }

    /// What each fragment view last drew (or was last marked to draw).
    private static let drawn = NSMapTable<UIView, Drawn>.weakToStrongObjects()
    /// The fragment each view was configured for, as seen right after UIKit configured it.
    private static let configuredFor = NSMapTable<UIView, NSTextLayoutFragment>.weakToWeakObjects()
    private static var generation = 0
    private static var attempted = false
    private static var isInstalled = false
    private static var forcing = false
    private static let fragmentKey = "layoutFragment"
    private static let fragmentSelector = NSSelectorFromString("layoutFragment")

    /// Marks dropped and let through, surfaces configured, and every mark the hook saw (checks).
    public private(set) static var dropped = 0
    public private(set) static var passed = 0
    public private(set) static var configured = 0
    public private(set) static var marks = 0
    public static var installed: Bool { isInstalled }

    static var isOn: Bool { isInstalled && !BitTextView.rendersAsBefore }

    /// Adds the override, once. False (and nothing changes) when UIKit has no such class,
    /// or its views don't say which fragment they show.
    @discardableResult
    static func install() -> Bool {
        guard !attempted else { return isInstalled }
        attempted = true
        guard let cls = NSClassFromString("_UITextLayoutFragmentView"), cls.isSubclass(of: UIView.self),
              cls.instancesRespond(to: fragmentSelector) else { return false }
        let selector = #selector(UIView.setNeedsDisplay as (UIView) -> () -> Void)
        guard let method = class_getInstanceMethod(cls, selector) else { return false }
        typealias Original = @convention(c) (UIView, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
        let block: @convention(block) (UIView) -> Void = { view in
            if shouldDrop(view) { return }
            original(view, selector)
        }
        let replacement = imp_implementationWithBlock(block)
        // On the fragment view's class only: an override if it inherits UIView's, its own method otherwise.
        if !class_addMethod(cls, selector, replacement, method_getTypeEncoding(method)) {
            method_setImplementation(method, replacement)
        }
        isInstalled = true
        return true
    }

    /// Something changed how fragments draw without making new fragments: every view draws
    /// once more, at its next mark (every viewport layout marks every view).
    static func invalidate() { generation += 1 }

    /// `invalidate()` from code that isn't isolated (TextKit's layout manager, the layout
    /// delegate's draw state). Draw state changes on the main actor only: off it, a debug
    /// build stops, and a release build invalidates on the main queue.
    nonisolated static func invalidateOnMain() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { invalidate() }
        } else {
            assertionFailure("fragment draw state changed off the main thread")
            DispatchQueue.main.async { invalidate() }
        }
    }

    /// Every view that shows `fragment` draws again, whatever it holds. With none to mark (the
    /// fragment isn't on screen, or its view isn't configured yet), every view draws at its
    /// next mark, so wherever the fragment shows next it is drawn.
    static func redraw(_ fragment: NSTextLayoutFragment) {
        var found = false
        for case let view as UIView in configuredFor.keyEnumerator().allObjects
        where configuredFor.object(forKey: view) === fragment && (view.value(forKey: fragmentKey) as AnyObject?) === fragment {
            found = true
            forcing = true
            view.setNeedsDisplay()
            forcing = false
        }
        if !found { invalidate() }
    }

    /// After the text view's `super` configured `fragment`'s surface: which of UIKit's views shows it now.
    static func didConfigure(_ fragment: NSTextLayoutFragment, in textView: UIView) {
        configured += 1
        guard isOn, let view = view(showing: fragment, under: textView, depth: 0) else { return }
        configuredFor.setObject(fragment, forKey: view)
    }

    private static func view(showing fragment: NSTextLayoutFragment, under parent: UIView, depth: Int) -> UIView? {
        for view in parent.subviews {
            let name = NSStringFromClass(type(of: view))
            guard name.hasPrefix("_UIText") else { continue }
            if view.responds(to: fragmentSelector) {
                if (view.value(forKey: fragmentKey) as AnyObject?) === fragment { return view }
            } else if depth < 3, let found = self.view(showing: fragment, under: view, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    /// A mark on a view that already holds the drawing of the fragment it shows is dropped.
    private static func shouldDrop(_ view: UIView) -> Bool {
        marks += 1
        guard isOn, !forcing, let fragment = configuredFor.object(forKey: view),
              (view.value(forKey: fragmentKey) as AnyObject?) === fragment else { return false }
        if let d = drawn.object(forKey: view), d.fragment === fragment, d.generation == generation, d.size == view.bounds.size,
           view.layer.contents != nil {
            dropped += 1
            return true
        }
        // It draws this fragment now, at this size.
        let d = drawn.object(forKey: view) ?? Drawn()
        d.fragment = fragment
        d.size = view.bounds.size
        d.generation = generation
        drawn.setObject(d, forKey: view)
        passed += 1
        return false
    }
}

/// The layout manager of the iPhone's text view: rendering attributes (find's highlights, the
/// marker fade) and a layout invalidated from outside change how fragments draw without making
/// new ones, so the kept drawings are let go, before the change.
nonisolated final class BitTextLayoutManager: NSTextLayoutManager {
    override func setRenderingAttributes(_ renderingAttributes: [NSAttributedString.Key: Any], for textRange: NSTextRange) {
        FragmentSurfaces.invalidateOnMain()
        super.setRenderingAttributes(renderingAttributes, for: textRange)
    }

    override func addRenderingAttribute(_ renderingAttribute: NSAttributedString.Key, value: Any?, for textRange: NSTextRange) {
        FragmentSurfaces.invalidateOnMain()
        super.addRenderingAttribute(renderingAttribute, value: value, for: textRange)
    }

    override func removeRenderingAttribute(_ renderingAttribute: NSAttributedString.Key, for textRange: NSTextRange) {
        FragmentSurfaces.invalidateOnMain()
        super.removeRenderingAttribute(renderingAttribute, for: textRange)
    }

    override func invalidateRenderingAttributes(for textRange: NSTextRange) {
        FragmentSurfaces.invalidateOnMain()
        super.invalidateRenderingAttributes(for: textRange)
    }

    /// A fragment laid out again may be the same object with other lines in it.
    override func invalidateLayout(for range: NSTextRange) {
        FragmentSurfaces.invalidateOnMain()
        super.invalidateLayout(for: range)
    }
}
#endif
