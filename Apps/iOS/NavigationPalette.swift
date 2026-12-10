import UIKit

/// The navigation bar's bottom palette: a row under the title that shares the
/// bar's glass and scroll edge effect and stays put while the content scrolls
/// (Photos', Reminders' and Fitness's segmented rows). Private UIKit
/// (`_UINavigationBarPalette initWithContentView:`,
/// `-[UINavigationItem _setBottomPalette:]`): every name is checked before
/// it's used, and false means it isn't there, so the caller keeps its own row.
@MainActor
enum NavigationPalette {
    /// Puts `content` under `item`'s title, `height` tall.
    static func install(_ content: UIView, height: CGFloat, in item: UINavigationItem) -> Bool {
        let setPalette = NSSelectorFromString("_setBottomPalette:")
        let initialize = NSSelectorFromString("initWithContentView:")
        guard item.responds(to: setPalette),
              let paletteClass = NSClassFromString("_UINavigationBarPalette") as? UIView.Type,
              paletteClass.instancesRespond(to: initialize),
              let imp = class_getMethodImplementation(paletteClass, initialize) else { return false }
        content.frame = CGRect(x: 0, y: 0, width: max(content.bounds.width, 320), height: height)
        content.autoresizingMask = [.flexibleWidth]
        // `alloc`'s +1 goes to init (which consumes it) and comes back as init's own +1.
        typealias Initialize = @convention(c) (AnyObject, Selector, UIView) -> Unmanaged<UIView>?
        guard let allocated = (paletteClass as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let palette = unsafeBitCast(imp, to: Initialize.self)(allocated, initialize, content)?.takeRetainedValue()
        else { return false }
        if palette.responds(to: NSSelectorFromString("setPreferredHeight:")) {
            palette.setValue(height, forKey: "preferredHeight")
        }
        _ = item.perform(setPalette, with: palette)
        return true
    }
}

/// A view that says when it laid out (a palette's content is sized by the bar).
final class LayoutReportingView: UIView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}
