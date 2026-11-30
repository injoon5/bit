import UIKit
import BitKit

/// Presence on the iPhone (M9-4): while a nearby device of this vault is
/// connected, the page menu offers **Open on <Device>** (the name that device
/// has in Settings ▸ Devices), which sends it an `open` signal. Nothing else
/// shows that a device is near (§0.3).
@MainActor
enum NearbyPresence {
    /// The connected nearby device, if any: its name and SF Symbol.
    static var peer: (name: String, symbol: String)? { nil }

    /// Open on <Device>: the page, and the line you're at when it's the editor's.
    static func open(_ pageId: String, line: Int?) {}

    /// The page menu's item, only while a peer is connected.
    static func menuItems(pageId: String, from vc: UIViewController) -> [UIMenuElement] {
        guard let peer else { return [] }
        return [UIAction(title: "Open on \(peer.name)", image: UIImage(systemName: peer.symbol)) { [weak vc] _ in
            let editor = vc as? EditorViewController
            open(pageId, line: editor?.pageId == pageId && editor?.isViewLoaded == true ? editor?.textView.currentLine : nil)
        }]
    }
}
