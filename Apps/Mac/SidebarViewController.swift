import AppKit
import BitKit

/// Stock NSOutlineView source list in the stock `.sidebar` split item, on the
/// system glass, like Finder (M0-9). Fed by the store (`observeSummaries`).
///
/// Today, Tasks, Journal (the stream), Pinned, Pages (the tree: drag to
/// reorder or nest, rename inline, context menu).
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate,
                                   NSMenuDelegate, NSTextFieldDelegate {

    var onOpen: ((String) -> Void)?
    /// The journal stream or Tasks (`ContentController` ids).
    var onOpenPlace: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// Icon center and title left edge of top-level rows (window coordinates).
    var onCellGeometry: ((CGFloat, CGFloat) -> Void)?

    private let outline = NSOutlineView()
    private var tree = PageTree([])
    private var observations: [StoreObservation] = []
    private var todayLeft = 0
    /// Overdue and today's open tasks (the Tasks row's count).
    private var tasksDue = 0
    private var renamingId: String?
    private var selectedId: String?
    private var isReloading = false
    private var pendingReload = false

    /// Rows. Instances are reused across reloads (by key) so NSOutlineView
    /// keeps expansion state.
    final class Item: NSObject {
        enum Kind: Equatable { case today, journal, tasks, daily, section, page }
        let key: String
        var kind: Kind
        var title = ""
        var summary: PageSummary?
        var children: [Item] = []
        init(key: String, kind: Kind) { self.key = key; self.kind = kind }
        var pageId: String? { kind == .page || kind == .daily ? summary?.id : nil }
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
        outline.registerForDraggedTypes([Self.pasteType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.draggingDestinationFeedbackStyle = .sourceList
        outline.target = self
        outline.action = #selector(clicked(_:))
        outline.doubleAction = #selector(doubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        scroll.documentView = outline
        view = scroll

        observations.append(App.store.observeSummaries { [weak self] summaries in
            self?.tree = PageTree(summaries)
            self?.reload()
        })
        startAgendaObservation()
        // A new day: the Today count follows.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startAgendaObservation() }
        }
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
        agendaObservation = App.store.observeAgenda(DailyNotes.today()) { [weak self] tasks in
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
        let today = item("today", .today)
        today.title = "Today"
        let journal = item("journal", .journal)
        journal.title = "Journal"
        // The journal is the stream (5-1); its days aren't listed here (your note).
        journal.children = []
        let tasks = item("tasks", .tasks)
        tasks.title = "Tasks"
        var rows: [Item] = [today, tasks, journal]
        if !tree.pinned.isEmpty {
            let pinned = item("pinned", .section)
            pinned.title = "Pinned"
            pinned.children = tree.pinned.map { s in
                let i = item("pin:" + s.id, .page)
                i.summary = s
                i.title = s.displayTitle
                i.children = []
                return i
            }
            rows.append(pinned)
        }
        let pages = item("pages", .section)
        pages.title = "Pages"
        func build(_ nodes: [PageTree.Node]) -> [Item] {
            nodes.map { n in
                let i = item(n.id, .page)
                i.summary = n.summary
                i.title = n.summary.displayTitle
                i.children = build(n.children)
                return i
            }
        }
        pages.children = build(tree.roots)
        rows.append(pages)
        roots = rows

        isReloading = true
        outline.reloadData()
        for r in roots where r.kind == .section { outline.expandItem(r) }
        restoreExpansion(roots)
        if let selectedId { selectRow(for: selectedId) }
        isReloading = false
        scheduleGeometryReport()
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
        for i in items where !i.children.isEmpty {
            if expanded.contains(i.key) { outline.expandItem(i) }
            restoreExpansion(i.children)
        }
    }

    /// Selects the row for `id`, expanding its ancestors.
    func reveal(_ id: String) {
        _ = view
        selectedId = id
        if id.hasPrefix(":") {
            isReloading = true
            let key = id == ContentController.journalId ? "journal" : "tasks"
            if let i = cache[key] { outline.selectRowIndexes([outline.row(forItem: i)], byExtendingSelection: false) }
            isReloading = false
            return
        }
        let summary = tree.all[id]
        for a in tree.ancestors(of: id) { if let i = cache[a.id] { outline.expandItem(i) } }
        isReloading = true
        selectRow(for: id)
        isReloading = false
    }

    private func selectRow(for id: String) {
        if id.hasPrefix(":") {
            if let i = cache[id == ContentController.journalId ? "journal" : "tasks"] {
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

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        (item as? Item)?.kind != .section
    }

    func outlineViewItemDidExpand(_ notification: Notification) {
        guard !isReloading, let i = notification.userInfo?["NSObject"] as? Item else { return }
        expanded.insert(i.key)
        UserDefaults.standard.set(Array(expanded), forKey: Self.expandedKey)
    }

    func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !isReloading, let i = notification.userInfo?["NSObject"] as? Item else { return }
        expanded.remove(i.key)
        UserDefaults.standard.set(Array(expanded), forKey: Self.expandedKey)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let i = item as? Item else { return nil }
        if i.kind == .section {
            let cell = outlineView.makeView(withIdentifier: .init("header"), owner: self) as? NSTableCellView ?? makeCell("header", image: false)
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
        case .today: symbol = "sun.max"
        case .journal: symbol = "calendar"
        case .tasks: symbol = "checklist"
        default:
            symbol = i.summary?.symbol ?? "doc.text"
            tint = i.summary?.tint
        }
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = tint
        cell.count.stringValue = i.kind == .today && todayLeft > 0 ? "\(todayLeft)" : i.kind == .tasks && tasksDue > 0 ? "\(tasksDue)" : ""
        cell.setAccessibilityValue(i.kind == .today && todayLeft > 0 ? "\(todayLeft) tasks left" : nil)
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isReloading, let i = outline.item(atRow: outline.selectedRow) as? Item else { return }
        // Only a real change of page navigates (reloads and reveals never do).
        if let id = i.pageId, id == selectedId { return }
        if i.kind == .today, let s = selectedId, tree.all[s]?.dailyDate == DailyNotes.today() { return }
        switch i.kind {
        case .today:
            Task { @MainActor in
                if let page = try? await App.store.dailyPage(DailyNotes.today()) { selectedId = page.id; onOpen?(page.id) }
            }
        case .page, .daily:
            if let id = i.pageId { selectedId = id; onOpen?(id) }
        case .journal:
            guard selectedId != ContentController.journalId else { return }
            selectedId = ContentController.journalId
            onOpenPlace?(ContentController.journalId)
        case .tasks:
            guard selectedId != ContentController.tasksId else { return }
            selectedId = ContentController.tasksId
            onOpenPlace?(ContentController.tasksId)
        default:
            break
        }
    }

    @objc private func clicked(_ sender: Any?) {
        // Journal opens the stream (5-1); its disclosure still lists recent days.
    }

    @objc private func doubleClicked(_ sender: Any?) {
        guard let i = outline.item(atRow: outline.clickedRow) as? Item, let id = i.pageId else { return }
        onOpenInNewWindow?(id)
    }

    private func makeCell(_ id: String, image: Bool) -> NSTableCellView {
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

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let i = item as? Item, i.kind == .page, !i.key.hasPrefix("pin:"), let id = i.pageId else { return nil }
        let p = NSPasteboardItem()
        p.setString(id, forType: Self.pasteType)
        return p
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType),
              let target = item as? Item else { return [] }
        // Into the Pages section (top level) or onto/into a page of the tree.
        if target.kind == .section && target.key != "pages" { return [] }
        if target.kind == .page {
            guard !target.key.hasPrefix("pin:"), let tid = target.pageId else { return [] }
            if tid == id || tree.ancestors(of: tid).contains(where: { $0.id == id }) { return [] }
        } else if target.kind != .section {
            return []
        }
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType), let target = item as? Item else { return false }
        let parent: String? = target.kind == .section ? nil : target.pageId
        var siblings = target.children.compactMap(\.pageId)
        var at = index < 0 ? siblings.count : index
        // The store indexes siblings without the moved page.
        if let old = siblings.firstIndex(of: id) {
            if old < at { at -= 1 }
            siblings.remove(at: old)
        }
        if parent != nil { expanded.insert(target.key); UserDefaults.standard.set(Array(expanded), forKey: Self.expandedKey) }
        Task { try? await App.store.move(id, toParent: parent, index: at) }
        return true
    }

    // MARK: - Context menu

    /// The page under a right-click, if the menu is open; otherwise nil.
    private(set) var clickedPageId: String?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let i = outline.item(atRow: outline.clickedRow) as? Item, let id = i.pageId,
              let summary = tree.all[id] else { clickedPageId = nil; return }
        clickedPageId = id
        menu.addItem(withTitle: "Open in New Window", action: #selector(openInNewWindowMenu(_:)), keyEquivalent: "").target = self
        if summary.kind != .daily {
            menu.addItem(withTitle: "New Subpage", action: #selector(MainWindowController.newSubpage(_:)), keyEquivalent: "")
        }
        menu.addItem(.separator())
        if summary.kind != .daily {
            menu.addItem(withTitle: "Rename", action: #selector(rename(_:)), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Icon & Color…", action: #selector(iconMenu(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: summary.pinned ? "Unpin" : "Pin", action: #selector(togglePin(_:)), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Export as Markdown…", action: #selector(MainWindowController.exportMarkdown(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Move to Trash", action: #selector(MainWindowController.trashPage(_:)), keyEquivalent: "")
    }

    func menuDidClose(_ menu: NSMenu) {
        // Actions run after the menu closes; clear the clicked page on the next turn.
        DispatchQueue.main.async { [weak self] in self?.clickedPageId = nil }
    }

    @objc private func openInNewWindowMenu(_ sender: Any?) {
        if let id = clickedPageId { onOpenInNewWindow?(id) }
    }

    @objc private func togglePin(_ sender: Any?) {
        guard let id = clickedPageId, let s = tree.all[id] else { return }
        Task { try? await App.store.setPinned(id, !s.pinned) }
    }

    @objc private func iconMenu(_ sender: Any?) {
        if let id = clickedPageId { showIconPicker(for: id) }
    }

    func showIconPicker(for id: String) {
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

    // MARK: - Rename (inline, stock text field editing)

    @objc private func rename(_ sender: Any?) {
        guard let id = clickedPageId, let row = rowFor(id),
              let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView,
              let field = cell.textField else { return }
        renamingId = id
        field.isEditable = true
        field.stringValue = tree.all[id]?.title ?? ""
        view.window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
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
    }
}

/// A sidebar row: symbol, title and an optional trailing count (Today's tasks left).
final class SidebarCell: NSTableCellView {
    let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        text.isEditable = false
        text.focusRingType = .none
        let iv = NSImageView()
        // A fixed slot keeps titles aligned. Never scale the symbol to fit it:
        // AppKit already sizes sidebar symbols (larger at the top level, smaller
        // when nested), and shrinking wide ones made them look smaller (M0).
        iv.imageScaling = .scaleNone
        iv.translatesAutoresizingMaskIntoConstraints = false
        count.textColor = .secondaryLabelColor
        // The row's own size (your note): a count reads with the title, only quieter.
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(iv)
        addSubview(text)
        addSubview(count)
        imageView = iv
        textField = text
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 22),
            text.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: text.trailingAnchor, constant: 6),
            count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            count.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
