import AppKit
import BitKit
import UniformTypeIdentifiers

/// Stock NSOutlineView source list in the stock `.sidebar` split item, on the
/// system glass, like Finder (M0-9). Fed by the store (`observeSummaries`).
///
/// Today, Tasks, Journal (the stream), Searches (saved searches, M6-8, like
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

    private let outline = SidebarOutlineView()
    var outlineView: NSOutlineView { outline }
    private var tree = PageTree([])
    private var observations: [StoreObservation] = []
    private var treeFeed: PageFeed.Subscription?
    private var todayLeft = 0
    /// Overdue and today's open tasks (the Tasks row's count).
    private var tasksDue = 0
    private var renamingId: String?
    private var selected: Place?
    private var isReloading = false
    private var pendingReload = false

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
    private var cache: [String: Item] = [:]
    private var roots: [Item] = []
    private static let pasteType = NSPasteboard.PasteboardType("dev.ij5.bit.page")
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

    private func reload() {
        // Never pull the row out from under an inline rename; catch up after.
        if renamingId != nil { pendingReload = true; return }
        let t0 = CACurrentMediaTime()
        // What the outline shows, before the rows (reused by key) are rebuilt.
        let before = roots.isEmpty ? nil : Snapshot(roots)
        let today = item("today", .today)
        today.title = Place.todayTitle
        // The journal is the stream (5-1); its days aren't listed here (your note).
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
    private var pinnedCount = 0
    /// The next tree change animates (a pin toggled here): rows slide to their new place.
    private var animateNextChange = false

    /// Whether a row is one of the pinned rows at the top of Pages.
    private func isPinnedRow(_ i: Item) -> Bool {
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

    private func setExpanded(_ key: String, _ on: Bool) {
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

    // MARK: - Drag and drop (reorder, nest)

    /// A page dragged: moved inside the tree (the private type), a Markdown
    /// file for Finder and Mail (a file promise), a link for a bit page (`.string`).
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let i = item as? Item, i.kind == .page, let id = i.pageId, let s = i.summary, s.kind != .search else { return nil }
        let p = PageDragItem(fileType: (UTType("net.daringfireball.markdown") ?? .plainText).identifier, delegate: self)
        p.pageId = id
        // Pinned rows are the pinned list's, not the tree's: they drag out, but don't move in the tree.
        p.movable = !i.key.hasPrefix("pin:") && !isPinnedRow(i)
        p.link = PageLink.markdown(id: id, title: s.displayTitle)
        p.fileName = MarkdownExporter.fileName(s.displayTitle) + ".md"
        return p
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider as? PageDragItem)?.fileName ?? "Page.md"
    }

    /// The promise is kept on the main queue: the store and the exporter are main-actor code.
    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { .main }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping ((any Error)?) -> Void) {
        let id = (provider as? PageDragItem)?.pageId ?? ""
        let file = MainActor.assumeIsolated { Export.markdownFile(id) }
        guard let file else { completionHandler(CocoaError(.fileWriteUnknown)); return }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: file, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// Markdown and plain-text files from Finder.
    private static func droppedTextFiles(_ info: any NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in UTType(filenameExtension: url.pathExtension).map { $0.conforms(to: .plainText) } ?? false }
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if info.draggingSource as? NSOutlineView !== outline, !Self.droppedTextFiles(info).isEmpty {
            // Files become pages: on a page (its subpages) or in Pages.
            guard let target = item as? Item, (target.kind == .section && target.key == "pages")
                    || (target.kind == .page && !target.key.hasPrefix("pin:") && target.summary?.kind != .search) else { return [] }
            return .copy
        }
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType),
              let target = item as? Item else { return [] }
        // Into the Pages section (top level) or onto/into a page of the tree.
        if target.kind == .section && target.key != "pages" { return [] }
        // Among the pinned rows at the top: the tree starts after them.
        if target.key == "pages", index >= 0, index < pinnedCount {
            outlineView.setDropItem(target, dropChildIndex: pinnedCount)
        }
        if target.kind == .page {
            guard !target.key.hasPrefix("pin:"), target.summary?.kind != .search, let tid = target.pageId else { return [] }
            if tid == id || tree.ancestors(of: tid).contains(where: { $0.id == id }) { return [] }
        } else if target.kind != .section {
            return []
        }
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        if info.draggingSource as? NSOutlineView !== outline {
            let files = Self.droppedTextFiles(info)
            guard !files.isEmpty, let target = item as? Item else { return false }
            importFiles(files, parent: target.kind == .section ? nil : target.pageId)
            return true
        }
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType), let target = item as? Item else { return false }
        let parent: String? = target.kind == .section ? nil : target.pageId
        // The rows shown are the tree's minus pinned pages (they lead Pages): place the page
        // before the shown row it was dropped above, among all its real siblings.
        let shown = target.children.filter { !isPinnedRow($0) }.compactMap(\.pageId)
        let shownAt = index < 0 ? shown.count : max(0, index - (target.key == "pages" ? pinnedCount : 0))
        var siblings = (parent.flatMap { tree.node($0)?.children } ?? tree.roots).map(\.id)
        var at = shownAt < shown.count ? (siblings.firstIndex(of: shown[shownAt]) ?? siblings.count) : siblings.count
        // The store indexes siblings without the moved page.
        if let old = siblings.firstIndex(of: id) {
            if old < at { at -= 1 }
            siblings.remove(at: old)
        }
        if parent != nil { setExpanded(target.key, true) }
        // Edit ▸ Undo moves it back (parity-2).
        PageUndo.move(id, toParent: parent, index: at, undoManager: view.window?.undoManager)
        return true
    }

    /// Text files dropped on the tree: a page each (M6-7): front matter
    /// becomes properties, `title:` or the file's name the title when the
    /// text has no heading first; into a collection, rows.
    private func importFiles(_ urls: [URL], parent: String?) {
        Task { @MainActor in
            let ids = await MarkdownImport.run(urls, parent: parent)
            if let parent { expand(parent) }
            if let last = ids.last { onOpen?(.page(last)) }
        }
    }

    // MARK: - Context menu

    /// The page under a right-click, if the menu is open; otherwise nil.
    private(set) var clickedPageId: String?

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

    private func fill(_ menu: NSMenu, for id: String) {
        guard let summary = tree.all[id] else { clickedPageId = nil; return }
        clickedPageId = id
        if summary.kind == .search {
            // A saved search (M6-8): open, its name and query, pin, trash. Each is also in the File menu.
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
        // Open on <Device>, while one is near (M9-4).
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
    private func setPinned(_ id: String, _ on: Bool) {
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

    private func rowFor(_ id: String) -> Int? {
        (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Item)?.pageId == id && !((outline.item(atRow: $0) as? Item)?.key.hasPrefix("pin:") ?? true) }
            ?? (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Item)?.pageId == id }
    }

    // MARK: - Keyboard and the window's page commands

    /// The selected row's page (File menu commands while the sidebar has the focus).
    var selectedPageId: String? { (outline.item(atRow: outline.selectedRow) as? Item)?.pageId }

    /// Return on a page row: rename it (Finder).
    private func renameSelected() {
        guard let id = selectedPageId, tree.all[id]?.kind != .daily else { NSSound.beep(); return }
        beginRename(id)
    }

    /// Delete or ⌘⌫ on a page row: Move to Trash (the Trash window puts it back).
    private func trashSelected() {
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

/// A sidebar row: symbol, title and an optional trailing count (Today's tasks left).
/// The count reads with the title: its font (with monospaced digits) at every
/// sidebar size (S-1), and the emphasized text color when the row is selected (S-2).
final class SidebarCell: NSTableCellView {
    let count = NSTextField(labelWithString: "")
    private var iconWidth: NSLayoutConstraint!
    private let pin = NSButton()
    var onUnpin: (() -> Void)?

    init() {
        super.init(frame: .zero)
        let text = FadingLabel(labelWithString: "")
        text.isEditable = false
        text.focusRingType = .none
        // The title gives way first, so the pin after it stays visible.
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Unpin")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        pin.isBordered = false
        pin.imagePosition = .imageOnly
        pin.contentTintColor = .secondaryLabelColor
        pin.toolTip = "Unpin"
        pin.target = self
        pin.action = #selector(unpin(_:))
        pin.isHidden = true
        pin.setContentCompressionResistancePriority(.required, for: .horizontal)
        pin.setContentHuggingPriority(.required, for: .horizontal)
        text.translatesAutoresizingMaskIntoConstraints = false
        let iv = NSImageView()
        // A fixed slot keeps titles aligned. Never scale the symbol to fit it:
        // AppKit already sizes sidebar symbols (larger at the top level, smaller
        // when nested), and shrinking wide ones made them look smaller (M0).
        iv.imageScaling = .scaleNone
        iv.translatesAutoresizingMaskIntoConstraints = false
        count.textColor = .secondaryLabelColor
        // The row's own size (your note): a count reads with the title, only quieter.
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        iconWidth = iv.widthAnchor.constraint(equalToConstant: 22)
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The row's trailing edge: a count, then the pin, in one slot (a row has one or the other today).
        let trailing = NSStackView(views: [count, pin])
        trailing.spacing = 6
        trailing.detachesHiddenViews = true
        trailing.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iv)
        addSubview(text)
        addSubview(trailing)
        imageView = iv
        textField = text
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth,
            text.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            // A long title fades out before the slot, never under it.
            text.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -6),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func showPin(_ on: Bool) { if pin.isHidden == on { pin.isHidden = !on } }

    @objc private func unpin(_ sender: NSButton) { onUnpin?() }

    /// One slot per sidebar size, so titles align at each (S-3): Small 18, Medium 22, Large 26.
    func sizeIconSlot(for style: NSTableView.RowSizeStyle) {
        let width: CGFloat = switch style {
        case .small: 18
        case .large: 26
        default: 22
        }
        if iconWidth.constant != width { iconWidth.constant = width }
    }

    /// AppKit sets the title's font for the row size when the row is added; the count follows it.
    override func layout() {
        super.layout()
        guard let font = textField?.font, count.font?.pointSize != font.pointSize || count.font?.familyName != font.familyName else { return }
        let digits = font.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        count.font = NSFont(descriptor: digits, size: font.pointSize) ?? font
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { count.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor }
    }
}

/// A one-line label whose text, when it doesn't fit, fades out over its last points
/// instead of ending in an ellipsis (a gradient mask, only while it's cut and not being edited).
final class FadingLabel: NSTextField {
    static let fade: CGFloat = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        lineBreakMode = .byClipping
        cell?.truncatesLastVisibleLine = false
        maximumNumberOfLines = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var stringValue: String { didSet { needsLayout = true } }
    override var font: NSFont? { didSet { needsLayout = true } }
    override var isEditable: Bool { didSet { needsLayout = true } }

    override func layout() {
        super.layout()
        let cut = !isEditable && (cell?.cellSize.width ?? 0) > bounds.width + 0.5
        guard cut else { if layer?.mask != nil { layer?.mask = nil }; return }
        wantsLayer = true
        let mask = (layer?.mask as? CAGradientLayer) ?? CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        let w = max(bounds.width, 1)
        mask.locations = [0, NSNumber(value: Double(max(0, (w - Self.fade) / w))), 1]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        CATransaction.commit()
        if layer?.mask !== mask { layer?.mask = mask }
    }
}

/// The sidebar's outline: Return and Delete (or ⌘⌫) act on the selected row.
final class SidebarOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        switch event.keyCode {
        case 36, 76 where mods.isEmpty: onReturn?()                       // Return, Enter
        case 51, 117 where mods.isEmpty || mods == .command: onDelete?()   // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }
}

/// A page on the drag pasteboard: our id (moves in the tree), a link (bit
/// pages take it as text) and a Markdown file promise (Finder, Mail).
nonisolated final class PageDragItem: NSFilePromiseProvider {
    static let pageType = NSPasteboard.PasteboardType("dev.ij5.bit.page")
    var pageId = ""
    var link = ""
    var fileName = "Page.md"
    /// Pinned rows are shortcuts: they drag out, but don't move in the tree.
    var movable = true

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        if movable { types.append(Self.pageType) }
        types.append(.string)
        return types
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .string: link
        case Self.pageType: pageId
        default: super.pasteboardPropertyList(forType: type)
        }
    }
}

/// Clears the sidebar's clicked page once a page menu shown elsewhere closes
/// (its items ran first, as they do in the sidebar).
private final class PageMenuCloser: NSObject, NSMenuDelegate {
    static let shared = PageMenuCloser()
    weak var sidebar: SidebarViewController?

    func menuDidClose(_ menu: NSMenu) { sidebar?.pageMenuClosed() }
}
