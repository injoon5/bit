#if os(macOS)
import AppKit
import BitKit

// The collection pane's menus: the rows' right-click menu, and the sort, filter and header menus.
extension MacCollectionPane {
    // MARK: - Rows' right-click menu (the sidebar's, in the same order)

    func rowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        rowMenus.append(menu)
        return menu
    }

    /// The row under the right-click in whichever view shows.
    private func clickedRowId() -> String? {
        if current.kind == .gallery {
            let p = gallery.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            guard let path = gallery.indexPathForItem(at: p), path.section < sections.count, path.item < sections[path.section].rows.count else { return nil }
            return sections[path.section].rows[path.item].id
        }
        let i = current.kind == .list ? list.clickedRow : table.clickedRow
        return i >= 0 && i < items.count ? items[i].row?.id : nil
    }

    private func fillRowMenu(_ menu: NSMenu) {
        menuRow = clickedRowId()
        guard menuRow != nil else { return }
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        add("Open", #selector(menuOpenRow))
        if Self.openInNewWindow != nil { add("Open in New Window", #selector(menuOpenRowInNewWindow)) }
        menu.addItem(.separator())
        add("Copy Page Link", #selector(menuCopyRowLink))
        menu.addItem(.separator())
        add("Move to Trash", #selector(menuTrashRow))
    }

    @objc private func menuOpenRow() { if let id = menuRow { onOpen?(id) } }
    @objc private func menuOpenRowInNewWindow() { if let id = menuRow { Self.openInNewWindow?(id) } }

    @objc private func menuCopyRowLink() {
        guard let id = menuRow, let r = rows.first(where: { $0.id == id }) else { return }
        // (rows: every page the view shows, grouped or not)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PageLink.markdown(id: id, title: r.displayTitle), forType: .string)
        Self.didCopyLink?(window)
    }

    @objc private func menuTrashRow() {
        guard let id = menuRow, let store = CollectionSupport.store else { return }
        if let trash = Self.trash { return trash(id) }
        Task { try? await store.trash(id) }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        if rowMenus.contains(where: { $0 === menu }) {
            menu.removeAllItems()
            fillRowMenu(menu)
            return
        }
        guard let snap else { return }
        var items: [CollectionSupport.MenuItem] = []
        if menu === bar.menu {
            items = [.init("Open \(collectionTitle)", symbol: "arrow.up.right.square") { [weak self] in self?.openCollection() }, .separator]
            // The row template: New starts a row from it.
            items += CollectionSupport.templateMenu(snap.context, hasTemplate: snap.hasTemplate) { [weak self] id in self?.onOpen?(id) }
            if let remove = onRemove { items += [.init("", inline: true), .init("Remove from Page", symbol: "trash", destructive: true) { remove() }] }
        } else if menu === sortButton.menu { items = CollectionSupport.sortMenu(snap.context, view: current) }
        else if menu === groupButton.menu { items = CollectionSupport.groupMenu(snap.context, view: current) }
        else if menu === viewsButton.menu || menu === switcher.menu { items = viewsMenu(snap, overflow: menu === viewsButton.menu) }
        else if menu === dateButton.menu {
            // Several date properties: which one places rows on the calendar (the view's own `dateKey`).
            let chosen = CollectionQuery.calendarDate(current, schema: snap.schema)?.key
            let view = current, ctx = snap.context
            items = snap.schema.filter { $0.type == .date }.map { def in
                .init(def.name, symbol: "calendar", checked: def.key == chosen) {
                    var v = view
                    v.dateKey = def.key
                    CollectionSupport.save(v, in: ctx)
                }
            }
        }
        else if menu === table.headerView?.menu {
            let c = table.headerView.map { $0.column(at: $0.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) } ?? -1
            if c > 0, c < table.tableColumns.count, let def = columns.first(where: { $0.key == table.tableColumns[c].identifier.rawValue }) {
                items = CollectionSupport.propertyMenu(def, in: snap.context, view: current, ask: ask)
            }
            items += [.separator] + CollectionSupport.addPropertyMenu(snap.context, ask: ask).map { var m = $0; m.title = "Add \($0.title) Property"; return m }
        }
        let built = CollectionSupport.nsMenu(items)
        let keepTitle = (menu === sortButton.menu || menu === groupButton.menu || menu === dateButton.menu || menu === viewsButton.menu) ? menu.items.first : nil
        menu.removeAllItems()
        if let keepTitle { menu.addItem(keepTitle) }       // a pull-down's first item is its title
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    /// The views' menu: the views that don't fit in the switcher, then
    /// New View, and Rename, Duplicate, Delete and Move for the current one.
    func viewsMenu(_ snap: CollectionSnapshot, overflow: Bool) -> [CollectionSupport.MenuItem] {
        let ctx = snap.context, view = current
        var items: [CollectionSupport.MenuItem] = []
        let hidden = snap.views.filter { !switcherViews.contains($0.id) }
        if overflow, !hidden.isEmpty {
            items += hidden.map { v in .init(v.title, symbol: v.kind.symbol, checked: v.id == view.id) { [weak self] in self?.switchTo(v.id) } }
            items.append(.separator)
        }
        let isBlock = fixedViewId != nil
        items.append(.init("New View", symbol: "plus", children: CollectionView.Kind.allCases.map { kind in
            .init(kind.title, symbol: kind.symbol) { [weak self] in
                let (views, new) = CollectionViews.adding(kind, to: ctx.views)
                CollectionSupport.saveViews(views, in: ctx)
                if isBlock { self?.onChangeView?(new.id) } else { CollectionSupport.setCurrentViewId(new.id, for: ctx.pageId) }
            }
        }))
        items += CollectionSupport.viewMenu(view, in: ctx, ask: ask)
        if let i = snap.views.firstIndex(where: { $0.id == view.id }), snap.views.count > 1 {
            items.append(.separator)
            items.append(.init("Move View Left", action: i > 0 ? { CollectionSupport.moveView(from: i, to: i - 1, in: ctx) } : nil))
            items.append(.init("Move View Right", action: i + 1 < snap.views.count ? { CollectionSupport.moveView(from: i, to: i + 1, in: ctx) } : nil))
        }
        return items
    }
}
#endif
