import AppKit
import BitKit

/// Tasks (5-3, M5-2): every open task line and dated collection row, grouped
/// Overdue / Today / Upcoming / No Date. A stock source-list-free table with
/// group rows; the checkbox is the stock square one the editor's footer uses.
/// A click opens the task's page, as before; from the keyboard (the table has
/// the focus when Tasks opens) the arrows move, Space checks, Return opens and
/// ⌘↩ opens in a new window. The right-click menu reschedules (Things 3).
final class TasksViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {

    var onOpenPage: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// The empty state's New Task (File ▸ New Task, the iPhone Tasks' +).
    var onNewTask: (() -> Void)?

    private enum Row: Equatable {
        case header(TaskGroups.Group, Int)
        case task(TaskItem)
    }

    let scrollView = NSScrollView()
    private let table = TasksTableView()
    private let empty = NSTextField(labelWithString: "No Open Tasks")
    private let emptyDetail = NSTextField(labelWithString: "Tasks you write as - [ ] and dated collection rows show up here.")
    private let emptyButton = NSButton(title: "New Task", target: nil, action: nil)
    private var rows: [Row] = []
    private var observation: StoreObservation?
    private let linger = TaskLinger()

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
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onSpace = { [weak self] in self?.toggleSelected() }
        table.onReturn = { [weak self] newWindow in self?.openSelected(newWindow: newWindow) }
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        scrollView.documentView = table

