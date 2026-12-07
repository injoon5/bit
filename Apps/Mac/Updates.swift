import AppKit
import Sparkle

/// bit ▸ Check for Updates…: Sparkle, reading `SUFeedURL` (the appcast on GitHub Releases)
/// and checking each download's EdDSA signature against `SUPublicEDKey`. GitHub is the only
/// contact. A Debug build or a scratch launch (`-BitDatabase`) never starts the updater, so it
/// never checks; the menu item is then disabled.
enum Updates {
    private static var controller: SPUStandardUpdaterController?

    static var isEnabled: Bool {
        #if DEBUG
        false
        #else
        !LaunchOptions.current.isScratch
        #endif
    }

    static func install() {
        guard isEnabled else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }

    static func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(Target.checkForUpdates(_:)), keyEquivalent: "")
        item.target = Target.shared
        return item
    }

    /// The item's target: enabled while the updater can check (not mid-check, not in a Debug build).
    private final class Target: NSObject, NSMenuItemValidation {
        static let shared = Target()
        @objc func checkForUpdates(_ sender: Any?) { Updates.controller?.checkForUpdates(sender) }
        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { Updates.controller?.updater.canCheckForUpdates ?? false }
    }
}
