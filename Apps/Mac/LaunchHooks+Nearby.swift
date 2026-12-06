import AppKit
import BitKit

/// Nearby and Handoff checks on a scratch store signed in to `wrangler dev` (no clicks, no system events).
extension LaunchHooks {
    /// `-BitShow nearby`: once a device is connected (up to 30 s), logs the sidebar menu and
    /// the File menu's Open on <Device> items for the open page, then sends that device an
    /// `open` for the page at line 2 (`BITCHECK nearby: …`). The other instance logs what it
    /// opened (`-BitSyncLog`).
    /// `-BitShow handoff`: logs the window's Handoff activity (type and what it carries).
    static func showNearby(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "nearby":
            Task { @MainActor in
                for _ in 0..<300 where PeerController.shared.peers.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
                guard let peer = PeerController.shared.peers.first, let id = wc.pageId else {
                    benchLog("BITCHECK nearby: no device connected")
                    return
                }
                benchLog("BITCHECK nearby: sidebar menu: \(wc.sidebar.menuTitles(for: id))")
                let file = NSApp.mainMenu?.item(withTitle: "File")?.submenu
                if let file { Nearby.FileMenuDelegate.shared.menuNeedsUpdate(file) }
                let titles = file?.items.filter { $0.tag == Nearby.fileMenuTag }.map(\.title) ?? []
                benchLog("BITCHECK nearby: File menu: \(titles)")
                PeerController.shared.open(page: id, line: 2, on: peer)
                benchLog("BITCHECK nearby: sent open \(id) line 2 to \(PeerController.shared.name(of: peer))")
            }
            return true
        case "handoff":
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                let a = wc.userActivity
                if let a { wc.updateUserActivityState(a) }
                benchLog("BITCHECK handoff: \(a?.activityType ?? "none") \(a?.title ?? "") \(a?.userInfo ?? [:])")
            }
            return true
        default:
            return false
        }
    }
}