        let root = NSView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        // The system's text styles (Title 2 over Body), and a way forward.
        empty.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
        empty.textColor = .secondaryLabelColor
        emptyDetail.textColor = .tertiaryLabelColor
        emptyButton.target = self
        emptyButton.action = #selector(newTask)
        emptyButton.controlSize = .large
        let emptyStack = NSStackView(views: [empty, emptyDetail, emptyButton])
        emptyStack.orientation = .vertical
        emptyStack.spacing = 6
        emptyStack.setCustomSpacing(16, after: emptyDetail)
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -20),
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
        guard pendingFocus, let window = view.window, !rows.isEmpty else { return }
        pendingFocus = false
        window.makeFirstResponder(table)
        if table.selectedRow < 0, let first = rows.firstIndex(where: { if case .task = $0 { true } else { false } }) {
            table.selectRowIndexes([first], byExtendingSelection: false)
            table.scrollRowToVisible(first)
        }
    }

    func start() {
        _ = view
        guard observation == nil else { return }
        linger.onChange = { [weak self] in self?.rebuild() }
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
        var out: [Row] = []
        for (g, items) in linger.shown {
            out.append(.header(g, items.filter { !$0.checked }.count))
            out += items.map(Row.task)
        }
        let old = rows
        let selected = table.selectedRow >= 0 && table.selectedRow < old.count ? Self.key(old[table.selectedRow]) : nil
        rows = out
        if !animateRemoval(from: old) {
            let scroll = scrollView.contentView.bounds.origin
            table.reloadData()
            scrollView.contentView.scroll(to: scroll)
        }
        // The selection stays on its task (or the row that took its place).
        if let selected, table.window?.firstResponder === table {
            let row = rows.firstIndex { Self.key($0) == selected } ?? min(table.selectedRow, rows.count - 1)
            if row >= 0, case .task = rows[row] { table.selectRowIndexes([row], byExtendingSelection: false) }
        }
        let isEmpty = rows.isEmpty
        for v in [empty, emptyDetail, emptyButton] as [NSView] { v.isHidden = !isEmpty }
        scrollView.isHidden = isEmpty
        applyFocus()
    }

    private static func key(_ row: Row) -> String {
        switch row {
        case .header(let g, _): "h:" + g.rawValue
        case .task(let item): item.id
        }
    }

    /// A checked task that leaves (after its moment, `TaskLinger`) fades out and
    /// the rows below slide up, instead of the list redrawing (stock table animation).
    /// False when the change isn't only removals: then the table reloads.
    private func animateRemoval(from old: [Row]) -> Bool {
        guard !old.isEmpty, rows.count < old.count, table.window != nil else { return false }
        let newKeys = rows.map(Self.key)
        var removed = IndexSet()
        var j = 0
        for (i, row) in old.enumerated() {
            if j < newKeys.count, Self.key(row) == newKeys[j] { j += 1 } else { removed.insert(i) }
        }
        guard j == newKeys.count else { return false }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        table.removeRows(at: removed, withAnimation: reduce ? [] : [.effectFade, .slideUp])
        // Rows that stayed but changed (a header's count): redraw in place.
        let changed = IndexSet(old.enumerated().filter { !removed.contains($0.offset) }.enumerated().compactMap { n, pair in
            pair.element != rows[n] ? n : nil
        })
        if !changed.isEmpty { table.reloadData(forRowIndexes: changed, columnIndexes: [0]) }
        return true
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .header = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .header = rows[row] { return 34 }
        return 44
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        tableView.makeView(withIdentifier: TaskRowView.id, owner: self) as? TaskRowView ?? TaskRowView()
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .task = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let g, let count):
            let cell = tableView.makeView(withIdentifier: .init("header"), owner: self) as? TaskHeaderCell ?? TaskHeaderCell()
            cell.configure(g, count: count)
            return cell
        case .task(let item):
            let cell = tableView.makeView(withIdentifier: TaskCell.id, owner: self) as? TaskCell ?? TaskCell()
            cell.configure(item)
            cell.onToggle = { [weak self] in self?.check(item) }
            return cell
        }
    }

    private func check(_ item: TaskItem) {
        guard !linger.contains(item.id) else { return }
        linger.check(item)
        rebuild()
    }

    @objc private func clicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, case .task(let item) = rows[row] else { return }
        onOpenPage?(item.page.id)
    }

    @objc private func newTask() { onNewTask?() }

    private var selectedItem: TaskItem? {
        let row = table.selectedRow
        guard row >= 0, row < rows.count, case .task(let item) = rows[row] else { return nil }
        return item
    }

    private func toggleSelected() {
        guard let item = selectedItem, !item.checked else { NSSound.beep(); return }
        check(item)
    }

    private func openSelected(newWindow: Bool) {
        guard let item = selectedItem else { return }
        newWindow ? onOpenInNewWindow?(item.page.id) : onOpenPage?(item.page.id)
    }

    // MARK: - Context menu (Open, Reschedule)

    /// The task under the right-click (or the selected one).
    private var menuItem: TaskItem?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < rows.count, case .task(let item) = rows[row] else { menuItem = nil; return }
        menuItem = item
        func add(_ title: String, _ action: Selector, _ tag: Int = 0, to m: NSMenu = menu) {
            let i = m.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
            i.tag = tag
        }
        add("Open Page", #selector(menuOpen(_:)))
        add("Open in New Window", #selector(menuOpenInNewWindow(_:)))
        menu.addItem(.separator())
        if !item.checked { add(item.repeats == nil ? "Check" : "Complete", #selector(menuCheck(_:))) }
        let reschedule = NSMenu(title: "Reschedule")
        let today = DailyNotes.today()
        for (n, (title, iso)) in Self.rescheduleDays(today: today).enumerated() {
            add(title, #selector(menuReschedule(_:)), n, to: reschedule)
            reschedule.items.last?.state = item.due == iso ? .on : .off
            reschedule.items.last?.isEnabled = item.due != iso
        }
        reschedule.addItem(.separator())
        add("Pick Date…", #selector(menuPickDate(_:)), to: reschedule)
        let r = menu.addItem(withTitle: "Reschedule", action: nil, keyEquivalent: "")
        r.submenu = reschedule
    }

    /// Today, Tomorrow, and the first day of next week (Settings ▸ Journal's week start).
    static func rescheduleDays(today: String) -> [(String, String)] {
        let calendar = JournalSettings.calendar
        var nextWeek = DailyNotes.adding(days: 7, to: today)
        if let d = DailyNotes.date(fromISO: today), let start = calendar.dateInterval(of: .weekOfYear, for: d)?.start {
            nextWeek = DailyNotes.adding(days: 7, to: DailyNotes.isoDate(start))
        }
        return [(Place.todayTitle, today), ("Tomorrow", DailyNotes.adding(days: 1, to: today)), ("Next Week", nextWeek)]
    }

    @objc private func menuOpen(_ sender: Any?) { if let id = menuItem?.page.id { onOpenPage?(id) } }
    @objc private func menuOpenInNewWindow(_ sender: Any?) { if let id = menuItem?.page.id { onOpenInNewWindow?(id) } }
    @objc private func menuCheck(_ sender: Any?) { if let item = menuItem { check(item) } }

    @objc private func menuReschedule(_ sender: NSMenuItem) {
        guard let item = menuItem else { return }
        let days = Self.rescheduleDays(today: DailyNotes.today())
        guard days.indices.contains(sender.tag) else { return }
        reschedule(item, to: days[sender.tag].1)
    }

    private func reschedule(_ item: TaskItem, to iso: String) {
        Task { try? await App.store.reschedule(item, to: iso) }
    }

    private var datePopover: NSPopover?

    /// Reschedule ▸ Pick Date…: the stock calendar, hung from the task's row.
    @objc private func menuPickDate(_ sender: Any?) {
        guard let item = menuItem, let row = rows.firstIndex(of: .task(item)),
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
        pickedItem = item
        picker.target = self
        picker.action = #selector(datePicked(_:))
        popover.show(relativeTo: cell.bounds, of: cell, preferredEdge: .maxY)
    }
    private var pickedItem: TaskItem?

    @objc private func datePicked(_ sender: NSDatePicker) {
        datePopover?.close()
        guard let item = pickedItem else { return }
        reschedule(item, to: DailyNotes.isoDate(sender.dateValue))
    }
}

// MARK: - Cells

final class TaskHeaderCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = .init("header")
        // Title 3 (15 pt), bold like Reminders' group headers.
        label.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title3).pointSize, weight: .bold)
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        let stack = NSStackView(views: [label, count])
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        let column = TaskColumn.add(to: self)
        column.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ g: TaskGroups.Group, count n: Int) {
        label.stringValue = g.title
        label.textColor = g == .overdue ? .systemRed : .labelColor
        count.stringValue = n > 0 ? "\(n)" : ""
    }
}

