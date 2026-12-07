import AppKit
import BitKit
import BitTextKit

/// Tasks: every open task line and dated collection row, grouped
/// Overdue / Today / Upcoming / No Date.
///
/// One line a task, in the editor's column: the editor's own checkbox, the
/// title, then at the right the page it is written in and its date. A New
/// Task row leads the list: type, Return, and the task is in today's note,
/// due today, with the field ready for the next one.
///
/// A click opens the task's page; from the keyboard (the list has the focus
/// when Tasks opens) the arrows move, Space checks, Return opens and ⌘↩ opens
/// in a new window. The right-click menu and the button a row shows under the
/// pointer reschedule (Things 3).
final class TasksViewController: NSViewController, NSMenuItemValidation, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSTextFieldDelegate {

    var onOpenPage: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// File ▸ New Task while Tasks is showing lands in the New Task row (`beginNewTask`).
    var onNewTask: (() -> Void)?

    private enum Row: Equatable {
        case add
        case header(TaskGroups.Group, Int)
        case task(TaskItem, TaskGroups.Group)
    }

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
    /// The task ticked a moment ago: its row animates the tick when it is next configured.
    private var justChecked: String?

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
        // A click selects (and starts a new task in its row); a double click opens, as in Finder and Reminders.
        table.action = #selector(clicked)
        table.doubleAction = #selector(doubleClicked)
        table.onSpace = { [weak self] in self?.toggleSelected() }
        table.onReturn = { [weak self] newWindow in self?.openSelected(newWindow: newWindow) }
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
        guard let first = rows.firstIndex(where: { if case .task = $0 { true } else { false } }) else {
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
        for (g, items) in linger.shown {
            out.append(.header(g, items.filter { !$0.checked }.count))
            out += items.map { Row.task($0, g) }
        }
        let old = rows
        let selected = table.selectedRow >= 0 && table.selectedRow < old.count ? Self.key(old[table.selectedRow]) : nil
        // The New Task field keeps its text and the caret through a reload.
        let adding = (table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? TaskAddCell)?.field
        let typing = adding.flatMap { $0.currentEditor() != nil ? $0.stringValue : nil }
        rows = out
        if !animateRemoval(from: old) {
            let scroll = scrollView.contentView.bounds.origin
            if old.count == rows.count, typing != nil {
                // Same shape: redraw the rows under the field, not the field.
                table.reloadData(forRowIndexes: IndexSet(integersIn: 1..<rows.count), columnIndexes: [0])
            } else if typing != nil, rows.count > old.count, Array(rows.prefix(old.count)) != old, let tail = insertedRows(from: old) {
                table.insertRows(at: tail, withAnimation: [.effectFade, .slideDown])
                table.reloadData(forRowIndexes: IndexSet(integersIn: 1..<rows.count).subtracting(tail), columnIndexes: [0])
            } else {
                table.reloadData()
                if let typing { restoreTyping(typing) }
            }
            scrollView.contentView.scroll(to: scroll)
        }
        table.refreshHover()
        // The selection stays on its task (or the row that took its place).
        if let selected, table.window?.firstResponder === table {
            let row = rows.firstIndex { Self.key($0) == selected } ?? min(table.selectedRow, rows.count - 1)
            if row >= 0, case .task = rows[row] { table.selectRowIndexes([row], byExtendingSelection: false) }
        }
        let isEmpty = rows.count == 1
        empty.isHidden = !isEmpty
        emptyDetail.isHidden = !isEmpty
        applyFocus()
    }

