#if os(macOS)
import AppKit
import BitKit

// The collection pane's actions: the toolbar's buttons, row edits and folds.
extension MacCollectionPane {
    @objc func switchView(_ sender: NSSegmentedControl) {
        guard sender.selectedSegment >= 0, sender.selectedSegment < switcherViews.count else { return }
        switchTo(switcherViews[sender.selectedSegment])
    }

    /// Shows a view (a segment, the views menu). A block in a page: its own text says which view it shows.
    func switchTo(_ id: String) {
        guard let snap else { return }
        if fixedViewId != nil { onChangeView?(id); return }
        CollectionSupport.switchView(toId: id, in: snap.context)
        reload()
    }

    /// The bar's items and the switcher's segments, for checks (`-BitShow collectionbar`).
    public func barReport() -> [String] {
        var out = bar.arrangedSubviews.map { v in "\(type(of: v)) hidden=\(v.isHidden) frame=\(v.frame.integral)" }
        out.append("segments: " + (0..<switcher.segmentCount).map { switcher.label(forSegment: $0) ?? "?" }.joined(separator: " | ")
                   + " selected=\(switcher.selectedSegment) bar=\(bar.frame.integral)")
        out.append("items: " + items.map { if case .header(let g, let f) = $0 { "[\(g.title) \(g.rows.count)\(f ? " folded" : "")]" } else { "row" } }.joined(separator: " "))
        return out
    }

    /// Shows the view with this name (checks: `-BitShow filters:<view>`).
    public func showView(titled title: String) {
        if let v = snap?.views.first(where: { $0.title == title }) { switchTo(v.id) }
    }

    /// View ▸ Filter Rows…: the filter popover.
    public func showFilters() { showFilters(filterButton) }

    /// The app's View ▸ Collection View and Group By menus: the same items as the pane's own.
    public enum MenuKind { case views, group }

    public func fillMenu(_ menu: NSMenu, _ kind: MenuKind) {
        guard let snap else { return }
        var items: [CollectionSupport.MenuItem]
        switch kind {
        case .views:
            items = snap.views.map { v in .init(v.title, symbol: v.kind.symbol, checked: v.id == current.id) { [weak self] in self?.switchTo(v.id) } }
            items.append(.separator)
            items += viewsMenu(snap, overflow: false)
        case .group:
            items = current.kind == .calendar ? [] : CollectionSupport.groupMenu(snap.context, view: current)
        }
        let built = CollectionSupport.nsMenu(items)
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    /// Filter: the predicate editor in a popover under the button.
    @objc func showFilters(_ sender: NSButton) {
        guard let snap else { return }
        if let p = filterPopover, p.isShown { p.close(); return }
        let editor = FilterEditorController(context: snap.context, view: current)
        filterEditor = editor
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editor
        filterPopover = popover
        // The button's tooltip would otherwise come up over the open popover; it's back once it closes.
        filterButton.toolTip = nil
        NotificationCenter.default.addObserver(self, selector: #selector(filterPopoverClosed(_:)), name: NSPopover.didCloseNotification, object: popover)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func filterPopoverClosed(_ note: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSPopover.didCloseNotification, object: note.object)
        filterButton.toolTip = Self.filterTip
    }

    static let filterTip = "Show only rows that match"

    /// A group's header: fold or unfold (per device).
    func toggleFold(_ group: CollectionGroup) {
        let folded = CollectionSupport.foldedGroups(current, in: collectionId).contains(group.id)
        CollectionSupport.setFolded(!folded, group: group.id, view: current, in: collectionId)
        reload()
    }

    @objc func newRow() {
        // In a calendar, New dates the row today (or the 1st of the month shown), so it lands on the grid.
        if isCalendar, let snap, CollectionQuery.calendarDate(current, schema: snap.schema) != nil {
            return newRow(dated: calendarGrid.grid.defaultDay(today: DailyNotes.today()))
        }
        newRow(dated: nil)
    }

    /// New, or a day in the calendar, or a group's +: a row with the active
    /// filters' values (so it stays visible), from a day that date, in a
    /// group its value; the row template fills the rest.
    func newRow(dated iso: String?, group: CollectionGroup? = nil) {
        let id = collectionId
        guard let store = CollectionSupport.store else { return }
        let starting = snap.map { CollectionQuery.newRowProps(current, schema: $0.schema, dated: iso, group: group, day: CollectionSupport.day($0)) } ?? [:]
        Task { @MainActor [weak self] in
            do {
                let page = try await store.addRow(to: id, props: starting)
                self?.onOpen?(page.id)
            } catch { CollectionSupport.failed(error) }
        }
    }

    @objc func openCollection() { onOpen?(collectionId) }

    @objc func monthNavClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: stepMonth(-1)
        case 2: stepMonth(1)
        default: month = nil; reloadCalendar()
        }
    }

    private func stepMonth(_ n: Int) {
        month = calendarGrid.grid.adding(months: n)
        reloadCalendar()
    }

    private func reloadCalendar() {
        guard let snap else { return }
        configureCalendar(snap)
        needsLayout = true
        onHeightChange?()
    }

    /// No date property yet: add one (the calendar then uses it).
    @objc func addDateProperty() {
        guard let snap else { return }
        CollectionSupport.addDateProperty(in: snap.context)
    }

    @objc func listClicked(_ g: NSClickGestureRecognizer) {
        let r = list.row(at: g.location(in: list))
        guard r >= 0, r < items.count else { return }
        switch items[r] {
        case .row(let row): onOpen?(row.id)
        case .header(let group, _): toggleFold(group)
        }
    }

    @objc func openRow(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpen?(id) }
    }

    @objc func addPropertyMenu(_ sender: NSButton) {
        guard let snap else { return }
        let ctx = snap.context
        let menu = CollectionSupport.nsMenu(CollectionSupport.addPropertyMenu(ctx, ask: ask) + CollectionSupport.hiddenMenu(ctx, view: current))
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    /// Prompts as sheets on this pane's window (menus keep it weakly).
    var ask: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, in: self?.window, done: done) }
    }
}
#endif
