import AppKit
import BitKit
import BitTextKit

extension MainWindowController {
    // MARK: - Toolbar

    static let settingsItemID = NSToolbarItem.Identifier("bit.settings")
    static let historyItemID = NSToolbarItem.Identifier("bit.history")
    static let dayItemID = NSToolbarItem.Identifier("bit.day")
    static let dateItemID = NSToolbarItem.Identifier("bit.goToDate")
    static let newPageItemID = NSToolbarItem.Identifier("bit.newPage")
    static let shareItemID = NSToolbarItem.Identifier("bit.share")
    static let searchItemID = NSToolbarItem.Identifier("bit.search")

    /// Navigation leads; then the day's own controls; New Page, Aa and Share trail (Share last, as in Notes and Finder).
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.historyItemID, .flexibleSpace, Self.dayItemID,
         Self.dateItemID, Self.newPageItemID, Self.settingsItemID, Self.shareItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [Self.searchItemID, .space, .flexibleSpace]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.historyItemID:
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [
                NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")!,
                NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")!,
            ], selectionMode: .momentary, labels: ["Back", "Forward"], target: self, action: #selector(history(_:)))
            group.label = "Back/Forward"
            group.paletteLabel = "Back/Forward"
            group.toolTip = "See pages you viewed before"
            group.subitems.first?.toolTip = "Back (⌘[)"
            group.subitems.last?.toolTip = "Forward (⌘])"
            group.controlRepresentation = .expanded
            // Like Finder: navigation sits at the leading edge, before the title.
            group.isNavigational = true
            historyItem = group
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return group
        case Self.dayItemID:
            // One glass capsule of three buttons, like Back/Forward: ‹ Today ›.
            func button(_ itemId: String, image: String?, title: String, tip: String, action: Selector) -> NSToolbarItem {
                let item = NSToolbarItem(itemIdentifier: .init(itemId))
                if let image { item.image = NSImage(systemSymbolName: image, accessibilityDescription: title) } else { item.title = title }
                item.label = title
                item.toolTip = tip
                item.target = self
                item.action = action
                return item
            }
            let group = NSToolbarItemGroup(itemIdentifier: id)
            group.subitems = [
                button("bit.day.previous", image: "chevron.left", title: "Previous Day", tip: "Previous Day (⌥⌘[)", action: #selector(previousDay(_:))),
                button("bit.day.today", image: nil, title: Place.todayTitle, tip: "Today (⌘T)", action: #selector(goToday(_:))),
                button("bit.day.next", image: "chevron.right", title: "Next Day", tip: "Next Day (⌥⌘])", action: #selector(nextDay(_:))),
            ]
            group.label = "Day"
            group.paletteLabel = "Previous Day, Today, Next Day"
            group.controlRepresentation = .expanded
            dayItem = group
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return group
        case Self.dateItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Go to Date"
            item.toolTip = "Go to Date (⇧⌘D)"
            // A button of its own, so the calendar can hang from it.
            let button = NSButton(image: NSImage(systemSymbolName: "calendar", accessibilityDescription: "Go to Date")!,
                                  target: self, action: #selector(goToDate(_:)))
            button.bezelStyle = .toolbar
            item.view = button
            dateItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return item
        case Self.newPageItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "New Page"
            item.toolTip = "New Page (⌘N)"
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "New Page")
            item.target = self
            item.action = #selector(newPage(_:))
            return item
        case Self.settingsItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Page Settings"
            item.paletteLabel = "Page Settings"
            item.toolTip = "Font, width and sharing for this page"
            item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Page Settings")
            item.target = self
            item.action = #selector(showPageSettings(_:))
            settingsItem = item
            return item
        case Self.shareItemID:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.label = "Share"
            item.toolTip = "Share this page"
            item.delegate = self
            shareItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return item
        case Self.searchItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Open Quickly"
            item.toolTip = "Open Quickly (⌘O)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Open Quickly")
            item.target = AppDelegate.shared
            item.action = #selector(AppDelegate.openQuickly(_:))
            return item
        default:
            return nil
        }
    }

    /// The toolbar's Share: the open page as a Markdown file (and its share link, when it has one).
    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        guard let id = pageId else { return [] }
        editor.saveNow()
        return PageShare.items(id)
    }
}
