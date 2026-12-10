import AppKit
import BitKit
import BitTextKit

/// Tasks: every open task line and dated collection row, by section:
/// Overdue, Today, each of the next six days, Later, No Date (`TaskSection`).
///
/// One line a task, in the editor's column: the editor's own checkbox, the
/// title, then at the right the page it is written in and its date. A New
/// Task row leads the list: type, Return, and the task is in today's note,
/// due today, with the field ready for the next one.
///
/// A click opens the task's page; from the keyboard (the list has the focus
/// when Tasks opens) the arrows move, Space checks, Return opens and ⌘↩ opens
/// in a new window. ⌘- and ⇧-clicks select several, and every command takes
/// the whole selection. The right-click menu and the button a row shows under
/// the pointer reschedule (Things 3); so does dragging tasks onto a day (the
/// empty days of the coming week show while a task is dragged), or onto No
/// Date. Overdue's header moves all of them to today. Every reschedule undoes.
final class TasksViewController: NSViewController, NSMenuItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {

    var onOpenPage: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// File ▸ New Task while Tasks is showing lands in the New Task row (`beginNewTask`).
    var onNewTask: (() -> Void)?

    private enum Row: Equatable {
        case add
        case header(TaskSection, Int)
        /// An empty day while a task is dragged: room to drop it.
        case slot(TaskSection)
        case task(TaskItem, TaskSection)

        var isTask: Bool { if case .task = self { true } else { false } }
        var isHeader: Bool { if case .header = self { true } else { false } }
    }

    /// A task dragged within Tasks: its id.
    private static let taskType = NSPasteboard.PasteboardType("dev.ij5.bit.task")

    let scrollView = NSScrollView()
    private let table = TasksTableView()
    private var scrollObserver: (any NSObjectProtocol)?