    /// The rows that are new when `rows` is `old` with rows added (a task just typed, and
    /// its group's header if it is the group's first); nil when anything else differs.
    private func insertedRows(from old: [Row]) -> IndexSet? {
        let oldKeys = old.map(Self.key)
        var inserted = IndexSet()
        var j = 0
        for (i, row) in rows.enumerated() {
            if j < oldKeys.count, Self.key(row) == oldKeys[j] { j += 1 } else { inserted.insert(i) }
        }
        return j == oldKeys.count && !inserted.isEmpty ? inserted : nil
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
        case .header(let g, _): "h:" + g.rawValue
        case .task(let item, _): item.id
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
            pair.element != rows[n] && n > 0 ? n : nil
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
        switch rows[row] {
        case .add: 40
        case .header: 36
        case .task: 30
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = tableView.makeView(withIdentifier: TaskRowView.id, owner: self) as? TaskRowView ?? TaskRowView()
        if case .task = rows[row] { view.isTask = true } else { view.isTask = false }
        view.hovered = row == table.hoveredRow
        return view
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .task = rows[row] { return true }
        return false
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .add:
            let cell = tableView.makeView(withIdentifier: TaskAddCell.id, owner: self) as? TaskAddCell ?? TaskAddCell()
            cell.field.delegate = self
            return cell
        case .header(let g, let count):
            let cell = tableView.makeView(withIdentifier: .init("header"), owner: self) as? TaskHeaderCell ?? TaskHeaderCell()
            cell.configure(g, count: count)
            return cell
        case .task(let item, let group):
            let cell = tableView.makeView(withIdentifier: TaskCell.id, owner: self) as? TaskCell ?? TaskCell()
            let animate = justChecked == item.id && item.checked
            if animate { justChecked = nil }
            cell.configure(item, group: group, animateCheck: animate)
            cell.onToggle = { [weak self] in self?.check(item) }
            cell.onReschedule = { [weak self, weak cell] in
                guard let self, let cell else { return }
                let menu = self.rescheduleMenu(for: item)
                menu.popUp(positioning: nil, at: NSPoint(x: cell.rescheduleAnchor.minX, y: cell.rescheduleAnchor.minY - 4), in: cell)
            }
            return cell
        }
    }

    /// The box or Space: ticks an open task, unticks one still lingering (it stays, open).
    private func check(_ item: TaskItem) {
        if !linger.contains(item.id) { justChecked = item.id }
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

    // MARK: - Menu bar (Edit ▸ Mark as Done, Edit ▸ Reschedule): the selected task

    @objc func markTaskDone(_ sender: Any?) {
        guard let item = selectedItem else { return }
        check(item)
    }

    /// Edit ▸ Reschedule ▸ Today / Tomorrow / Next Week (tag: the choice), Pick Date… (tag -1).
    @objc func rescheduleTask(_ sender: NSMenuItem) {
        guard let item = selectedItem else { return }
        menuItem = item
        if sender.tag < 0 { return menuPickDate(sender) }
        let choices = Reschedule.choices()
        guard choices.indices.contains(sender.tag) else { return }
        reschedule(item, to: choices[sender.tag].iso)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(markTaskDone(_:)):
            return selectedItem.map { !$0.checked } ?? false
        case #selector(rescheduleTask(_:)):
            guard let task = selectedItem else { return false }
            let choices = Reschedule.choices()
            if choices.indices.contains(item.tag) {
                item.state = task.due == choices[item.tag].iso ? .on : .off
                return task.due != choices[item.tag].iso
            }
            return true
        default:
            return true
        }
    }

    private var selectedItem: TaskItem? {
        let row = table.selectedRow
        guard row >= 0, row < rows.count, case .task(let item, _) = rows[row] else { return nil }
        return item
    }

    private func toggleSelected() {
        guard let item = selectedItem, !item.checked || linger.contains(item.id) else { NSSound.beep(); return }
        check(item)
    }

    private func openSelected(newWindow: Bool) {
        guard let item = selectedItem else { return }
        newWindow ? onOpenInNewWindow?(item.page.id) : onOpenPage?(item.page.id)
    }

    // MARK: - Checks (`-BitShow tasks:tick`)

    /// The rows as text: "+", "Overdue 6", "[ ] Water the plants | Journal | Nov 17".
    func checkRowTitles() -> [String] {
        rows.map { row in
            switch row {
            case .add: "+"
            case .header(let g, let n): "\(g.title) \(n)"
            case .task(let item, let g):
                "[\(item.checked ? "x" : " ")] \(item.text) | \(TaskWording.source(of: item)) | \(g == .today ? "" : item.due.map { DailyNotes.dueWords($0) } ?? "")"
            }
        }
    }

