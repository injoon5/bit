import AppKit
import BitKit
import UniformTypeIdentifiers

extension SidebarViewController {
    // MARK: - Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let i = outline.item(atRow: outline.clickedRow) as? Item, let id = i.pageId else { clickedPageId = nil; return }
        fill(menu, for: id)
    }

    /// The right-click menu's titles for a page (`-BitShow sidebarmenu`, menus can't be drawn).
    func menuTitles(for id: String) -> String {
        let menu = NSMenu()
        fill(menu, for: id)
        clickedPageId = nil
        return menu.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.submenu.map { " ▸ (\($0.items.count))" } ?? "") }.joined(separator: ", ")
    }

    func fill(_ menu: NSMenu, for id: String) {
        guard let summary = tree.all[id] else { clickedPageId = nil; return }
        clickedPageId = id
        if summary.kind == .search {
            // A saved search: open, its name and query, pin, trash. Each is also in the File menu.
            menu.addItem(withTitle: "Open in New Tab", action: #selector(MainWindowController.openInNewTab(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Open in New Window", action: #selector(openInNewWindowMenu(_:)), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Rename…", action: #selector(rename(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Edit Query…", action: #selector(MainWindowController.editSearchQuery(_:)), keyEquivalent: "")
            menu.addItem(withTitle: summary.pinned ? "Unpin" : "Pin", action: #selector(togglePin(_:)), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Move to Trash", action: #selector(MainWindowController.trashPage(_:)), keyEquivalent: "")
            return
        }
        // Three groups (HIG): open and new; the page itself; the Trash. Each
        // command is also in the File menu, under the same name.
        menu.addItem(withTitle: "Open in New Tab", action: #selector(MainWindowController.openInNewTab(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Open in New Window", action: #selector(openInNewWindowMenu(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open in Split View", action: #selector(MainWindowController.openInSplitView(_:)), keyEquivalent: "")
        // Open on <Device>, while one is near.
        for item in Nearby.items(pageId: id, line: nil) { menu.addItem(item) }
        if summary.kind == .note || summary.kind == .collection {
            menu.addItem(withTitle: "New Subpage", action: #selector(MainWindowController.newSubpage(_:)), keyEquivalent: "")
        }
        menu.addItem(.separator())
        if summary.kind != .daily {
            // The window's Rename… and Icon & Color…: they show the sidebar (and the row) first, for a page shown elsewhere too.
            menu.addItem(withTitle: "Rename…", action: #selector(MainWindowController.renamePage(_:)), keyEquivalent: "")
            let move = NSMenuItem(title: "Move To", action: nil, keyEquivalent: "")
            let moveMenu = NSMenu(title: "Move To")
            for item in MoveToMenuDelegate.items(moving: summary, target: nil) { moveMenu.addItem(item) }
            move.submenu = moveMenu
            menu.addItem(move)
            menu.addItem(withTitle: "Duplicate", action: #selector(MainWindowController.duplicatePage(_:)), keyEquivalent: "")
        }
        menu.addItem(withTitle: summary.pinned ? "Unpin" : "Pin", action: #selector(togglePin(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Icon & Color…", action: #selector(MainWindowController.showIconPicker(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Copy Page Link", action: #selector(MainWindowController.copyPageLink(_:)), keyEquivalent: "")
        menu.addItem(PageShare.menuItem(id))
        menu.addItem(withTitle: "Export as Markdown…", action: #selector(MainWindowController.exportMarkdown(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Move to Trash", action: #selector(MainWindowController.trashPage(_:)), keyEquivalent: "")
    }

    /// The page menu for a page shown elsewhere in the window (its subpages
    /// under the text, a saved search's results): the same items, acting on
    /// that page until the menu closes.
    func pageMenu(for id: String) -> NSMenu? {
        guard tree.all[id] != nil else { return nil }
        let menu = NSMenu()
        menu.delegate = PageMenuCloser.shared
        PageMenuCloser.shared.sidebar = self
        fill(menu, for: id)
        return menu
    }

    /// The page menu's items, for a list that keeps its own menu (a saved
    /// search's rows); it calls `pageMenuClosed` when that menu closes.
    func pageMenuItems(for id: String) -> [NSMenuItem] {
        guard let menu = pageMenu(for: id) else { return [] }
        let items = menu.items
        menu.removeAllItems()
        return items
    }

    func pageMenuClosed() {
        // Actions run after the menu closes; clear the clicked page on the next turn.
        DispatchQueue.main.async { [weak self] in self?.clickedPageId = nil }
    }

    func menuDidClose(_ menu: NSMenu) { pageMenuClosed() }

    @objc private func openInNewWindowMenu(_ sender: Any?) {
        if let id = clickedPageId { onOpenInNewWindow?(id) }
    }

    @objc private func togglePin(_ sender: Any?) {
        guard let id = clickedPageId, let s = tree.all[id] else { return }
        setPinned(id, !s.pinned)
    }

    /// Pins or unpins from the sidebar: the row slides between the pinned rows and its place.
    func setPinned(_ id: String, _ on: Bool) {
        animateNextChange = true
        Task { try? await App.store.setPinned(id, on) }
        // If the change never comes (it was already so), the next unrelated one doesn't animate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.animateNextChange = false }
    }

    func showIconPicker(for id: String) {
        for a in tree.ancestors(of: id) { if let i = cache[a.id] { outline.expandItem(i) } }
        guard let row = rowFor(id), let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = IconPickerViewController(pageId: id)
        popover.show(relativeTo: cell.bounds, of: cell, preferredEdge: .maxX)
    }

    func rowFor(_ id: String) -> Int? {
        (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Item)?.pageId == id && !((outline.item(atRow: $0) as? Item)?.key.hasPrefix("pin:") ?? true) }
            ?? (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Item)?.pageId == id }
    }

    // MARK: - Keyboard and the window's page commands

    /// The selected row's page (File menu commands while the sidebar has the focus).
    var selectedPageId: String? { (outline.item(atRow: outline.selectedRow) as? Item)?.pageId }

    /// Return on a page row: rename it (Finder).
    func renameSelected() {
        guard let id = selectedPageId, tree.all[id]?.kind != .daily else { NSSound.beep(); return }
        beginRename(id)
    }

    /// Delete or ⌘⌫ on a page row: Move to Trash (the Trash window puts it back).
    func trashSelected() {
        guard let id = selectedPageId, tree.all[id]?.kind != .template else { NSSound.beep(); return }
        onTrash?(id)
    }

    /// Opens a page's row (and its parents), so its subpages show.
    func expand(_ id: String) {
        setExpanded(id, true)
        for a in tree.ancestors(of: id) { if let i = cache[a.id] { outline.expandItem(i) } }
        if let i = cache[id] { outline.expandItem(i) }
    }

    // MARK: - Rename (inline, stock text field editing)

    @objc private func rename(_ sender: Any?) {
        if let id = clickedPageId { beginRename(id) }
    }

    /// Starts renaming a page's row in place. False when it has no row here.
    @discardableResult
    func beginRename(_ id: String) -> Bool {
        for a in tree.ancestors(of: id) { if let i = cache[a.id] { outline.expandItem(i) } }
        guard let row = rowFor(id),
              let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return false }
        outline.scrollRowToVisible(row)
        renamingId = id
        field.isEditable = true
        field.stringValue = tree.all[id]?.title ?? ""
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
        return true
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let id = renamingId else { return }
        field.isEditable = false
        renamingId = nil
        let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let movement = (obj.userInfo?["NSTextMovement"] as? Int) ?? 0
        if movement != NSTextMovement.cancel.rawValue, title != tree.all[id]?.title {
            Task { try? await App.store.rename(id, to: title) }
        } else {
            field.stringValue = tree.all[id]?.displayTitle ?? ""
        }
        if pendingReload { pendingReload = false; reload() }
        // Return or Esc leave the focus on the row, as in Finder.
        if movement == NSTextMovement.return.rawValue || movement == NSTextMovement.cancel.rawValue {
            view.window?.makeFirstResponder(outline)
        }
    }
}
