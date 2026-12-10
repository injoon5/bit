import UIKit
import BitKit
import BitTextKit

/// The collection screen's toolbar items that change with the view.
struct CollectionBarItems {
    let sort: UIBarButtonItem
    let filter: UIBarButtonItem
    let group: UIBarButtonItem
    let showBy: UIBarButtonItem
}

extension CollectionViewController {
    // MARK: - Bars

    /// The bars' items, made once (`viewDidLoad`); a store change only updates
    /// them in place (`updateBars`), so their glass never rebuilds or flickers
    /// and an open menu stays open. Menus are read when they open.
    func makeBars() -> CollectionBarItems {
        let sort = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: deferredMenu(title: "Sort By") { ctx, view, _ in
            CollectionSupport.uiMenu(CollectionSupport.sortMenu(ctx, view: view), title: "Sort By").children
        })
        sort.accessibilityLabel = "Sort"
        sort.identifier = "bit.collection.sort"
        // Filters: the sheet; the button is filled while any are on.
        let filter = UIBarButtonItem(image: UIImage(systemName: "line.3.horizontal.decrease"),
                                     primaryAction: UIAction { [weak self] _ in self?.showFilters() })
        filter.identifier = "bit.collection.filter"
        // Group By, next to Sort and Filter; a calendar doesn't group.
        let group = UIBarButtonItem(image: UIImage(systemName: "rectangle.3.group"), menu: deferredMenu(title: "Group By") { ctx, view, _ in
            CollectionSupport.uiMenu(CollectionSupport.groupMenu(ctx, view: view), title: "Group By").children
        })
        group.accessibilityLabel = "Group By"
        group.identifier = "bit.collection.group"
        // Calendar: which date property places the rows (when there's a choice), in Group's place.
        let showBy = UIBarButtonItem(image: UIImage(systemName: "calendar.badge.clock"), menu: deferredMenu(title: "Show By") { [weak self] _, view, snap in
            let chosen = CollectionQuery.calendarDate(view, schema: snap.schema)?.key
            return [UIMenu(title: "Show By", options: .singleSelection, children: snap.schema.filter { $0.type == .date }.map { def in
                UIAction(title: def.name, state: def.key == chosen ? .on : .off) { [weak self] _ in
                    guard let self, let snap = self.snap else { return }
                    var v = self.current
                    v.dateKey = def.key
                    CollectionSupport.save(v, in: snap.context)
                }
            })]
        })
        showBy.accessibilityLabel = "Date Property"
        showBy.identifier = "bit.collection.showBy"
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.newRow() })
        add.accessibilityLabel = "New Page"
        add.identifier = "bit.collection.add"
        // The views are tabs under the title (visible, one tap); the toolbar sorts, filters, groups and adds.
        toolbarItems = [sort, filter, group, showBy, .flexibleSpace(), add]

        // The page's own menu as the editor has it (parity-5: Pin, Move, Duplicate, Find in
        // Page, Share, Print, Revert To, Move to Trash), with the view, the properties and CSV
        // in its sections; submenus keep it within the screen.
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let snap = self.snap, let s = App.store.summary(self.collectionId) else { return completion([]) }
                completion(self.pageMenu(s, extra: self.viewAndPropertyMenus(snap)).children)
            },
        ]))
        more.accessibilityLabel = "More"
        more.identifier = BarItemID.more
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in self?.showSettings() })
        aa.accessibilityLabel = "Page settings"
        aa.identifier = BarItemID.pageSettings
        navigationItem.rightBarButtonItems = [more, aa]
        return CollectionBarItems(sort: sort, filter: filter, group: group, showBy: showBy)
    }

    /// A menu built from the current view when it opens.
    private func deferredMenu(title: String,
                              _ items: @escaping (CollectionContext, CollectionView, CollectionSnapshot) -> [UIMenuElement]) -> UIMenu {
        UIMenu(title: title, children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let snap = self.snap else { return completion([]) }
                completion(items(snap.context, self.current, snap))
            },
        ])
    }

    /// The items as the current view has them: active ones prominent, the calendar's swap.
    func updateBars() {
        guard let snap, let bars else { return }
        let view = current
        let sortStyle: UIBarButtonItem.Style = view.sort == nil ? .plain : .prominent
        if bars.sort.style != sortStyle { bars.sort.style = sortStyle }
        let filterStyle: UIBarButtonItem.Style = view.filters.isEmpty ? .plain : .prominent
        if bars.filter.style != filterStyle {
            bars.filter.style = filterStyle
            bars.filter.image = UIImage(systemName: view.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        bars.filter.accessibilityLabel = CollectionSupport.filterTitle(view)
        let groupStyle: UIBarButtonItem.Style = CollectionQuery.groupDef(view, schema: snap.schema) == nil ? .plain : .prominent
        if bars.group.style != groupStyle { bars.group.style = groupStyle }
        let calendar = view.kind == .calendar
        let hidesGroup = calendar
        let hidesShowBy = !(calendar && snap.schema.filter { $0.type == .date }.count > 1)
        if bars.group.isHidden != hidesGroup { bars.group.isHidden = hidesGroup }
        if bars.showBy.isHidden != hidesShowBy { bars.showBy.isHidden = hidesShowBy }
    }

    /// ⋯'s View and Properties submenus, for the view as it is now.
    private func viewAndPropertyMenus(_ snap: CollectionSnapshot) -> [UIMenuElement] {
        let view = current, ctx = snap.context
        // Views: one View submenu (the current view's name under it): New View, this
        // view's Rename, Duplicate and Reorder, Turn into Page, then Delete View.
        let viewItems = CollectionSupport.viewMenu(view, in: ctx, ask: asker)
        var edits = CollectionSupport.uiMenu(Array(viewItems.prefix(2))).children
        if snap.views.count > 1 {
            edits.append(UIAction(title: "Reorder Views…", image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in self?.showReorderViews() })
        }
        let views = UIMenu(title: "View", subtitle: view.title, image: UIImage(systemName: view.kind.symbol), children: [
            UIMenu(options: .displayInline, children: [
                UIMenu(title: "New View", image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                       children: CollectionSupport.uiMenu(CollectionSupport.newViewMenu(ctx)).children),
            ] + edits),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Turn into Page", image: UIImage(systemName: "doc")) { [weak self] _ in self?.turnIntoPage() },
            ]),
            UIMenu(options: .displayInline, children: CollectionSupport.uiMenu(Array(viewItems.suffix(1))).children),
        ])
        // The collection's properties (Add Property first, then each property) and the
        // row template (New starts a row from it), in one Properties submenu.
        let properties = UIMenu(title: "Properties", image: UIImage(systemName: "list.bullet.rectangle"), children: [
            UIMenu(options: .displayInline, children: [
                UIMenu(title: "Add Property", image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                       children: CollectionSupport.uiMenu(CollectionSupport.addPropertyMenu(ctx, ask: asker)).children),
            ]),
            UIMenu(options: .displayInline, children: snap.schema.map { def in
                CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, in: ctx, view: view, ask: asker), title: def.name)
            } + CollectionSupport.hiddenMenu(ctx, view: view).map { item in
                UIAction(title: item.title, image: item.symbol.flatMap(UIImage.init(systemName:))) { _ in item.action?() }
            }),
            UIMenu(options: .displayInline, children: CollectionSupport.uiMenu(
                CollectionSupport.templateMenu(ctx, hasTemplate: snap.hasTemplate, open: { [weak self] id in self?.open(id) })).children),
        ])
        return [views, properties]
    }

    /// The page's own sections of ⋯ (`PageActions`, as in the editor).
    func pageMenu(_ s: PageSummary, extra: [UIMenuElement]) -> UIMenu {
        PageActions.menu(for: s, from: self, sourceView: nil,
                         onDeleted: { [weak self] in self?.navigationController?.popViewController(animated: true) },
            content: [UIAction(title: "Find in Page", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in self?.findInPage() }]
                + extra,
            exports: [UIAction(title: "Export as CSV", image: UIImage(systemName: "tablecells")) { [weak self] _ in self?.exportCSV() },
                      UIAction(title: "Print or Export…", image: UIImage(systemName: "printer")) { [weak self] _ in
                          guard let self else { return }
                          session?.save()
                          PDFExport.run(pageId: collectionId, markdown: textView.text, font: textView.theme.font, from: self)
                      }],
            output: [PageActions.revertMenu(collectionId, from: self, session: { [weak self] in self?.session },
                                            text: { [weak self] in self?.textView.text ?? "" })],
            screenMenu: true)
    }

    /// ⋯ ▸ Find in Page: the stock find navigator over the page's text.
    func findInPage() {
        textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// ⋯ ▸ Turn into Page: the same page, in the editor.
    func turnIntoPage() {
        let id = collectionId
        CollectionSupport.write { try await $0.setCollection(id, false) }
        navigationController?.setViewControllers((navigationController?.viewControllers.dropLast() ?? []) + [EditorViewController(pageId: id)], animated: false)
    }

    /// A view tab: that view becomes the one this device shows.
    func switchTo(_ id: String) {
        guard let snap else { return }
        CollectionSupport.switchView(toId: id, in: snap.context)
        apply(snap)
    }

    /// The tabs follow the views (named, in their order); the current one selected.
    func updateTabs(_ views: [CollectionView]) {
        let ids = views.map(\.id)
        let titles = views.map(\.title)
        let shown = (0..<tabs.numberOfSegments).map { tabs.titleForSegment(at: $0) ?? "" }
        if ids != tabIds || titles != shown {
            tabIds = ids
            tabs.removeAllSegments()
            for (i, t) in titles.enumerated() { tabs.insertSegment(withTitle: t, at: i, animated: false) }
            // Past three, each tab is as wide as its name and the row scrolls.
            tabs.apportionsSegmentWidthsByContent = views.count > 3
            layoutTabs()
        }
        let index = ids.firstIndex(of: current.id) ?? 0
        if tabs.selectedSegmentIndex != index { tabs.selectedSegmentIndex = index }
    }

    func layoutTabs() {
        // The system margin, as the text and the rows use.
        let m = max(16, collectionView?.layoutMargins.left ?? 16)
        let available = tabBar.bounds.width - 2 * m
        guard available > 0 else { return }
        tabScroll.frame = CGRect(x: 0, y: (tabBar.bounds.height - 32) / 2, width: tabBar.bounds.width, height: 32)
        tabScroll.contentInset = UIEdgeInsets(top: 0, left: m, bottom: 0, right: m)
        let width = tabIds.count > 3 ? max(available, ceil(tabs.sizeThatFits(CGSize(width: 0, height: 32)).width)) : available
        let frame = CGRect(x: 0, y: 0, width: width, height: 32)
        if tabs.frame != frame {
            tabs.frame = frame
            tabScroll.contentSize = frame.size
            tabScroll.contentOffset.x = -m
        }
        tabScroll.isScrollEnabled = width > available
    }

    func showFilters() {
        FilterSheet.present(from: self, view: current, collectionId: collectionId, context: { [weak self] in self?.snap?.context },
                            today: { [weak self] in self?.snap?.today ?? DailyNotes.today() })
    }

    /// Reorder Views…: a stock list in edit mode, as for properties.
    func showReorderViews() {
        guard let snap else { return }
        let items = snap.views.map { (key: $0.id, name: $0.title, symbol: $0.kind.symbol) }
        let sheet = ReorderSheet(title: "Reorder Views", items: items) { [weak self] ids in
            guard let ctx = self?.snap?.context else { return }
            // The whole order at once (the snapshot may not have caught up with the last move).
            let byId = Dictionary(ctx.views.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            CollectionSupport.saveViews(CollectionViews.named(ids.compactMap { byId[$0] }), in: ctx)
        }
        presentSheet(sheet)
    }

    func showSettings() {
        let sheet = PageSettingsSheet(pageId: collectionId, text: snap?.page.body ?? "")
        presentFitting(sheet, keepsPageLive: true)
    }

    /// ⋯ ▸ Export as CSV: the current view's rows, through the share sheet.
    func exportCSV() {
        guard let snap else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(MarkdownExporter.fileName(snap.page.displayTitle) + ".csv")
        do { try Data(CollectionCSV.csv(snap, view: current).utf8).write(to: url, options: .atomic) } catch { return CollectionSupport.failed(error) }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(vc, animated: true)
    }

    /// A group's header: folded or open (per device, per view).
    func toggleFold(_ group: String) {
        guard let snap, let i = sections.firstIndex(where: { $0.group?.id == group }) else { return }
        CollectionSupport.setFolded(!sections[i].folded, group: group, view: current, in: collectionId)
        apply(snap)
    }

    /// New in a group's header: the row starts with the group's value.
    func newRow(in group: CollectionGroup) { newRow(dated: nil, group: group) }

    func newRow(dated day: String? = nil, group: CollectionGroup? = nil) {
        let id = collectionId
        let starting = snap.map { CollectionQuery.newRowProps(current, schema: $0.schema, dated: day, group: group, day: CollectionSupport.day($0)) } ?? [:]
        Task { @MainActor in
            do {
                let page = try await App.store.addRow(to: id, props: starting)
                let editor = EditorViewController(pageId: page.id)
                editor.startEditingTitle = true
                self.navigationController?.pushViewController(editor, animated: true)
            } catch { CollectionSupport.failed(error) }
        }
    }

    func open(_ id: String) {
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    /// Prompts as alerts on this screen (menus keep it weakly).
    var asker: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, from: self, done: done) }
    }

    /// The row at an index path (calendar: the chosen day's rows follow the month).
    func row(at ip: IndexPath) -> CollectionRow? {
        if current.kind == .calendar {
            guard ip.section == 1 else { return nil }
            let i = ip.item - 1
            return i >= 0 && i < dayRows.count ? dayRows[i] : nil
        }
        guard ip.section >= 1, ip.section - 1 < sections.count else { return nil }
        let shown = sections[ip.section - 1].shown
        return ip.item < shown.count ? shown[ip.item] : nil
    }

    func swipeActions(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = row(at: ip)?.id else { return nil }
        // As in the Library: Trash, and Undo (shake, three fingers) brings it back.
        let trash = UIContextualAction(style: .destructive, title: "Trash") { [weak self] _, _, done in
            PageUndo.trash(id)
            if self?.textView.isFirstResponder != true { self?.becomeFirstResponder() }
            done(true)
        }
        trash.image = UIImage(systemName: "trash.fill")
        return UISwipeActionsConfiguration(actions: [trash])
    }
}