    isolated deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }
    private let empty = NSTextField(labelWithString: "No Open Tasks")
    private let emptyDetail = NSTextField(wrappingLabelWithString: TaskWording.emptyDetail)
    private var rows: [Row] = [.add]
    private var observation: StoreObservation?
    private let linger = TaskLinger()
    /// Tasks ticked a moment ago: their rows animate the tick when they are next configured.
    private var justChecked: Set<String> = []

    override func loadView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let column = NSTableColumn(identifier: .init("task"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.backgroundColor = .clear
        table.rowSizeStyle = .custom
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.floatsGroupRows = false
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        // A click selects (and starts a new task in its row); a double click opens, as in Finder and Reminders.
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        table.onSpace = { [weak self] in self?.toggleSelected() }
        table.onReturn = { [weak self] newWindow in self?.openSelected(newWindow: newWindow) }
        // Drag tasks onto a day; out of Tasks a task is its text.
        table.registerForDraggedTypes([Self.taskType])
        table.setDraggingSourceOperationMask(.move, forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.draggingDestinationFeedbackStyle = .none
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        scrollView.documentView = table
        // The row under the pointer moves with a scroll (the pointer stays put).
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scrollView.contentView,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.table.refreshHover() }
        }

        let root = NSView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        // The system's text styles (Title 2 over Body); the way forward is the New Task row above.
        empty.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
        empty.textColor = .secondaryLabelColor
        emptyDetail.textColor = .tertiaryLabelColor
        emptyDetail.alignment = .center
        let emptyStack = NSStackView(views: [empty, emptyDetail])
        emptyStack.orientation = .vertical
        emptyStack.spacing = 6
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -20),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: root.leadingAnchor, constant: 20),
            emptyDetail.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
        ])
        view = root
    }

    /// Tasks opened: the list takes the keys (arrows, Space, Return).
    func focus() {
        pendingFocus = true
        applyFocus()
    }
    private var pendingFocus = false

    private func applyFocus() {
        guard pendingFocus, let window = view.window else { return }
        guard let first = rows.firstIndex(where: \.isTask) else {
            // Nothing to move through yet: the New Task row is where to start.
            pendingFocus = false
            beginNewTask()
            return
        }
        pendingFocus = false
        window.makeFirstResponder(table)
        if table.selectedRow < 0 {
            table.selectRowIndexes([first], byExtendingSelection: false)
            table.scrollRowToVisible(first)
        }
    }

    /// The caret in the New Task row.
    func beginNewTask() {
        _ = view
        table.scrollRowToVisible(0)
        guard let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? TaskAddCell else { return }
        view.window?.makeFirstResponder(cell.field)
    }

    func start() {
        _ = view
        guard observation == nil else { return }
        linger.onChange = { [weak self] in self?.rebuild() }
        linger.undoManager = { [weak self] in self?.view.window?.undoManager }
        observation = App.store.observeTasks { [weak self] groups in
            self?.linger.update(groups)
            self?.rebuild()
        }
    }

    func stop() {
        observation?.cancel()
        observation = nil
        linger.reset()
    }

    private func rebuild() {
        var out: [Row] = [.add]
        for (s, items) in linger.shown {
            out.append(.header(s, items.filter { !$0.checked }.count))
            out += items.isEmpty ? [.slot(s)] : items.map { Row.task($0, s) }
        }
        let old = rows
        let selected = table.selectedRowIndexes.filter { $0 < old.count }
        let selectedKeys = Set(selected.map { Self.key(old[$0]) })
        // The New Task field keeps its text and the caret through a reload.
        let adding = (table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? TaskAddCell)?.field
        let typing = adding.flatMap { $0.currentEditor() != nil ? $0.stringValue : nil }
        rows = out
        if !animateChanges(from: old) {
            let scroll = scrollView.contentView.bounds.origin
            table.reloadData()
            if let typing { restoreTyping(typing) }
            scrollView.contentView.scroll(to: scroll)
        }
        table.refreshHover()
        // The selection stays on its tasks (or, when they left, the row that took the first one's place).
        if !selectedKeys.isEmpty, table.window?.firstResponder === table {
            var keep = IndexSet(rows.indices.filter { rows[$0].isTask && selectedKeys.contains(Self.key(rows[$0])) })
            if keep.isEmpty, let first = selected.first {
                let row = min(first, rows.count - 1)
                if row >= 0, rows[row].isTask { keep = [row] }
            }
            if !keep.isEmpty { table.selectRowIndexes(keep, byExtendingSelection: false) }
        }
        let isEmpty = rows.count == 1
        empty.isHidden = !isEmpty
        emptyDetail.isHidden = !isEmpty
        applyFocus()
    }

    private func restoreTyping(_ text: String) {
        guard let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? TaskAddCell else { return }
        cell.field.stringValue = text
        view.window?.makeFirstResponder(cell.field)
        cell.field.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    private static func key(_ row: Row) -> String {
        switch row {
        case .add: "add"
        case .header(let s, _): "h:" + key(s)
        case .slot(let s): "s:" + key(s)
        case .task(let item, _): item.id
        }
    }

    private static func key(_ s: TaskSection) -> String {
        switch s {
        case .overdue: "overdue"
        case .today: "today"
        case .day(let iso): iso
        case .later: "later"
        case .noDate: "none"
        }
    }

    /// Rows that leave (a checked task after its moment, `TaskLinger`; a task moved to
    /// another day) fade out and the rows below slide up; rows that arrive (a task just
    /// typed or moved, a day's header) fade in; rows that only changed (a header's count)
    /// redraw in place. The stock table animations, instead of the list redrawing; the New
    /// Task row is never touched, so its field keeps the text and the caret. False for the
    /// first fill or a change too big to animate: then the table reloads.
    private func animateChanges(from old: [Row]) -> Bool {
        guard old.count > 1, rows.count > 1, table.window != nil else { return false }
        let oldKeys = old.map(Self.key), newKeys = rows.map(Self.key)
        let diff = newKeys.difference(from: oldKeys)
        guard diff.count <= 60 else { return false }
        var removed = IndexSet(), inserted = IndexSet()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !removed.isEmpty || !inserted.isEmpty {
            // Within one update the table applies these in turn: the removals by their old
            // places, then the insertions by their new ones (as `CollectionDifference` counts them).
            table.beginUpdates()
            if !removed.isEmpty { table.removeRows(at: removed, withAnimation: reduce ? [] : [.effectFade, .slideUp]) }
            if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: reduce ? [] : [.effectFade, .slideDown]) }
            table.endUpdates()
        }
        var before: [String: Row] = [:]
        for row in old { before[Self.key(row)] = row }
        let changed = IndexSet(rows.indices.filter { i in
            i > 0 && !inserted.contains(i) && before[newKeys[i]].map { $0 != rows[i] } == true
        })
        if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: [0]) }
        return true
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows[row].isHeader }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch rows[row] {
        case .add: 40
        case .header: 36
        case .slot: 26
        case .task: 30
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = tableView.makeView(withIdentifier: TaskRowView.id, owner: self) as? TaskRowView ?? TaskRowView()
        view.isTask = rows[row].isTask
        view.hovered = row == table.hoveredRow
        view.dropEdges = table.dropEdges(row)
        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].isTask }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .add:
            let cell = tableView.makeView(withIdentifier: TaskAddCell.id, owner: self) as? TaskAddCell ?? TaskAddCell()
            cell.field.delegate = self
            return cell
        case .header(let s, let count):
            let cell = tableView.makeView(withIdentifier: .init("header"), owner: self) as? TaskHeaderCell ?? TaskHeaderCell()
            cell.configure(s, count: count)
            cell.onMoveToToday = s == .overdue ? { [weak self] in self?.moveOverdueToToday() } : nil
            return cell
        case .slot:
            return tableView.makeView(withIdentifier: TaskSlotCell.id, owner: self) as? TaskSlotCell ?? TaskSlotCell()
        case .task(let item, let section):
            let cell = tableView.makeView(withIdentifier: TaskCell.id, owner: self) as? TaskCell ?? TaskCell()
            let animate = item.checked && justChecked.remove(item.id) != nil
            cell.configure(item, section: section, animateCheck: animate)
            cell.onToggle = { [weak self] in self?.check(item) }
            cell.onReschedule = { [weak self, weak cell] in
                guard let self, let cell else { return }
                let menu = self.rescheduleMenu(for: self.targets(clicked: item))
                menu.popUp(positioning: nil, at: NSPoint(x: cell.rescheduleAnchor.minX, y: cell.rescheduleAnchor.minY - 4), in: cell)
            }
            return cell
        }
    }

    /// The box or Space: ticks an open task, unticks one still lingering (it stays, open).
    private func check(_ item: TaskItem) {
        if !linger.contains(item.id) { justChecked.insert(item.id) }
        linger.toggle(item)
        rebuild()
    }

    @objc private func clicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, case .add = rows[row] else { return }
        beginNewTask()
    }

    @objc private func doubleClicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, case .task(let item, _) = rows[row] else { return }
        onOpenPage?(item.page.id)
    }

    // MARK: - Drag and drop: onto a day

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard case .task(let item, _) = rows[row], !item.checked else { return nil }
        let p = NSPasteboardItem()
        p.setString(item.id, forType: Self.taskType)
        p.setString(item.text, forType: .string)
        return p
    }

    /// A drag starts: the empty days of the coming week show, to drop on.
    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
                   forRowIndexes rowIndexes: IndexSet) {
        linger.showsEmptyDays = true
        rebuild()
    }

    func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                   operation: NSDragOperation) {
        table.dropHighlight = nil
        linger.showsEmptyDays = false
        rebuild()
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard (info.draggingSource as? NSTableView) === table, let drop = dropTarget(row: row, operation: dropOperation),
              TaskMoves.canMove(draggedItems(info), to: drop.due) else {
            table.dropHighlight = nil
            return []
        }
        // The drop is on the section (its header), never between two rows: a day has no order to keep.
        table.setDropRow(drop.row, dropOperation: .on)
        table.dropHighlight = drop.highlight
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        table.dropHighlight = nil
        guard let drop = dropTarget(row: row, operation: dropOperation) else { return false }
        let items = draggedItems(info)
        guard TaskMoves.canMove(items, to: drop.due) else { return false }
        TaskMoves.move(items, to: drop.due, undoManager: view.window?.undoManager)
        return true
    }

    /// The open tasks on the drag's pasteboard, as Tasks shows them now.
    private func draggedItems(_ info: any NSDraggingInfo) -> [TaskItem] {
        let ids = Set(info.draggingPasteboard.pasteboardItems?.compactMap { $0.string(forType: Self.taskType) } ?? [])
        return rows.compactMap { if case .task(let item, _) = $0, ids.contains(item.id), !item.checked { item } else { nil } }
    }

    /// Where a drop at `row` lands: the section it falls in (the row it retargets to, its
    /// header, and the rows to light up), and the date it gives. A day gives its date and No
    /// Date none; in Later a drop is on one task and gives that task's date; Overdue and the
    /// New Task row take nothing. Its own result maps to itself (`acceptDrop` gets it back).
    private func dropTarget(row: Int, operation: NSTableView.DropOperation) -> (row: Int, due: TaskDue, highlight: IndexSet)? {
        let r = operation == .above ? row - 1 : row
        guard r >= 1, r < rows.count, let header = (1...r).reversed().first(where: { rows[$0].isHeader }),
              case .header(let section, _) = rows[header] else { return nil }
        let today = DailyNotes.today()
        if section == .later {
            guard case .task(let near, _) = rows[r], let due = section.dropDue(today: today, near: near) else { return nil }
            return (r, due, [r])
        }
        guard let due = section.dropDue(today: today) else { return nil }
        let end = rows[(header + 1)...].firstIndex(where: \.isHeader) ?? rows.count
        return (header, due, IndexSet(header..<end))
    }

    // MARK: - Menu bar (Edit ▸ Mark as Done, Edit ▸ Reschedule): the selected tasks

    @objc func markTaskDone(_ sender: Any?) {
        for item in selectedItems where !item.checked { check(item) }
    }

    /// Edit ▸ Reschedule ▸ Today / Tomorrow / Next Week (tag: the choice), Pick Date… (tag -1), Remove Date (tag -2).
    @objc func rescheduleTask(_ sender: NSMenuItem) {
        // Ticked tasks (still lingering) keep their date, as in the context menu.
        let items = selectedItems.filter { !$0.checked }
        guard !items.isEmpty else { return }
        menuItems = items
        if sender.tag == -1 { return menuPickDate(sender) }
        guard let due = Self.due(forTag: sender.tag) else { return }
        TaskMoves.move(items, to: due, undoManager: view.window?.undoManager)
    }

    /// A Reschedule item's date: a choice (its index), or Remove Date (-2).
    private static func due(forTag tag: Int) -> TaskDue? {
        if tag == -2 { return TaskDue.none }
        let choices = Reschedule.choices()
        return choices.indices.contains(tag) ? .on(choices[tag].iso) : nil
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(markTaskDone(_:)):
            return selectedItems.contains { !$0.checked }
        case #selector(rescheduleTask(_:)):
            let tasks = selectedItems.filter { !$0.checked }
            guard !tasks.isEmpty else { return false }
            if item.tag == -1 { return true }
            guard let due = Self.due(forTag: item.tag) else { return false }
            if case .on(let iso) = due { item.state = tasks.allSatisfy { $0.due == iso } ? .on : .off }
            return TaskMoves.canMove(tasks, to: due)
        default:
            return true
        }
    }

    private var selectedItems: [TaskItem] {
        table.selectedRowIndexes.compactMap { row in
            guard row < rows.count, case .task(let item, _) = rows[row] else { return nil }
            return item
        }
    }

    /// What a row's command acts on: the whole selection when the row is in it, else that row's task.
    private func targets(clicked item: TaskItem) -> [TaskItem] {
        let selected = selectedItems
        return selected.contains { $0.id == item.id } ? selected : [item]
    }

    private func toggleSelected() {
        let items = selectedItems.filter { !$0.checked || linger.contains($0.id) }
        guard !items.isEmpty else { NSSound.beep(); return }
        for item in items { check(item) }
    }

    private func openSelected(newWindow: Bool) {
        guard let item = selectedItems.first else { return }
        newWindow ? onOpenInNewWindow?(item.page.id) : onOpenPage?(item.page.id)
    }

    /// Overdue's Move to Today: every overdue task, today (one undo).
    private func moveOverdueToToday() {
        let overdue = linger.shown.first { $0.section == .overdue }?.items.filter { !$0.checked } ?? []
        TaskMoves.move(overdue, to: .on(DailyNotes.today()), undoManager: view.window?.undoManager)
    }

    // MARK: - Checks (`-BitShow tasks:tick`)

    /// The rows as text: "+", "Overdue 6", "[ ] Water the plants | Journal | Nov 17".
    func checkRowTitles() -> [String] {
        rows.map { row in
            switch row {
            case .add: "+"
            case .header(let s, let n): "\(TaskWording.title(s)) \(n)"
            case .slot: "-"
            case .task(let item, let s):
                "[\(item.checked ? "x" : " ")] \(item.text) | \(TaskWording.source(of: item)) | \(TaskWording.rowsShowDate(s) ? item.due.map { DailyNotes.dueWords($0) } ?? "" : "")"
            }
        }
    }

    /// The first open task that doesn't repeat (a repeating one moves on instead of staying), ticked as by a click on its box.
    func checkTickFirst() {
        for case .task(let item, _) in rows where !item.checked && item.repeats == nil { return check(item) }
    }

    /// `-BitShow tasks:drag`: the list as a drag shows it (the empty days in, or not), and the
    /// drop block lit on `section` (nil: none).
    func checkDragState(_ dragging: Bool, lit section: TaskSection? = nil) {
        linger.showsEmptyDays = dragging
        rebuild()
        let header = section.flatMap { s in rows.firstIndex { Self.key($0) == "h:" + Self.key(s) } }
        table.dropHighlight = header.flatMap { dropTarget(row: $0, operation: .on)?.highlight }
        // In sight for the capture, a few rows of the section before it above.
        if let header { table.scroll(NSPoint(x: 0, y: table.rect(ofRow: max(header - 4, 0)).minY)) }
    }

    /// The first open task outside `section` that can go there, dropped on its header as
    /// `acceptDrop` drops it. Returns its title, nil when there was none or the drop was refused.
    func checkDropFirst(on section: TaskSection) -> String? {
        guard let header = rows.firstIndex(where: { Self.key($0) == "h:" + Self.key(section) }),
              let drop = dropTarget(row: header, operation: .on) else { return nil }
        for case .task(let item, let s) in rows where s != section && !item.checked && !item.isRow && drop.due.changes(item) {
            TaskMoves.move([item], to: drop.due, undoManager: view.window?.undoManager)
            return item.text
        }
        return nil
    }

    // MARK: - New Task

    /// Return in the New Task row: the task goes to today's note, due today (so it shows
    /// right under the field), and the field is ready for the next. Esc and ↓ leave for the list.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let text = control.stringValue.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return true }
            control.stringValue = ""
            Task { _ = try? await App.store.addTask(text) }
            return true
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSResponder.moveDown(_:)):
            if selector == #selector(NSResponder.cancelOperation(_:)) { control.stringValue = "" }
            guard let first = rows.firstIndex(where: \.isTask) else { return true }
            view.window?.makeFirstResponder(table)
            if table.selectedRow < 0 { table.selectRowIndexes([first], byExtendingSelection: false) }
            return true
        default:
            return false
        }
    }

    // MARK: - Context menu (Open, Reschedule)

    /// The tasks under the right-click (the selection when it is on one of them) or the selected ones.
    private var menuItems: [TaskItem] = []
    /// The task right-clicked itself: what Open Page opens.
    private var menuClicked: TaskItem?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < rows.count, case .task(let item, _) = rows[row] else { menuItems = []; menuClicked = nil; return }
        let items = targets(clicked: item)
        menuClicked = item
        menuItems = items
        func add(_ title: String, _ action: Selector) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
        }
        add("Open Page", #selector(menuOpen(_:)))
        add("Open in New Window", #selector(menuOpenInNewWindow(_:)))
        menu.addItem(.separator())
        if items.contains(where: { !$0.checked }) { add("Mark as Done", #selector(menuCheck(_:))) }
        let open = items.filter { !$0.checked }
        if !open.isEmpty {
            let r = menu.addItem(withTitle: "Reschedule", action: nil, keyEquivalent: "")
            r.submenu = rescheduleMenu(for: open)
        }
    }

    /// Today, Tomorrow, Next Week, Pick Date…, Remove Date: the context menu's submenu and the row's own button.
    private func rescheduleMenu(for items: [TaskItem]) -> NSMenu {
        menuItems = items
        let menu = NSMenu(title: "Reschedule")
        menu.autoenablesItems = false
        for (n, choice) in Reschedule.choices().enumerated() {
            let i = menu.addItem(withTitle: choice.title, action: #selector(menuReschedule(_:)), keyEquivalent: "")
            i.target = self
            i.tag = n
            i.state = items.allSatisfy { $0.due == choice.iso } ? .on : .off
            i.isEnabled = TaskMoves.canMove(items, to: .on(choice.iso))
        }
        menu.addItem(.separator())
        let pick = menu.addItem(withTitle: "Pick Date…", action: #selector(menuPickDate(_:)), keyEquivalent: "")
        pick.target = self
        if TaskMoves.canMove(items, to: .none) {
            let remove = menu.addItem(withTitle: "Remove Date", action: #selector(menuReschedule(_:)), keyEquivalent: "")
            remove.target = self
            remove.tag = -2
        }
        return menu
    }

    @objc private func menuOpen(_ sender: Any?) { if let id = menuClicked?.page.id { onOpenPage?(id) } }
    @objc private func menuOpenInNewWindow(_ sender: Any?) { if let id = menuClicked?.page.id { onOpenInNewWindow?(id) } }
    @objc private func menuCheck(_ sender: Any?) { for item in menuItems where !item.checked { check(item) } }

    @objc private func menuReschedule(_ sender: NSMenuItem) {
        guard !menuItems.isEmpty, let due = Self.due(forTag: sender.tag) else { return }
        TaskMoves.move(menuItems, to: due, undoManager: view.window?.undoManager)
    }

    private var datePopover: NSPopover?

    /// Reschedule ▸ Pick Date…: the stock calendar, hung from the (first) task's row.
    @objc private func menuPickDate(_ sender: Any?) {
        guard let item = menuItems.first, let row = rows.firstIndex(where: { Self.key($0) == item.id }),
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return }
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.calendar = JournalSettings.calendar
        picker.dateValue = item.due.flatMap { DailyNotes.date(fromISO: $0) } ?? Date()
        picker.sizeToFit()
        let box = NSView(frame: NSRect(x: 0, y: 0, width: picker.frame.width + 24, height: picker.frame.height + 24))
        picker.frame.origin = NSPoint(x: 12, y: 12)
        box.addSubview(picker)
        let vc = NSViewController()
        vc.view = box
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = vc
        datePopover = popover
        pickedItems = menuItems
        picker.target = self
        picker.action = #selector(datePicked(_:))
        popover.show(relativeTo: cell.bounds, of: cell, preferredEdge: .maxY)
    }
    private var pickedItems: [TaskItem] = []

    @objc private func datePicked(_ sender: NSDatePicker) {
        datePopover?.close()
        TaskMoves.move(pickedItems, to: .on(DailyNotes.isoDate(sender.dateValue)), undoManager: view.window?.undoManager)
    }
}

// MARK: - The checkbox

/// The editor's task box as a control, made of layers so a tick can be seen:
/// the box fills with the accent and settles on a spring, and its check
/// draws itself. The same shapes `ListMarks.drawTaskBox` draws in the text.
final class TaskCheckbox: NSControl {
    static let side: CGFloat = 14
    private(set) var isChecked = false
    /// On an emphasized selection (white on the accent).
    var onSelection = false { didSet { if onSelection != oldValue { needsDisplay = true } } }
    private let box = CAShapeLayer()
    private let check = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        box.lineWidth = 1.5
        check.fillColor = nil
        check.lineCap = .round
        check.lineJoin = .round
        check.lineWidth = max(1.6, Self.side * 0.13)
        layer?.addSublayer(box)
        box.addSublayer(check)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    /// A 22 pt target around a 14 pt box.
    override var intrinsicContentSize: NSSize { NSSize(width: 22, height: 22) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func layout() {
        super.layout()
        let s = Self.side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        box.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        box.position = CGPoint(x: bounds.midX, y: bounds.midY)
        check.frame = box.bounds
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: s * 0.27, y: s * 0.52))
        mark.addLine(to: CGPoint(x: s * 0.44, y: s * 0.70))
        mark.addLine(to: CGPoint(x: s * 0.75, y: s * 0.31))
        check.path = mark
        CATransaction.commit()
        applyLook()
    }

    override func updateLayer() { applyLook() }

    private func applyLook() {
        let s = Self.side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isChecked {
                box.path = CGPath(roundedRect: box.bounds, cornerWidth: s * 0.3, cornerHeight: s * 0.3, transform: nil)
                box.fillColor = (onSelection ? NSColor.alternateSelectedControlTextColor : .controlAccentColor).cgColor
                box.strokeColor = nil
                check.strokeColor = (onSelection ? NSColor.controlAccentColor : .white).cgColor
                check.strokeEnd = 1
            } else {
                box.path = CGPath(roundedRect: box.bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: s * 0.28, cornerHeight: s * 0.28, transform: nil)
                box.fillColor = nil
                box.strokeColor = (onSelection ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.8) : .tertiaryLabelColor).cgColor
                check.strokeEnd = 0
            }
        }
        CATransaction.commit()
    }

    func setChecked(_ on: Bool, animated: Bool) {
        let was = isChecked
        isChecked = on
        applyLook()
        guard animated, on, !was, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // The fill arrives and settles; the check draws a beat later.
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.72
        pop.toValue = 1
        pop.mass = 1
        pop.stiffness = 420
        pop.damping = 18
        pop.duration = pop.settlingDuration
        box.add(pop, forKey: "pop")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.2
        fade.toValue = 1
        fade.duration = 0.1
        box.add(fade, forKey: "fade")
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.beginTime = CACurrentMediaTime() + 0.07
        draw.duration = 0.2
        draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
        draw.fillMode = .backwards
        check.add(draw, forKey: "draw")
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        box.setAffineTransform(CGAffineTransform(scaleX: 0.88, y: 0.88))
        var inside = true
        while let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) {
            inside = bounds.insetBy(dx: -4, dy: -4).contains(convert(next.locationInWindow, from: nil))
            box.setAffineTransform(inside ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity)
            if next.type == .leftMouseUp { break }
        }
        box.setAffineTransform(.identity)
        if inside { sendAction(action, to: target) }
    }
}