final class TaskCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("task")
    var onToggle: (() -> Void)?
    private let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let repeats = NSImageView()
    private let date = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        box.target = self
        box.action = #selector(toggled)
        title.lineBreakMode = .byTruncatingTail
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        repeats.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Repeats")
        repeats.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize, weight: .regular)
        repeats.contentTintColor = .tertiaryLabelColor
        date.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        date.alignment = .right
        let line = NSStackView(views: [title, repeats])
        line.spacing = 4
        let text = NSStackView(views: [line, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        let column = TaskColumn.add(to: self)
        for v in [box, text, date] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; column.addSubview(v) }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        date.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: 6),
            box.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: column.centerYAnchor),
            text.trailingAnchor.constraint(lessThanOrEqualTo: date.leadingAnchor, constant: -12),
            date.trailingAnchor.constraint(equalTo: column.trailingAnchor, constant: -8),
            date.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ item: TaskItem) {
        box.state = item.checked ? .on : .off
        box.isEnabled = !item.checked
        title.stringValue = item.text.isEmpty ? PageText.untitled : item.text
        title.textColor = item.checked ? .tertiaryLabelColor : (item.text.isEmpty ? .tertiaryLabelColor : .labelColor)
        detail.stringValue = item.isRow ? item.collection ?? "" : item.page.displayTitle
        repeats.isHidden = item.repeats == nil
        repeats.toolTip = item.repeatsLabel
        date.stringValue = item.due.map { DailyNotes.dueWords($0) } ?? ""
        date.textColor = item.isOverdue(today: DailyNotes.today()) ? .systemRed : .secondaryLabelColor
    }

    @objc private func toggled() { onToggle?() }
}

/// A readable column in the middle of a wide row (the editor's width, M5).
enum TaskColumn {
    static let maxWidth: CGFloat = 720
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


/// Tasks' table: Space checks, Return opens (⌘↩ in a new window).
final class TasksTableView: NSTableView {
    var onSpace: (() -> Void)?
    var onReturn: ((_ newWindow: Bool) -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        switch event.keyCode {
        case 49 where mods.isEmpty: onSpace?()
        case 36, 76 where mods.isEmpty || mods == .command: onReturn?(mods == .command)
        default: super.keyDown(with: event)
        }
    }
}

/// The system's selection, drawn behind the readable column only (the rows'
/// content sits in the middle of a wide window).
final class TaskRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("task-row")

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.id
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawSelection(in dirtyRect: NSRect) {
        let width = min(bounds.width - 24, TaskColumn.maxWidth) + 8
        let rect = NSRect(x: ((bounds.width - width) / 2).rounded(), y: 2, width: width, height: bounds.height - 4)
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    }
}
