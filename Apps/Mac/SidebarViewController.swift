import AppKit
import BitKit
import UniformTypeIdentifiers

/// Stock NSOutlineView source list in the stock `.sidebar` split item, on the
/// system glass, like Finder. Fed by the store (`observeSummaries`).
///
/// Today, Tasks, Journal (the stream), Searches (saved searches, like
/// Mail's Smart Mailboxes), Pages: the pinned pages first, in pin order, each
/// with a pin at its trailing edge (a click unpins it, and the row slides back to
/// its place), then the tree (drag to reorder or nest, rename inline, context
/// menu). A pinned page shows once, at the top. A title too long for its row
/// fades out at the end instead of an ellipsis, before the row's trailing slot
/// (a count, or a pinned row's pin). Like Finder: Return
/// renames, Delete or ⌘⌫ moves to the Trash, typing selects, the section
/// headers collapse; a page dragged out is a Markdown file (Finder, Mail) or
/// a link (a bit page); Markdown and text files dropped in become pages.
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate,
                                   NSMenuDelegate, NSTextFieldDelegate, NSFilePromiseProviderDelegate {

    var onOpen: ((Place) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    var onTrash: ((String) -> Void)?
    /// Icon center and title left edge of top-level rows (window coordinates).
    var onCellGeometry: ((CGFloat, CGFloat) -> Void)?

    let outline = SidebarOutlineView()
    var outlineView: NSOutlineView { outline }
    var tree = PageTree([])
    private var observations: [StoreObservation] = []
    private var treeFeed: PageFeed.Subscription?
    private var todayLeft = 0
    /// Overdue and today's open tasks (the Tasks row's count).
    private var tasksDue = 0
    var renamingId: String?
    private var selected: Place?
    private var isReloading = false
    var pendingReload = false
    /// The page under a right-click, if the menu is open; otherwise nil.
    var clickedPageId: String?

    /// Rows. Instances are reused across reloads (by key) so NSOutlineView
    /// keeps expansion state.
    final class Item: NSObject {
        enum Kind: Equatable { case today, journal, tasks, section, page }
        let key: String
        var kind: Kind
        var title = ""
        var summary: PageSummary?
        var children: [Item] = []
        init(key: String, kind: Kind) { self.key = key; self.kind = kind }
        var pageId: String? { kind == .page ? summary?.id : nil }
    }
    var cache: [String: Item] = [:]
    private var roots: [Item] = []
    static let pasteType = NSPasteboard.PasteboardType("dev.ij5.bit.page")
    private static let expandedKey = "BitSidebarExpanded"
    private var expanded = Set(UserDefaults.standard.stringArray(forKey: SidebarViewController.expandedKey) ?? [])

    private func item(_ key: String, _ kind: Item.Kind) -> Item {
        if let i = cache[key] { i.kind = kind; return i }
        let i = Item(key: key, kind: kind)
        cache[key] = i
        return i
    }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let column = NSTableColumn(identifier: .init("main"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.dataSource = self
        outline.delegate = self
        outline.autosaveExpandedItems = false
        outline.registerForDraggedTypes([Self.pasteType, .fileURL])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        outline.onReturn = { [weak self] in self?.renameSelected() }
        outline.onDelete = { [weak self] in self?.trashSelected() }
        outline.draggingDestinationFeedbackStyle = .sourceList
        outline.target = self
        outline.action = #selector(clicked(_:))
        outline.doubleAction = #selector(doubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        view = scroll

        // The app's shared tree (Open Quickly and completion read it too).
        treeFeed = PageFeed.shared.subscribe { [weak self] tree in
            self?.tree = tree
            self?.reload()
        }
        startAgendaObservation()
    }

    private var agendaObservation: StoreObservation?
    private var tasksObservation: StoreObservation?
    private func startAgendaObservation() {
        tasksObservation = App.store.observeTasks { [weak self] groups in
            guard let self else { return }
            tasksDue = groups.overdue.count + groups.today.count
            if let tasks = cache["tasks"] {
                isReloading = true
                outline.reloadItem(tasks)
                isReloading = false
            }
        }
        agendaObservation = App.store.observeTodaysAgenda { [weak self] tasks in
            guard let self else { return }
            todayLeft = tasks.filter { !$0.checked }.count
            if let today = cache["today"] {
                isReloading = true
                outline.reloadItem(today)
                isReloading = false
            }
        }
    }

    // MARK: - Model → rows

    func reload() {
        // Never pull the row out from under an inline rename; catch up after.
        if renamingId != nil { pendingReload = true; return }
        let t0 = CACurrentMediaTime()
        // What the outline shows, before the rows (reused by key) are rebuilt.
        let before = roots.isEmpty ? nil : Snapshot(roots)
        let today = item("today", .today)
        today.title = Place.todayTitle
        // The journal is the stream; its days aren't listed here (your note).
        let journal = item("journal", .journal)
        journal.title = Place.journal.title!
        let tasks = item("tasks", .tasks)
        tasks.title = Place.tasks.title!
        var rows: [Item] = [today, tasks, journal]
        let saved = tree.all.values.filter { $0.kind == .search }.sorted { ($0.sortKey, $0.id) < ($1.sortKey, $1.id) }
        if !saved.isEmpty {
            let searches = item("searches", .section)
            searches.title = "Searches"
            searches.children = saved.map { s in
                let i = item("search:" + s.id, .page)
                i.summary = s
                i.title = s.displayTitle
                i.children = []
                return i
            }
            rows.append(searches)
        }
        let pages = item("pages", .section)
        pages.title = "Pages"
        // A pinned page leads the list (with its subpages) and isn't repeated at its place in the tree.
        func build(_ nodes: [PageTree.Node]) -> [Item] {
            nodes.filter { !$0.summary.pinned }.map { n in
                let i = item(n.id, .page)
                i.summary = n.summary
                i.title = n.summary.displayTitle
                i.children = build(n.children)
                return i
            }
        }
        let pinned = tree.pinned.map { s in
            // A saved search is also in Searches: its pinned row is a second row, keyed apart.
            let i = item(s.kind == .search ? "pin:" + s.id : s.id, .page)
            i.summary = s
            i.title = s.displayTitle
            i.children = s.kind == .search ? [] : build(tree.node(s.id)?.children ?? [])
            return i
        }
        pinnedCount = pinned.count
        pages.children = pinned + build(tree.roots)
        rows.append(pages)
        roots = rows

        isReloading = true
        // Only the difference, so expansion, selection, hover and scrolling stay as they are.
        if before.map(applyDifference) != true { outline.reloadData() }
        // Section headers collapse (Show/Hide on hover); they start open.
        for r in roots where r.kind == .section && !expanded.contains("collapsed:" + r.key) { outline.expandItem(r) }
        restoreExpansion(roots)
        if let selected { selectRow(for: selected) }
        isReloading = false
        lastReloadMs = (CACurrentMediaTime() - t0) * 1000
        scheduleGeometryReport()
    }

    /// How many of Pages' first rows are the pinned pages.
    var pinnedCount = 0
    /// The next tree change animates (a pin toggled here): rows slide to their new place.
    var animateNextChange = false

    /// Whether a row is one of the pinned rows at the top of Pages.
    func isPinnedRow(_ i: Item) -> Bool {
        guard let pages = cache["pages"] else { return false }
        return pages.children.prefix(pinnedCount).contains { $0 === i }
    }

    /// How long the last tree change took to apply (the `vault` bench reads it).
    private(set) var lastReloadMs: Double = 0

    /// Whether the outline's rows are the model's, row for row and level for level,
    /// under every open row (`-BitShow sidebartree`); nil when they are, else the first difference.
    func outlineMismatch() -> String? {
        var expected: [(Item, Int)] = []
        func walk(_ list: [Item], _ level: Int) {
            for i in list {
                expected.append((i, level))
                if outline.isItemExpanded(i) { walk(i.children, level + 1) }
            }
        }
        walk(roots, 0)
        guard expected.count == outline.numberOfRows else { return "\(outline.numberOfRows) rows, \(expected.count) in the model" }
        for (row, (i, level)) in expected.enumerated() {
            guard outline.item(atRow: row) as? Item === i, outline.level(forRow: row) == level else {
                return "row \(row) is \((outline.item(atRow: row) as? Item)?.title ?? "?"), the model has \(i.title)"
            }
        }
        return nil
    }

    /// The titles of the rows on screen, indented by level (`-BitShow sidebartree`).
    func visibleRowTitles() -> [String] {
        (0..<outline.numberOfRows).compactMap { row in
            (outline.item(atRow: row) as? Item).map { String(repeating: "  ", count: outline.level(forRow: row)) + $0.title }
        }
    }

    /// Every row's children (keys) and what it shows, keyed by the row's key ("" for the top).
    private struct Snapshot {
        struct Row: Equatable { var title: String; var summary: PageSummary? }
        var children: [String: [String]] = [:]
        var rows: [String: Row] = [:]

        init(_ roots: [Item]) {
            children[""] = roots.map(\.key)
            func walk(_ items: [Item]) {
                for i in items {
                    rows[i.key] = Row(title: i.title, summary: i.summary)
                    children[i.key] = i.children.map(\.key)
                    walk(i.children)
                }
            }
            walk(roots)
        }
    }

    /// Applies the change from `old` to the rebuilt rows as removals, insertions
    /// and reloads of the rows whose content changed (a move is a removal and an
    /// insertion; `restoreExpansion` reopens what it had open). False, with nothing
    /// done, when the change is so large that a full reload is as good.
    private func applyDifference(from old: Snapshot) -> Bool {
        var removals: [(parent: Item?, at: IndexSet)] = []
        var insertions: [(parent: Item?, at: IndexSet)] = []
        var reloads: [Item] = []
        var reloadsWithChildren: [Item] = []
        var changes = 0
        /// Whether anything under a row was added, removed or moved.
        func subtreeChanged(_ i: Item) -> Bool {
            old.children[i.key] != i.children.map(\.key) || i.children.contains(where: subtreeChanged)
        }
        func walk(_ parent: Item?) {
            let list = parent?.children ?? roots
            guard let oldKeys = old.children[parent?.key ?? ""] else { return }
            let keys = list.map(\.key)
            // A closed row shows only whether it has children: reload it and what's under it
            // (rows it had open come back when it opens).
            if let parent, !outline.isItemExpanded(parent) {
                if subtreeChanged(parent) { reloadsWithChildren.append(parent) }
                return
            }
            if oldKeys != keys {
                var removed = IndexSet(), inserted = IndexSet()
                for change in keys.difference(from: oldKeys) {
                    switch change {
                    case .remove(let offset, _, _): removed.insert(offset)
                    case .insert(let offset, _, _): inserted.insert(offset)
                    }
                }
                removals.append((parent, removed))
                insertions.append((parent, inserted))
                changes += removed.count + inserted.count
                // An open row that lost its last child loses its disclosure triangle.
                if let parent, keys.isEmpty { reloadsWithChildren.append(parent) }
            }
            let kept = Set(oldKeys)
            for child in list where kept.contains(child.key) {
                if old.rows[child.key] != Snapshot.Row(title: child.title, summary: child.summary) { reloads.append(child) }
                walk(child)
            }
        }
        walk(nil)
        guard changes <= 200 else { return false }
        let animate = animateNextChange
        animateNextChange = false
        // A row that was open and moves comes back open. (The removed rows come from the
        // snapshot: the outline's `child(_:ofItem:)` asks the data source, the new rows.)
        var reopen: [Item] = []
        for r in removals {
            let keys = old.children[r.parent?.key ?? ""] ?? []
            for k in r.at where keys.indices.contains(k) {
                if let i = cache[keys[k]], outline.isItemExpanded(i) { reopen.append(i) }
            }
        }
        outline.beginUpdates()
        // Removals at the old indexes, then insertions at the new ones (parents before their children).
        for r in removals where !r.at.isEmpty { outline.removeItems(at: r.at, inParent: r.parent, withAnimation: animate ? [.effectFade, .slideUp] : []) }
        for i in insertions where !i.at.isEmpty { outline.insertItems(at: i.at, inParent: i.parent, withAnimation: animate ? [.effectFade, .slideDown] : []) }
        outline.endUpdates()
        for i in reloads { outline.reloadItem(i) }
        for i in reloadsWithChildren { outline.reloadItem(i, reloadChildren: true) }
        for i in reopen where outline.row(forItem: i) >= 0 { outline.expandItem(i) }
        return true
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        scheduleGeometryReport()
    }

    private var geometryReportPending = false

    /// Never change other views' constraints from inside a layout pass (that
    /// recursed into AppKit's layout until it trapped): report on the next turn.
    private func scheduleGeometryReport() {
        guard !geometryReportPending else { return }
        geometryReportPending = true
        DispatchQueue.main.async { [weak self] in
            self?.geometryReportPending = false
            self?.reportCellGeometry()
        }
    }

    /// Reports, in window coordinates, the center of a top-level row's icon
    /// and the left edge of its title, so the "New Page" footer can put its
    /// `+` on the icon column and its label on the title column.
    private func reportCellGeometry() {
        guard outline.numberOfRows > 0 else { return }
        let topLevel = (0..<outline.numberOfRows).first { row in
            guard let i = outline.item(atRow: row) as? Item else { return false }
            return outline.level(forRow: row) == (i.kind == .page ? 1 : 0) && i.kind != .section && !i.children.isEmpty
        }
        guard let row = topLevel,
              let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
              let icon = cell.imageView, let title = cell.textField else { return }
        let slot = icon.convert(icon.bounds, to: nil)
        let text = title.convert(title.bounds, to: nil)
        onCellGeometry?(slot.midX, text.minX)
    }

    private func restoreExpansion(_ items: [Item]) {
        for i in items where !i.children.isEmpty && i.kind != .section {
            if expanded.contains(i.key) { outline.expandItem(i) }
            restoreExpansion(i.children)
        }
    }

    /// Selects the row for `place`, expanding a page's ancestors.
    func reveal(_ place: Place) {
        _ = view
        selected = place
        if case .page(let id) = place {
            for a in tree.ancestors(of: id) { if let i = cache[a.id] { outline.expandItem(i) } }
        }
        isReloading = true
        selectRow(for: place)
        isReloading = false
    }

    private func selectRow(for place: Place) {
        guard case .page(let id) = place else {
            if let i = cache[place == .journal ? "journal" : "tasks"] {
                outline.selectRowIndexes([outline.row(forItem: i)], byExtendingSelection: false)
            }
            return
        }
        let isToday = tree.all[id]?.dailyDate == DailyNotes.today()
        // Another day's note: the Journal row stands for it.
        let isOtherDay = !isToday && tree.all[id]?.kind == .daily
        for row in 0..<outline.numberOfRows {
            guard let i = outline.item(atRow: row) as? Item else { continue }
            if (isToday && i.kind == .today) || (isOtherDay && i.kind == .journal)
                || (!isToday && i.pageId == id && !i.key.hasPrefix("pin:")) {
                outline.selectRowIndexes([row], byExtendingSelection: false)
                outline.scrollRowToVisible(row)
                return
            }
        }
        outline.deselectAll(nil)
    }

    // MARK: - Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Item)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Item)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Item)?.children.isEmpty ?? true)
    }

    // MARK: - Delegate

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? Item)?.kind == .section
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let i = item as? Item else { return false }
        return i.kind != .section
    }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool { true }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !isReloading, let i = notification.userInfo?["NSObject"] as? Item else { return }
        if i.kind == .section { setExpanded("collapsed:" + i.key, false) } else { setExpanded(i.key, true) }
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !isReloading, let i = notification.userInfo?["NSObject"] as? Item else { return }
        if i.kind == .section { setExpanded("collapsed:" + i.key, true) } else { setExpanded(i.key, false) }
    }

    /// Type to select: the rows' titles (view-based outlines need it said).
    func outlineView(_ outlineView: NSOutlineView, typeSelectStringFor tableColumn: NSTableColumn?, item: Any) -> String? {
        guard let i = item as? Item, i.kind != .section else { return nil }
        return i.title
    }

    func setExpanded(_ key: String, _ on: Bool) {
        if on { expanded.insert(key) } else { expanded.remove(key) }
        UserDefaults.standard.set(Array(expanded), forKey: Self.expandedKey)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let i = item as? Item else { return nil }
        if i.kind == .section {
            let cell = outlineView.makeView(withIdentifier: .init("header"), owner: self) as? NSTableCellView ?? makeCell("header")
            cell.textField?.stringValue = i.title
            return cell
        }
        let cell = outlineView.makeView(withIdentifier: .init("page"), owner: self) as? SidebarCell ?? SidebarCell()
        cell.identifier = .init("page")
        cell.textField?.stringValue = i.title
        cell.textField?.delegate = self
        let symbol: String
        var tint: NSColor? = nil
        switch i.kind {
        case .today: symbol = Place.todaySymbol
        case .journal: symbol = Place.journal.symbol!
        case .tasks: symbol = Place.tasks.symbol!
        default:
            symbol = i.summary?.symbol ?? "doc.text"
            tint = i.summary?.tint
        }
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = tint
        cell.count.stringValue = i.kind == .today && todayLeft > 0 ? "\(todayLeft)" : i.kind == .tasks && tasksDue > 0 ? "\(tasksDue)" : ""
        cell.count.isHidden = cell.count.stringValue.isEmpty
        cell.sizeIconSlot(for: outlineView.effectiveRowSizeStyle)
        // The pin after a pinned row's title unpins it.
        let pinnedId = isPinnedRow(i) ? i.summary?.id : nil
        cell.showPin(pinnedId != nil)
        cell.onUnpin = pinnedId.map { id in { [weak self] in self?.setPinned(id, false) } }
        cell.setAccessibilityValue(i.kind == .today && todayLeft > 0 ? "\(todayLeft) tasks left" : nil)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let i = outline.item(atRow: outline.selectedRow) as? Item else { return }
        // Only a real change of page navigates (reloads and reveals never do).
        if let id = i.pageId, .page(id) == selected { return }
        if i.kind == .today, let s = selected?.pageId, tree.all[s]?.dailyDate == DailyNotes.today() { return }
        switch i.kind {
        case .today:
            Task { @MainActor in
                if let page = try? await App.store.dailyPage(DailyNotes.today()) { selected = .page(page.id); onOpen?(.page(page.id)) }
            }
        case .page:
            if let id = i.pageId { selected = .page(id); onOpen?(.page(id)) }
        case .journal:
            guard selected != .journal else { return }
            selected = .journal
            onOpen?(.journal)
        case .tasks:
            guard selected != .tasks else { return }
            selected = .tasks
            onOpen?(.tasks)
        default:
            break
        }
    }

    /// A click on the row that is already selected: selection doesn't change, so nothing
    /// else hears it. The Journal row, highlighted for another day's note, opens the Journal.
    @objc private func clicked(_ sender: Any?) {
        guard outline.clickedRow >= 0, outline.clickedRow == outline.selectedRow,
              let i = outline.item(atRow: outline.clickedRow) as? Item, i.kind == .journal, selected != .journal else { return }
        selected = .journal
        onOpen?(.journal)
    }

    @objc private func doubleClicked(_ sender: Any?) {
        guard let i = outline.item(atRow: outline.clickedRow) as? Item, let id = i.pageId else { return }
        onOpenInNewWindow?(id)
    }

    private func makeCell(_ id: String) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = .init(id)
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

}
