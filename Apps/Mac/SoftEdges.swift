import AppKit
import ObjectiveC

/// Every scroll edge that content scrolls under is soft: the content fades and
/// blurs into the toolbar or title bar, never a hard band (the owner: "ignore
/// HIG for edge blur and use it where needed. no hard edges").
///
/// On macOS 27 the automatic style turns hard wherever a window shows its
/// title, and a split item's or title bar accessory's
/// `preferredScrollEdgeEffectStyle = .soft` no longer changes that in a window
/// with a toolbar: the scroll view's own edge ("pocket") stays automatic and
/// shows its hard backing. SwiftUI's `.scrollEdgeEffectStyle(.soft)` sets that
/// edge's style on its scroll view, so each `NSScrollView` gets the same as it
/// joins a window: the main window's panes and sidebar, Trash, Markdown
/// viewer windows, with nothing to remember per window. An edge nothing
/// covers has no pocket, so a scroll view with nothing over it looks the same.
///
/// Private AppKit (`-[NSScrollView setScrollPocketStyle:onEdge:]`, style 1 is
/// soft as SwiftUI sets it, edge 0 the top and 1 the bottom): checked before
/// every call; without it nothing changes and the accessories' public soft
/// style still asks for the same.
@MainActor
enum SoftEdges {
    private static var installed = false
    private static let setStyle = NSSelectorFromString("setScrollPocketStyle:onEdge:")
    private static let getStyle = NSSelectorFromString("scrollPocketStyleOnEdge:")
    private static let soft = 1

    static func install() {
        guard !installed else { return }
        installed = true
        let cls: AnyClass = NSScrollView.self
        guard cls.instancesRespond(to: setStyle), cls.instancesRespond(to: getStyle) else { return }
        let original = #selector(NSView.viewDidMoveToWindow)
        let replacement = #selector(NSScrollView.bit_softEdgesViewDidMoveToWindow)
        guard let originalMethod = class_getInstanceMethod(cls, original),
              let replacementMethod = class_getInstanceMethod(cls, replacement) else { return }
        // NSScrollView's own viewDidMoveToWindow, or NSView's inherited one: added to
        // NSScrollView first, so NSView's (every view's) is never swapped.
        if class_addMethod(cls, original, method_getImplementation(replacementMethod), method_getTypeEncoding(replacementMethod)) {
            class_replaceMethod(cls, replacement, method_getImplementation(originalMethod), method_getTypeEncoding(originalMethod))
        } else {
            method_exchangeImplementations(originalMethod, replacementMethod)
        }
    }

    /// Soft top and bottom edges (set only when they differ).
    static func apply(to scrollView: NSScrollView) {
        guard scrollView.responds(to: setStyle), scrollView.responds(to: getStyle) else { return }
        typealias Get = @convention(c) (AnyObject, Selector, Int) -> Int
        typealias Set = @convention(c) (AnyObject, Selector, Int, Int) -> Void
        let get = unsafeBitCast(scrollView.method(for: getStyle), to: Get.self)
        let set = unsafeBitCast(scrollView.method(for: setStyle), to: Set.self)
        for edge in [0, 1] where get(scrollView, getStyle, edge) != soft {
            set(scrollView, setStyle, soft, edge)
        }
    }
}

extension NSScrollView {
    /// Swapped with `viewDidMoveToWindow` (`SoftEdges.install`): this calls the original.
    @objc fileprivate func bit_softEdgesViewDidMoveToWindow() {
        bit_softEdgesViewDidMoveToWindow()
        if window != nil { SoftEdges.apply(to: self) }
    }
}
