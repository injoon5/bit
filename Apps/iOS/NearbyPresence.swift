import UIKit
import BitKit

/// Presence on the iPhone (M9-4): while a nearby device of this vault is
/// connected, the page menu offers **Open on <Device>** (the name that device
/// has in Settings ▸ Devices), which sends it an `open` signal. Nothing else
/// shows that a device is near (§0.3).
@MainActor
enum NearbyPresence {
    /// The page menu's items, one per connected device (usually none or one).
    static func menuItems(pageId: String, from vc: UIViewController) -> [UIMenuElement] {
        let pc = PeerController.shared
        return pc.peers.map { peer in
            let name = pc.name(of: peer)
            return UIAction(title: "Open on \(name)", image: UIImage(systemName: symbol(for: name))) { [weak vc] _ in
                let editor = vc as? EditorViewController
                let line = editor?.pageId == pageId && editor?.isViewLoaded == true ? editor?.textView.currentLine : nil
                pc.open(page: pageId, line: line, on: peer)
            }
        }
    }

    /// The device's kind as its name tells it (a peer of an iPhone is almost always a Mac).
    private static func symbol(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("ipad") { return "ipad" }
        if n.contains("iphone") { return "iphone" }
        if n.contains("imac") || n.contains("mac mini") || n.contains("mac studio") || n.contains("mac pro") { return "desktopcomputer" }
        return "laptopcomputer"
    }
}