// MARK: - Cells

/// "Overdue 6", "Friday Dec 12 2": the section's name, a day's date, and how many are
/// open, at the checkboxes' edge. Overdue's carries Move to Today at the right (Todoist).
final class TaskHeaderCell: NSTableCellView {
    var onMoveToToday: (() -> Void)? { didSet { move.isHidden = onMoveToToday == nil } }
    private let label = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let move = NSButton(title: "Move to Today", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        identifier = .init("header")
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        move.isBordered = false
        move.bezelStyle = .accessoryBarAction
        move.controlSize = .small
        move.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        move.contentTintColor = .controlAccentColor
        move.target = self
        move.action = #selector(moveClicked)
        move.isHidden = true
        let stack = NSStackView(views: [label, detail, count])
        stack.spacing = 6
        stack.alignment = .firstBaseline
        let column = TaskColumn.add(to: self)
        for v in [stack, move] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; column.addSubview(v) }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.boxEdge),
            stack.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -6),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: move.leadingAnchor, constant: -12),
            move.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -4),
            move.firstBaselineAnchor.constraint(equalTo: label.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ s: TaskSection, count n: Int) {
        let today = DailyNotes.today()
        label.stringValue = TaskWording.title(s, today: today)
        label.textColor = s == .overdue ? .systemRed : .labelColor
        detail.stringValue = TaskWording.detail(s, today: today) ?? ""
        detail.isHidden = detail.stringValue.isEmpty
        count.stringValue = n > 0 ? "\(n)" : ""
    }

    @objc private func moveClicked() { onMoveToToday?() }
}

