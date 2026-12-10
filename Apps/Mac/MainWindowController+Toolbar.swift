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

    /// Navigation leads; then the day's own controls; New Page, Aa and Share trail (Share last, as in Notes and Finder).
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.historyItemID, .flexibleSpace, Self.dayItemID,
         Self.dateItemID, Self.newPageItemID, Self.settingsItemID, Self.shareItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space, .flexibleSpace]
    }

    /// The toolbar's live item for `id` (never a Customize Toolbar palette copy).
    func toolbarItem(_ id: NSToolbarItem.Identifier) -> NSToolbarItem? {
        window?.toolbar?.items.first { $0.itemIdentifier == id }
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.historyItemID:
            // Always there, like Finder's: disabled with nowhere to go, so the title never shifts.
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
            return group
        case Self.dayItemID:
            // One glass capsule, like Calendar's: ‹ Today ›.
            let control = NSSegmentedControl(labels: ["", Place.todayTitle, ""], trackingMode: .momentary,
                                             target: self, action: #selector(dayStep(_:)))
            control.segmentStyle = .automatic
            control.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous Day"), forSegment: 0)
            control.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next Day"), forSegment: 2)
            for (i, tip) in ["Previous Day (⌥⌘[)", "Today (⌘T)", "Next Day (⌥⌘])"].enumerated() { control.setToolTip(tip, forSegment: i) }
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = control
            item.label = "Day"
            item.paletteLabel = "Previous Day, Today, Next Day"
            // Text only, or the overflow menu: the three commands.
            let menu = NSMenu()
            menu.addItem(withTitle: "Previous Day", action: #selector(previousDay(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: Place.todayTitle, action: #selector(goToday(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Next Day", action: #selector(nextDay(_:)), keyEquivalent: "").target = self
            let form = NSMenuItem(title: "Day", action: nil, keyEquivalent: "")
            form.submenu = menu
            item.menuFormRepresentation = form
            return item
        case Self.dateItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Go to Date"
            item.toolTip = "Go to Date (⇧⌘D)"
            item.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Go to Date")
            item.target = self
            item.action = #selector(goToDate(_:))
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
            return item
        case Self.shareItemID:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.label = "Share"
            item.toolTip = "Share this page"
            item.delegate = self
            return item
        default:
            return nil
        }
    }

    /// An item joining the toolbar (at launch, or dragged in from Customize Toolbar)
    /// takes the place's state at once, so it never shows the wrong state first.
    func toolbarWillAddItem(_ notification: Notification) {
        guard let item = notification.userInfo?["item"] as? NSToolbarItem else { return }
        applyToolbarState(to: item)
    }

    /// Which items the place shows. Enabled states come from validation
    /// (`validateToolbarItem`, `validateSegments`).
    func applyToolbarState(to item: NSToolbarItem) {
        let page = pageId.flatMap { App.store.summary($0) }
        let isDay = page?.kind == .daily || currentDay != nil
        switch item.itemIdentifier {
        case Self.dayItemID: item.isHidden = !isDay
        case Self.dateItemID: item.isHidden = !isDay && location != .journal
        case Self.settingsItemID: item.isHidden = location == .journal || location == .tasks || page?.kind == .search
        case Self.shareItemID: item.isEnabled = page != nil && page?.kind != .template && page?.kind != .search
        default: break
        }
    }

    /// Back/Forward's and ‹ Today ›'s segments: Back or Forward with somewhere to go,
    /// Today dimmed while today shows.
    func validateSegments(in toolbar: NSToolbar) {
        for item in toolbar.items {
            switch item.itemIdentifier {
            case Self.historyItemID:
                guard let group = item as? NSToolbarItemGroup, group.subitems.count == 2 else { continue }
                if group.subitems[0].isEnabled != canGoBack { group.subitems[0].isEnabled = canGoBack }
                if group.subitems[1].isEnabled != canGoForward { group.subitems[1].isEnabled = canGoForward }
            case Self.dayItemID:
                guard let control = item.view as? NSSegmentedControl, control.segmentCount == 3 else { continue }
                if control.isEnabled(forSegment: 1) == isOnToday { control.setEnabled(!isOnToday, forSegment: 1) }
            default: break
            }
        }
    }

    /// The toolbar's Share: the open page as a Markdown file (and its share link, when it has one).
    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        guard let id = pageId else { return [] }
        editor.saveNow()
        return PageShare.items(id)
    }
}

/// The main window's toolbar: each validation pass (the window validates its toolbar as it
/// updates) also sets which segments of Back/Forward and ‹ Today › can be used, rather
/// than setting them by hand after each move.
final class MainToolbar: NSToolbar {
    var validateSegments: ((NSToolbar) -> Void)?

    override func validateVisibleItems() {
        super.validateVisibleItems()
        validateSegments?(self)
    }
}
