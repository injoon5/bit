#if os(iOS)
import UIKit
import ObjectiveC

/// Keeps UIKit from drawing every paragraph on screen again on every scroll step.
///
/// On iOS 27 a text view shows each layout fragment in a view of its own
/// (`_UITextLayoutFragmentView`) and keeps those views while their fragments stay in the
/// viewport. But every viewport layout, so every scroll step, marks each of them for display
/// again, whether or not anything about it changed: 9 to 13 paragraphs drawn into fresh
/// backing stores per step, most of a scroll step's time (9.7 ms on the 20,000-word note,
/// against the 8.33 ms a frame has). A stock text view does the same.
///
/// A view that already holds the drawing of the very fragment it is being configured for, at
/// the size it has, doesn't need that mark. This drops it, and only it:
///
/// - only for a view `BitTextView` has just seen UIKit configure for that fragment, and that
///   still says it shows it;
/// - only if the view last drew this same fragment object (a fragment whose text, attributes
///   or layout changed is a new object), at this size, and still has its drawing;
/// - never the editor's own redraw of an arrived image (`redraw(_:)`);
/// - never across something that changes how a fragment draws without making a new one
///   (light and dark, the tint, rendering attributes, the spelling marks showing):
///   `invalidate()` makes everything draw once more.
///
/// The hook is an override of `setNeedsDisplay` added to that one private class. If the class
/// isn't there, or UIKit marks its views some other way, nothing is dropped and the text view
/// behaves as stock.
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

    /// Something changed how fragments draw without making new fragments: every view draws once more.
    static func invalidate() { generation += 1 }

    /// Draws a fragment's view again whatever it holds (an image arrived, a step of its fade).
    static func redraw(_ view: UIView) {
        forcing = true
        view.setNeedsDisplay()
        forcing = false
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

/// The layout manager of the iPhone's text view: rendering attributes (find's highlights) and a
/// layout invalidated from outside change how fragments draw without making new ones, so the
/// kept drawings are let go.
nonisolated final class BitTextLayoutManager: NSTextLayoutManager {
    private func changed() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { FragmentSurfaces.invalidate() }
        } else {
            DispatchQueue.main.async { FragmentSurfaces.invalidate() }
        }
    }

    override func setRenderingAttributes(_ renderingAttributes: [NSAttributedString.Key: Any], for textRange: NSTextRange) {
        changed()
        super.setRenderingAttributes(renderingAttributes, for: textRange)
    }

    override func addRenderingAttribute(_ renderingAttribute: NSAttributedString.Key, value: Any?, for textRange: NSTextRange) {
        changed()
        super.addRenderingAttribute(renderingAttribute, value: value, for: textRange)
    }

    override func removeRenderingAttribute(_ renderingAttribute: NSAttributedString.Key, for textRange: NSTextRange) {
        changed()
        super.removeRenderingAttribute(renderingAttribute, for: textRange)
    }

    override func invalidateRenderingAttributes(for textRange: NSTextRange) {
        changed()
        super.invalidateRenderingAttributes(for: textRange)
    }

    /// A fragment laid out again may be the same object with other lines in it.
    override func invalidateLayout(for range: NSTextRange) {
        changed()
        super.invalidateLayout(for: range)
    }
}
#endif
