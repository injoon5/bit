import AppKit

/// No AI. `writingToolsBehavior = .none` keeps Writing Tools out of
/// the text view's context menu, but AppKit still injects a Writing Tools
/// submenu into the Edit menu (macOS 27.3). Remove it whenever the
/// menu is about to show. Matches on the items' selectors, not on titles.
final class EditMenuCleaner: NSObject, NSMenuDelegate {
    static let shared = EditMenuCleaner()

    func menuNeedsUpdate(_ menu: NSMenu) { Self.strip(menu) }

    static func strip(_ menu: NSMenu) {
        for item in menu.items.reversed() where isWritingTools(item) {
            menu.removeItem(item)
        }
        // Drop separators left doubled or dangling.
        var previousWasSeparator = true
        for item in menu.items {
            if item.isSeparatorItem && previousWasSeparator { menu.removeItem(item) } else { previousWasSeparator = item.isSeparatorItem }
        }
        if let last = menu.items.last, last.isSeparatorItem { menu.removeItem(last) }
    }

    private static func isWritingTools(_ item: NSMenuItem) -> Bool {
        if let action = item.action, NSStringFromSelector(action).localizedCaseInsensitiveContains("writingtools") { return true }
        // The submenu AppKit puts in the Edit menu is filled only when it opens (empty here):
        // it is known by its identifier (macOS 27.3: `…SubmenuIdentifierWritingTools`).
        if item.identifier?.rawValue.localizedCaseInsensitiveContains("writingtools") == true { return true }
        guard let sub = item.submenu, !sub.items.isEmpty else { return false }
        return sub.items.contains { $0.action.map { NSStringFromSelector($0).localizedCaseInsensitiveContains("writingtools") } ?? false }
    }
}
