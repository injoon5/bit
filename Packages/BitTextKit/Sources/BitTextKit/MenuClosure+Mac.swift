#if os(macOS)
import AppKit

/// Menu items that run a closure (kept in `representedObject`).
public final class MenuClosure: NSObject {
    static let shared = MenuClosure()
    final class Box: NSObject { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run } }
    public static func item(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = shared
        item.representedObject = Box(handler)
        return item
    }
    @objc func run(_ sender: NSMenuItem) { (sender.representedObject as? Box)?.run() }
}
#endif
