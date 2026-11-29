import AppKit
import BitKit

/// Tasks (5-3, M5-2): every open task line and dated collection row, grouped
/// Overdue / Today / Upcoming / No Date. A stock source-list-free table with
/// group rows; the checkbox is the stock square one the editor's footer uses.
final class TasksViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var onOpenPage: ((String) -> Void)?

    private enum Row: Equatable {
        case header(TaskGroups.Group, Int)
        case task(TaskItem)
    }

    let scrollView = NSScrollView()
    private let table = NSTableView()
    private let empty = NSTextField(labelWithString: "No Open Tasks")
    private let emptyDetail = NSTextField(labelWithString: "Tasks you write as - [ ] and dated collection rows show up here.")
    private var rows: [Row] = []
    private var observation: StoreObservation?
    private var latest = TaskGroups()
    /// Items just checked here: they stay, checked, for a moment before leaving.
    private var lingering: [String: TaskItem] = [:]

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
        scrollView.documentView = table

        let root = NSView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        empty.font = .systemFont(ofSize: 20, weight: .semibold)
        empty.textColor = .secondaryLabelColor
        emptyDetail.textColor = .tertiaryLabelColor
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
        ])
        view = root
    }

    func start() {
        _ = view
        guard observation == nil else { return }
        observation = App.store.observeTasks { [weak self] groups in
            self?.latest = groups
            self?.rebuild()
        }
    }

    func stop() {
        observation?.cancel()
        observation = nil
        lingering = [:]
    }

    private func rebuild() {
        var out: [Row] = []
        for g in TaskGroups.Group.allCases {
            var items = latest[g]
            // A just-checked item keeps its place until it lingers out.
            for (id, item) in lingering where !items.contains(where: { $0.id == id }) && group(of: item) == g {
                items.append(item)
            }
            guard !items.isEmpty else { continue }
            out.append(.header(g, items.filter { !$0.checked }.count))
            out += items.map { lingering[$0.id] ?? $0 }.map(Row.task)
        }
        let scroll = scrollView.contentView.bounds.origin
        rows = out
        table.reloadData()
        scrollView.contentView.scroll(to: scroll)
        let isEmpty = rows.isEmpty
        empty.isHidden = !isEmpty
        emptyDetail.isHidden = !isEmpty
        scrollView.isHidden = isEmpty
    }

    private func group(of item: TaskItem) -> TaskGroups.Group {
        let today = DailyNotes.today()
        guard let due = item.due else { return .noDate }
        return due < today ? .overdue : due == today ? .today : .upcoming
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

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .header(let g, let count):
            let cell = tableView.makeView(withIdentifier: .init("header"), owner: self) as? TaskHeaderCell ?? TaskHeaderCell()
            cell.configure(g, count: count)
            return cell
        case .task(let item):
            let cell = tableView.makeView(withIdentifier: TaskCell.id, owner: self) as? TaskCell ?? TaskCell()
            cell.configure(item, overdue: group(of: item) == .overdue)
            cell.onToggle = { [weak self] in self?.toggle(item) }
            return cell
        }
    }

    @objc private func clicked() {
        let row = table.clickedRow
        guard row >= 0, row < rows.count, case .task(let item) = rows[row] else { return }
        onOpenPage?(item.page.id)
    }

    private func toggle(_ item: TaskItem) {
        var checked = item
        checked.checked = true
        // Repeating tasks move to their next date: no lingering, they just move.
        if item.repeats == nil { lingering[item.id] = checked }
        rebuild()
        Task { @MainActor in
            if item.isRow { try? await App.store.setRowDone(item.page.id, true) }
            else { try? await App.store.toggleTask(item.page.id, line: item.line) }
            try? await Task.sleep(for: .seconds(1.2))
            lingering.removeValue(forKey: item.id)
            rebuild()
        }
    }
}

// MARK: - Cells

final class TaskHeaderCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        identifier = .init("header")
        label.font = .systemFont(ofSize: NSFont.systemFontSize + 2, weight: .bold)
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

    func configure(_ item: TaskItem, overdue: Bool) {
        box.state = item.checked ? .on : .off
        box.isEnabled = !item.checked
        title.stringValue = item.text.isEmpty ? "Untitled" : item.text
        title.textColor = item.checked ? .tertiaryLabelColor : (item.text.isEmpty ? .tertiaryLabelColor : .labelColor)
        detail.stringValue = item.isRow ? [item.collection, item.page.displayTitle == item.text ? nil : item.page.displayTitle].compactMap { $0 }.joined(separator: ", ")
                                        : item.page.displayTitle
        repeats.isHidden = item.repeats == nil
        repeats.toolTip = item.repeats.map { $0.prefix(1).capitalized + $0.dropFirst() }
        date.stringValue = item.due.map(TaskDates.label) ?? ""
        date.textColor = overdue && !item.checked ? .systemRed : .secondaryLabelColor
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

/// "Today", "Tomorrow", "Yesterday", a weekday within a week, else "Dec 24".
enum TaskDates {
    static func label(_ iso: String) -> String {
        let today = DailyNotes.today()
        switch iso {
        case today: return "Today"
        case DailyNotes.adding(days: 1, to: today): return "Tomorrow"
        case DailyNotes.adding(days: -1, to: today): return "Yesterday"
        default: break
        }
        guard let d = DailyNotes.date(fromISO: iso) else { return iso }
        let f = DateFormatter()
        if iso > today, iso < DailyNotes.adding(days: 7, to: today) {
            f.setLocalizedDateFormatFromTemplate("EEEE")
        } else if iso.prefix(4) == today.prefix(4) {
            f.setLocalizedDateFormatFromTemplate("MMMd")
        } else {
            f.setLocalizedDateFormatFromTemplate("yMMMd")
        }
        return f.string(from: d)
    }
}