/// An empty day while a task is dragged: room under its header to drop on.
final class TaskSlotCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("task-slot")
    private let label = NSTextField(labelWithString: "No Tasks")

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .tertiaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        let column = TaskColumn.add(to: self)
        column.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.textEdge),
            label.centerYAnchor.constraint(equalTo: column.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The New Task row: a plus where a task's box stands, and a field.
final class TaskAddCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("task-add")
    let field = NSTextField()
    private let plus = NSImageView()

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        plus.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        plus.contentTintColor = .tertiaryLabelColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.placeholderString = "New Task"
        field.allowsWritingTools = false
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityLabel("New Task")
        let column = TaskColumn.add(to: self)
        let rule = NSBox()
        rule.boxType = .separator
        for v in [plus, field, rule] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; column.addSubview(v) }
        NSLayoutConstraint.activate([
            plus.centerXAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.boxEdge + TaskCheckbox.side / 2),
            plus.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.textEdge - 2),
            field.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -8),
            field.centerYAnchor.constraint(equalTo: column.centerYAnchor, constant: 2),
            rule.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.boxEdge),
            rule.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -8),
            rule.bottomAnchor.constraint(equalTo: column.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

final class TaskCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("task")
    var onToggle: (() -> Void)?
    var onReschedule: (() -> Void)?
    private let box = TaskCheckbox()
    private let title = NSTextField(labelWithString: "")
    private let repeats = NSImageView()
    private let source = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")
    private let more = NSButton()
    /// The line through a ticked task's title: a layer, so it can be drawn across.
    private let strike = CAShapeLayer()
    private var item: TaskItem?
    private var overdue = false

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        wantsLayer = true
        box.target = self
        box.action = #selector(toggled)
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        repeats.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Repeats")
        repeats.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize - 1, weight: .medium)
        source.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        source.lineBreakMode = .byTruncatingTail
        date.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        date.alignment = .right
        more.image = NSImage(systemSymbolName: "calendar", accessibilityDescription: "Reschedule")
        more.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        more.isBordered = false
        more.bezelStyle = .accessoryBarAction
        more.contentTintColor = .secondaryLabelColor
        more.toolTip = "Reschedule"
        more.target = self
        more.action = #selector(rescheduleClicked)
        more.isHidden = true
        let meta = NSStackView(views: [source, date])
        meta.spacing = 10
        meta.alignment = .firstBaseline
        let column = TaskColumn.add(to: self)
        for v in [box, title, repeats, meta, more] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; column.addSubview(v) }
        title.setContentCompressionResistancePriority(.init(250), for: .horizontal)
        title.setContentHuggingPriority(.init(251), for: .horizontal)
        source.setContentCompressionResistancePriority(.init(200), for: .horizontal)
        date.setContentCompressionResistancePriority(.required, for: .horizontal)
        repeats.setContentCompressionResistancePriority(.required, for: .horizontal)
        let boxInset = (box.intrinsicContentSize.width - TaskCheckbox.side) / 2
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.boxEdge - boxInset),
            box.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            title.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.textEdge),
            title.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            repeats.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 5),
            repeats.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            repeats.trailingAnchor.constraint(lessThanOrEqualTo: meta.leadingAnchor, constant: -12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: meta.leadingAnchor, constant: -12),
            meta.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -TaskColumn.trailingSlot),
            meta.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            more.centerXAnchor.constraint(equalTo: column.trailingAnchor, constant: -TaskColumn.trailingSlot / 2 + 2),
            more.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            // The macOS minimum click target (HIG Layout: 20×20 pt).
            more.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            more.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
        ])
        strike.fillColor = nil
        strike.lineWidth = 1
        strike.lineCap = .round
        layer?.addSublayer(strike)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ item: TaskItem, section: TaskSection, animateCheck: Bool) {
        self.item = item
        box.setChecked(item.checked, animated: animateCheck)
        // A ticked task still lingering takes a click: it unticks (and stays).
        box.isEnabled = item.repeats == nil || !item.checked
        title.stringValue = item.text.isEmpty ? PageText.untitled : item.text
        repeats.isHidden = item.repeats == nil
        repeats.toolTip = item.repeatsLabel
        let today = DailyNotes.today()
        let label = TaskWording.source(of: item, today: today)
        source.stringValue = label
        source.isHidden = label.isEmpty
        // A day's header says the day already.
        let due = TaskWording.rowsShowDate(section) ? item.due : nil
        date.stringValue = due.map { DailyNotes.dueWords($0, today: today) } ?? ""
        date.isHidden = due == nil
        overdue = item.isOverdue(today: today)
        applyColors()
        needsLayout = true
        if animateCheck, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            layoutSubtreeIfNeeded()
            let draw = CABasicAnimation(keyPath: "strokeEnd")
            draw.fromValue = 0
            draw.toValue = 1
            draw.beginTime = CACurrentMediaTime() + 0.1
            draw.duration = 0.24
            draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
            draw.fillMode = .backwards
            strike.add(draw, forKey: "draw")
        }
    }

    /// A selected row is white on the accent: the red date and the gray page name follow (S-5).
    override var backgroundStyle: NSView.BackgroundStyle { didSet { applyColors() } }

    private func applyColors() {
        let emphasized = backgroundStyle == .emphasized
        let checked = item?.checked ?? false
        let quiet: NSColor = emphasized ? .alternateSelectedControlTextColor.withAlphaComponent(0.75) : .secondaryLabelColor
        title.textColor = emphasized ? .alternateSelectedControlTextColor
            : (checked || (item?.text.isEmpty ?? false)) ? .secondaryLabelColor : .labelColor
        source.textColor = quiet
        date.textColor = emphasized ? .alternateSelectedControlTextColor : overdue ? .systemRed : .secondaryLabelColor
        repeats.contentTintColor = emphasized ? .alternateSelectedControlTextColor.withAlphaComponent(0.6) : .tertiaryLabelColor
        more.contentTintColor = quiet
        box.onSelection = emphasized
        effectiveAppearance.performAsCurrentDrawingAppearance {
            strike.strokeColor = (emphasized ? NSColor.alternateSelectedControlTextColor : .secondaryLabelColor).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func layout() {
        super.layout()
        // Through the title's text, as far as the text goes.
        guard item?.checked == true, let column = title.superview else { strike.path = nil; return }
        let frame = convert(title.frame, from: column)
        let width = min(frame.width, ceil(title.attributedStringValue.size().width))
        let y = (frame.midY - 0.5).rounded() + 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: frame.minX + 1, y: y))
        path.addLine(to: CGPoint(x: frame.minX + width - 1, y: y))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strike.frame = bounds
        strike.path = path
        CATransaction.commit()
    }

    /// The row is under the pointer (or selected): its reschedule button shows.
    var showsActions = false {
        didSet { more.isHidden = !showsActions || (item?.checked ?? true) }
    }

    /// Where the reschedule menu hangs from.
    var rescheduleAnchor: NSRect { convert(more.frame, from: more.superview) }

    @objc private func toggled() { onToggle?() }
    @objc private func rescheduleClicked() { onReschedule?() }
}