    /// The first open task that doesn't repeat (a repeating one moves on instead of staying), ticked as by a click on its box.
    func checkTickFirst() {
        for case .task(let item, _) in rows where !item.checked && item.repeats == nil { return check(item) }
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
            guard let first = rows.firstIndex(where: { if case .task = $0 { true } else { false } }) else { return true }
            view.window?.makeFirstResponder(table)
            if table.selectedRow < 0 { table.selectRowIndexes([first], byExtendingSelection: false) }
            return true
        default:
            return false
        }
    }

    // MARK: - Context menu (Open, Reschedule)

    /// The task under the right-click (or the selected one).
    private var menuItem: TaskItem?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < rows.count, case .task(let item, _) = rows[row] else { menuItem = nil; return }
        menuItem = item
        func add(_ title: String, _ action: Selector) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
        }
        add("Open Page", #selector(menuOpen(_:)))
        add("Open in New Window", #selector(menuOpenInNewWindow(_:)))
        menu.addItem(.separator())
        if !item.checked { add("Mark as Done", #selector(menuCheck(_:))) }
        let r = menu.addItem(withTitle: "Reschedule", action: nil, keyEquivalent: "")
        r.submenu = rescheduleMenu(for: item)
    }

    /// Today, Tomorrow, Next Week, Pick Date…: the context menu's submenu and the row's own button.
    private func rescheduleMenu(for item: TaskItem) -> NSMenu {
        menuItem = item
        let menu = NSMenu(title: "Reschedule")
        for (n, choice) in Reschedule.choices().enumerated() {
            let i = menu.addItem(withTitle: choice.title, action: #selector(menuReschedule(_:)), keyEquivalent: "")
            i.target = self
            i.tag = n
            i.state = item.due == choice.iso ? .on : .off
            i.isEnabled = item.due != choice.iso
        }
        menu.addItem(.separator())
        let pick = menu.addItem(withTitle: "Pick Date…", action: #selector(menuPickDate(_:)), keyEquivalent: "")
        pick.target = self
        return menu
    }

    @objc private func menuOpen(_ sender: Any?) { if let id = menuItem?.page.id { onOpenPage?(id) } }
    @objc private func menuOpenInNewWindow(_ sender: Any?) { if let id = menuItem?.page.id { onOpenInNewWindow?(id) } }
    @objc private func menuCheck(_ sender: Any?) { if let item = menuItem { check(item) } }

    @objc private func menuReschedule(_ sender: NSMenuItem) {
        guard let item = menuItem else { return }
        let choices = Reschedule.choices()
        guard choices.indices.contains(sender.tag) else { return }
        reschedule(item, to: choices[sender.tag].iso)
    }

    private func reschedule(_ item: TaskItem, to iso: String) {
        Task { try? await App.store.reschedule(item, to: iso) }
    }

    private var datePopover: NSPopover?

    /// Reschedule ▸ Pick Date…: the stock calendar, hung from the task's row.
    @objc private func menuPickDate(_ sender: Any?) {
        guard let item = menuItem, let row = rows.firstIndex(where: { Self.key($0) == item.id }),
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

/// "Overdue 6": the group's name and how many are open, at the checkboxes' edge.
final class TaskHeaderCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = .init("header")
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        let stack = NSStackView(views: [label, count])
        stack.spacing = 6
        stack.alignment = .firstBaseline
        stack.translatesAutoresizingMaskIntoConstraints = false
        let column = TaskColumn.add(to: self)
        column.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: column.leadingAnchor, constant: TaskColumn.boxEdge),
            stack.bottomAnchor.constraint(equalTo: column.bottomAnchor, constant: -6),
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

    func configure(_ item: TaskItem, group: TaskGroups.Group, animateCheck: Bool) {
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
        // Today's group says the day already.
        let due = group == .today ? nil : item.due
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

    override func drawBackground(in dirtyRect: NSRect) {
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