/// A readable column in the middle of a wide row: the editor's standard width.
enum TaskColumn {
    static let maxWidth: CGFloat = 680
    /// Where a checkbox's left edge stands in the column, and where a task's text starts.
    static let boxEdge: CGFloat = 6
    static let textEdge: CGFloat = 28
    /// The room at a row's end for the button it shows under the pointer.
    static let trailingSlot: CGFloat = 30

    static func add(to cell: NSView) -> NSView {
        let column = NSView()
        column.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(column)
        let fill = column.widthAnchor.constraint(equalTo: cell.widthAnchor, constant: -24)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: cell.topAnchor),
            column.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
            column.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            column.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            fill,
        ])
        return column
    }
}


/// Tasks' table: Space checks, Return opens (⌘↩ in a new window). It owns the hover: one
/// tracking area (made once; `.inVisibleRect` follows scrolling) names the row under the
/// pointer, so at most one row shows it, whatever scrolls, rebuilds or animates.
final class TasksTableView: NSTableView {
    var onSpace: (() -> Void)?
    var onReturn: ((_ newWindow: Bool) -> Void)?

    /// The row under the pointer, -1 for none.
    private(set) var hoveredRow = -1
    private var hoverArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                  owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        setHover(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        setHover(row(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHover(-1)
    }

    /// After a scroll or a rebuild: the row now under the pointer (it didn't move).
    func refreshHover() {
        guard let window, window.isKeyWindow else { return setHover(-1) }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        setHover(visibleRect.contains(p) ? row(at: p) : -1)
    }

    /// Exactly the hovered row shows it; every other row drops it.
    func setHover(_ row: Int) {
        hoveredRow = row
        enumerateAvailableRowViews { view, r in (view as? TaskRowView)?.hovered = r == row }
    }

    /// The rows a drag would drop into (a day's header and its tasks, or one task in Later), lit as one block.
    var dropHighlight: IndexSet? {
        didSet {
            guard dropHighlight != oldValue else { return }
            enumerateAvailableRowViews { view, r in (view as? TaskRowView)?.dropEdges = dropEdges(r) }
        }
    }

    /// Whether `row` is lit for a drop, and whether it is the block's first or last row.
    func dropEdges(_ row: Int) -> TaskRowView.DropEdges? {
        guard let rows = dropHighlight, rows.contains(row) else { return nil }
        return .init(top: row == rows.first, bottom: row == rows.last)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        dropHighlight = nil
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        switch event.keyCode {
        case 49 where mods.isEmpty: onSpace?()
        case 36, 76 where mods.isEmpty || mods == .command: onReturn?(mods == .command)
        default: super.keyDown(with: event)
        }
    }
}

/// A task's row: the system's selection behind the readable column only (the
/// rows' content sits in the middle of a wide window), a quiet fill under the
/// pointer, and the row's reschedule button while either holds.
final class TaskRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("task-row")
    var isTask = false { didSet { if !isTask { hovered = false } } }
    /// Set by the table (`TasksTableView.setHover`), never by the row's own tracking.
    var hovered = false { didSet { if hovered != oldValue { needsDisplay = true; updateActions() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.id
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var columnRect: NSRect {
        let width = min(bounds.width - 24, TaskColumn.maxWidth) + 8
        return NSRect(x: ((bounds.width - width) / 2).rounded(), y: 1, width: width, height: bounds.height - 2)
    }

    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        NSBezierPath(roundedRect: columnRect, xRadius: 6, yRadius: 6).fill()
    }

    struct DropEdges: Equatable {
        var top: Bool
        var bottom: Bool
    }

    /// Part of the block a drag would drop into (`TasksTableView.dropHighlight`): rounded only at the block's ends.
    var dropEdges: DropEdges? { didSet { if dropEdges != oldValue { needsDisplay = true } } }

    /// The table's own drop feedback is off (`draggingDestinationFeedbackStyle`): the block above says it.
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {}

    override func drawBackground(in dirtyRect: NSRect) {
        if let edges = dropEdges {
            // Each lit row draws its part of one rounded block: past its own top or bottom
            // edge where the block goes on (clipped there), so only the ends are round.
            var shape = columnRect.insetBy(dx: 0.75, dy: 0.75)
            let goesOnAtMinY = isFlipped ? !edges.top : !edges.bottom
            let goesOnAtMaxY = isFlipped ? !edges.bottom : !edges.top
            if goesOnAtMinY { shape.size.height += shape.minY + 10; shape.origin.y = -10 }
            if goesOnAtMaxY { shape.size.height = bounds.maxY + 10 - shape.minY }
            let path = NSBezierPath(roundedRect: shape, xRadius: 6, yRadius: 6)
            NSColor.controlAccentColor.withAlphaComponent(0.1).setFill()
            path.fill()
            path.lineWidth = 1.5
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            path.stroke()
            return
        }
        guard hovered, isTask, !isSelected else { return }
        // Quieter than the selection (unemphasized selection is a grey of its own), so a
        // hovered row never reads as selected.
        NSColor.labelColor.withAlphaComponent(0.05).setFill()
        NSBezierPath(roundedRect: columnRect, xRadius: 6, yRadius: 6).fill()
    }

    override var isSelected: Bool { didSet { updateActions() } }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        updateActions()
    }

    private func updateActions() {
        for case let cell as TaskCell in subviews { cell.showsActions = hovered || isSelected }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovered = false
    }
}
