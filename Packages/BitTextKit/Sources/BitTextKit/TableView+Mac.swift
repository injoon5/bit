#if os(macOS)
import AppKit
import BitKit

/// A pipe table shown as a stock `NSTableView` over the space its first line
/// reserves in the text (D8). Quiet like the print style: a rule above and
/// below, hairlines between rows, a semibold header in secondary color.
///
/// Everything you do here is written back as one plain-text edit of the
/// table's lines (undoable with the page's ⌘Z):
/// - click a cell to edit it (raw markdown while editing); Tab / ⇧Tab and
///   Return move between cells; Tab past the last cell adds a row;
/// - double-click a header to rename the column;
/// - click a header to sort (`sort=` in the `{: }` line; rows keep their order in the text);
/// - drag a column edge to resize (`widths=`);
/// - the context menu inserts and deletes rows and columns, aligns, sorts,
///   or deletes the table; the text never shows the pipes (your call);
/// - in a cell: ⌘↩ adds a row below, ⇧⌘↩ above, ⌥⌘→ a column right, ⌥⌘← left;
/// - hovering shows + buttons to add a row or a column.
final class BitTableView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {

    var onChange: ((PipeTable) -> Void)?
    var onDelete: (() -> Void)?

    private(set) var table: PipeTable
    private var theme: EditorTheme
    private var order: [Int] = []
    private let scroll = NSScrollView()
    let tableView: NSTableView = CellTableView()
    private let rules = RulesView()
    private var configuring = false
    private var resizeWrite: DispatchWorkItem?
    private let addRow = HoverButton(symbol: "plus", label: "New Row")
    private let addColumn = HoverButton(symbol: "plus", label: nil)
    private var headerEditor: NSTextField?
    private var cursorTracker: OverlayCursorTracker?

    init(table: PipeTable, theme: EditorTheme) {
        self.table = table
        self.theme = theme
        super.init(frame: .zero)
        (tableView as? CellTableView)?.owner = self
        tableView.dataSource = self
        tableView.delegate = self
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.intercellSpacing = .zero
        tableView.gridStyleMask = []
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.selectionHighlightStyle = .none
        tableView.columnAutoresizingStyle = .noColumnAutoresizing
        tableView.allowsColumnReordering = false
        tableView.allowsColumnResizing = true
        tableView.headerView = QuietHeaderView()
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked(_:))
        tableView.menu = NSMenu()
        tableView.menu?.delegate = self
        tableView.setAccessibilityLabel("Table")
        scroll.documentView = tableView
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.horizontalScroller?.controlSize = .mini
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .automatic
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        addSubview(rules)
        for b in [addRow, addColumn] {
            b.isHidden = true
            addSubview(b)
        }
        cursorTracker = OverlayCursorTracker(self)
        addRow.target = self
        addRow.action = #selector(appendRow(_:))
        addColumn.target = self
        addColumn.action = #selector(appendColumn(_:))
        NotificationCenter.default.addObserver(self, selector: #selector(columnResized(_:)),
                                               name: NSTableView.columnDidResizeNotification, object: tableView)
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let s = self?.scroll { EdgeFade.update(s) } }
        }
        update(table: table, theme: theme, force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    // MARK: - Model

    func update(table new: PipeTable, theme newTheme: EditorTheme, force: Bool = false) {
        guard force || new != table || newTheme != theme || tableView.tableColumns.count != new.columnCount else { return }
        // A reload would end the cell being edited: keep typing undisturbed.
        if !force, editingCell != nil || headerEditor != nil, new.columnCount == table.columnCount, new.rows.count == table.rows.count {
            table = new
            return
        }
        configuring = true
        defer { configuring = false }
        table = new
        theme = newTheme
        order = table.displayOrder()
        tableView.rowHeight = theme.tableRowHeight
        let columnsChanged = tableView.tableColumns.count != table.columnCount
        if columnsChanged {
            for c in tableView.tableColumns { tableView.removeTableColumn(c) }
            for i in 0..<table.columnCount {
                let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
                column.headerCell = QuietHeaderCell()
                column.sortDescriptorPrototype = NSSortDescriptor(key: "\(i)", ascending: true)
                column.minWidth = (theme.bodySize * 3).rounded()
                column.maxWidth = 2000
                tableView.addTableColumn(column)
            }
        }
        for (i, column) in tableView.tableColumns.enumerated() {
            column.headerCell.attributedStringValue = TableCellText.attributed(table.header[i], theme: theme, header: true, align: table.align[i])
            column.headerCell.alignment = table.align[i] == .center ? .center : table.align[i] == .right ? .right : .natural
            column.headerToolTip = table.header[i]
        }
        tableView.sortDescriptors = table.sort.map { [NSSortDescriptor(key: "\($0.column)", ascending: !$0.descending)] } ?? []
        (tableView.headerView as? QuietHeaderView)?.sort = table.sort
        layoutColumns()
        tableView.reloadData()
        needsLayout = true
    }

    private func layoutColumns() {
        let widths = TableCellText.columnWidths(table, theme: theme, available: max(100, bounds.width), padding: padding)
        for (i, column) in tableView.tableColumns.enumerated() where i < widths.count {
            if abs(column.width - widths[i]) > 0.5 { column.width = widths[i] }
        }
    }

    var padding: CGFloat { (theme.bodySize * 0.45).rounded() }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize.width != frame.width
        super.setFrameSize(newSize)
        if changed {
            configuring = true
            layoutColumns()
            configuring = false
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let m = theme.tableMargin
        let h = theme.tableRowHeight
        tableView.headerView?.frame.size.height = h
        let tableHeight = h * CGFloat(table.rows.count + 1)
        // The sideways scroller sits under the bottom rule, in the table's
        // margin, small: it never covers the last row (your note).
        scroll.frame = CGRect(x: 0, y: m, width: bounds.width, height: tableHeight + 1 + m)
        rules.frame = CGRect(x: 0, y: m, width: bounds.width, height: tableHeight + 1)
        EdgeFade.update(scroll)
        rules.rowHeight = h
        rules.rows = table.rows.count
        rules.contentWidth = min(bounds.width, tableView.tableColumns.reduce(0) { $0 + $1.width })
        rules.needsDisplay = true
        let rowSize = addRow.fittingSize
        addRow.frame = CGRect(x: 0, y: m + tableHeight + 2, width: rowSize.width, height: rowSize.height)
        let colSize = addColumn.fittingSize
        addColumn.frame = CGRect(x: min(bounds.width, rules.contentWidth) + 4, y: m + (tableHeight - colSize.height) / 2,
                                 width: colSize.width, height: colSize.height)
    }

    /// The cell being edited (view-based tables don't keep `editedRow`).
    var editingCell: (row: Int, column: Int, field: CellField)? {
        guard let editor = window?.firstResponder as? NSTextView, let field = editor.delegate as? CellField,
              field.isDescendant(of: self) else { return nil }
        let row = tableView.row(for: field)
        return row >= 0 ? (row, field.tag, field) : nil
    }

    /// Writes the table back to the text.
    private func commit(_ new: PipeTable) {
        var t = new
        t.normalize()
        guard t != table else { return }
        onChange?(t)
    }

    // MARK: - Data source and cells

    func numberOfRows(in tableView: NSTableView) -> Int { table.rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, let c = Int(column.identifier.rawValue), row < order.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? CellView) ?? CellView(identifier: id)
        let raw = table.rows[order[row]][c]
        cell.field.raw = raw
        cell.field.attributedStringValue = TableCellText.attributed(raw, theme: theme, header: false, align: table.align[c])
        cell.field.toolTip = raw.isEmpty ? nil : raw
        cell.field.delegate = self
        cell.field.tag = c
        cell.padding = padding
        cell.field.font = BitFonts.font(theme.font, size: theme.tableFontSize)
        return cell
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !configuring, let d = tableView.sortDescriptors.first, let c = Int(d.key ?? "") else { return }
        var t = table
        t.sort = PipeTable.Sort(column: c, descending: !d.ascending)
        commit(t)
    }

    @objc private func columnResized(_ note: Notification) {
        guard !configuring else { return }
        // Written once the drag settles: relative widths, 1…12.
        resizeWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let w = self.tableView.tableColumns.map(\.width)
            guard let maxW = w.max(), maxW > 0 else { return }
            var t = self.table
            t.widths = w.map { max(1, min(12, Int(($0 / maxW * 12).rounded()))) }
            self.commit(t)
        }
        resizeWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - Editing cells

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? CellField else { return }
        let row = tableView.row(for: field), c = field.tag
        guard row >= 0, row < order.count, c < table.columnCount else { return }
        let value = field.stringValue
        guard value != table.rows[order[row]][c] else {
            field.attributedStringValue = TableCellText.attributed(value, theme: theme, header: false, align: table.align[c])
            return
        }
        var t = table
        t.rows[order[row]][c] = value
        commit(t)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let field = control as? CellField else { return false }
        let row = tableView.row(for: field), c = field.tag
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            move(from: row, column: c, by: 1)
        case #selector(NSResponder.insertBacktab(_:)):
            move(from: row, column: c, by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            window?.makeFirstResponder(tableView)
            if row + 1 < table.rows.count { edit(row: row + 1, column: c) }
        case #selector(NSResponder.cancelOperation(_:)):
            field.abortEditing()
            field.attributedStringValue = TableCellText.attributed(field.raw, theme: theme, header: false, align: table.align[c])
            window?.makeFirstResponder(superview)
        default:
            return false
        }
        return true
    }

    /// Tab: the next cell, wrapping to the next row; past the last one, a new row.
    private func move(from row: Int, column c: Int, by step: Int) {
        let n = table.columnCount
        var index = row * n + c + step
        window?.makeFirstResponder(tableView)          // commits the current cell
        if index >= table.rows.count * n {
            var t = table
            t.rows.append(Array(repeating: "", count: n))
            commit(t)
            index = (t.rows.count - 1) * n           // empty cells sort last: the new row is the last one shown
        }
        index = max(0, index)
        edit(row: index / n, column: index % n)
    }

    /// Starts editing a cell on the next turn: a cell commit rewrites the
    /// text, and the table view reloads after that settles.
    private func edit(row: Int, column: Int) {
        DispatchQueue.main.async { [weak self] in
            DispatchQueue.main.async {
                guard let self, row < self.tableView.numberOfRows, column < self.tableView.numberOfColumns else { return }
                self.tableView.scrollColumnToVisible(column)
                self.tableView.editColumn(column, row: row, with: nil, select: true)
            }
        }
    }

    // MARK: - Header rename

    @objc private func doubleClicked(_ sender: Any?) {
        guard tableView.clickedRow < 0, tableView.clickedColumn >= 0 else { return }
        renameColumn(tableView.clickedColumn)
    }

    private func renameColumn(_ c: Int) {
        guard let header = tableView.headerView else { return }
        let rect = header.convert(header.headerRect(ofColumn: c), to: self)
        let field = NSTextField(string: table.header[c])
        field.font = BitFonts.font(theme.font, size: theme.tableFontSize - 1, weight: .semibold)
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = .textBackgroundColor
        field.focusRingType = .default
        field.frame = rect.insetBy(dx: padding - 2, dy: (rect.height - 20) / 2)
        field.tag = c
        field.target = self
        field.action = #selector(headerRenamed(_:))
        addSubview(field)
        headerEditor = field
        window?.makeFirstResponder(field)
    }

    @objc private func headerRenamed(_ field: NSTextField) {
        guard headerEditor === field else { return }
        headerEditor = nil
        field.removeFromSuperview()
        var t = table
        if field.tag < t.columnCount { t.header[field.tag] = field.stringValue }
        commit(t)
    }

    // MARK: - Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = tableView.clickedRow, c = tableView.clickedColumn
        func item(_ title: String, _ action: @escaping () -> Void) -> NSMenuItem { MenuClosure.item(title, action) }
        let storageRow = row >= 0 && row < order.count ? order[row] : nil
        func shortcut(_ i: NSMenuItem, _ key: String, _ mods: NSEvent.ModifierFlags) -> NSMenuItem {
            i.keyEquivalent = key
            i.keyEquivalentModifierMask = mods
            return i
        }
        menu.addItem(shortcut(item("Insert Row Above") { [unowned self] in self.insertRow(at: storageRow ?? 0) }, "\r", [.command, .shift]))
        menu.addItem(shortcut(item("Insert Row Below") { [unowned self] in self.insertRow(at: (storageRow ?? self.table.rows.count - 1) + 1) },
                              "\r", .command))
        menu.addItem(.separator())
        let col = max(0, c)
        menu.addItem(shortcut(item("Insert Column Left") { [unowned self] in self.insertColumn(at: col) },
                              String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!)), [.command, .option]))
        menu.addItem(shortcut(item("Insert Column Right") { [unowned self] in self.insertColumn(at: col + 1) },
                              String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), [.command, .option]))
        if c >= 0 { menu.addItem(item("Rename Column") { [unowned self] in self.renameColumn(c) }) }
        menu.addItem(.separator())
        if let storageRow, table.rows.count > 1 || !table.rows.isEmpty {
            menu.addItem(item("Delete Row") { [unowned self] in
                var t = self.table; t.rows.remove(at: storageRow); self.commit(t)
            })
        }
        if c >= 0, table.columnCount > 1 {
            menu.addItem(item("Delete Column") { [unowned self] in self.deleteColumn(c) })
        }
        if c >= 0 {
            menu.addItem(.separator())
            let align = NSMenuItem(title: "Align", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (title, a) in [("Left", PipeTable.Align.left), ("Center", .center), ("Right", .right)] {
                let i = item(title) { [unowned self] in var t = self.table; t.align[c] = a; self.commit(t) }
                i.state = (table.align[c] == a || (a == .left && table.align[c] == .none)) ? .on : .off
                sub.addItem(i)
            }
            align.submenu = sub
            menu.addItem(align)
            let sort = NSMenuItem(title: "Sort", action: nil, keyEquivalent: "")
            let sortMenu = NSMenu()
            let asc = item("Ascending") { [unowned self] in var t = self.table; t.sort = .init(column: c, descending: false); self.commit(t) }
            let desc = item("Descending") { [unowned self] in var t = self.table; t.sort = .init(column: c, descending: true); self.commit(t) }
            asc.state = table.sort == .init(column: c, descending: false) ? .on : .off
            desc.state = table.sort == .init(column: c, descending: true) ? .on : .off
            sortMenu.addItem(asc)
            sortMenu.addItem(desc)
            if table.sort != nil {
                sortMenu.addItem(.separator())
                sortMenu.addItem(item("Don’t Sort") { [unowned self] in var t = self.table; t.sort = nil; self.commit(t) })
            }
            sort.submenu = sortMenu
            menu.addItem(sort)
        }
        menu.addItem(.separator())
        menu.addItem(item("Copy as Markdown") { [unowned self] in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.table.markdown(), forType: .string)
        })
        menu.addItem(item("Delete Table") { [unowned self] in self.onDelete?() })
    }

    private func insertRow(at index: Int, column: Int = 0) {
        var t = table
        t.rows.insert(Array(repeating: "", count: t.columnCount), at: max(0, min(index, t.rows.count)))
        commit(t)
        // Rows show in storage order unless sorted; a new empty row sorts last.
        edit(row: table.sort == nil ? max(0, min(index, t.rows.count - 1)) : t.rows.count - 1, column: min(column, t.columnCount - 1))
    }

    private func insertColumn(at index: Int) {
        var t = table
        let i = max(0, min(index, t.columnCount))
        t.header.insert("", at: i)
        t.align.insert(.none, at: i)
        for r in t.rows.indices { t.rows[r].insert("", at: i) }
        if !t.widths.isEmpty { t.widths.insert(t.widths.min() ?? 1, at: i) }
        if !t.types.isEmpty { t.types.insert(.auto, at: i) }
        if let s = t.sort, s.column >= i { t.sort = .init(column: s.column + 1, descending: s.descending) }
        commit(t)
        // After the table reloads (the header text must be the new, empty one).
        DispatchQueue.main.async { [weak self] in DispatchQueue.main.async { self?.renameColumn(i) } }
    }

    private func deleteColumn(_ c: Int) {
        var t = table
        t.header.remove(at: c)
        t.align.remove(at: c)
        for r in t.rows.indices { t.rows[r].remove(at: c) }
        if c < t.widths.count { t.widths.remove(at: c) }
        if c < t.types.count { t.types.remove(at: c) }
        if let s = t.sort { t.sort = s.column == c ? nil : s.column > c ? .init(column: s.column - 1, descending: s.descending) : s }
        commit(t)
    }

    @objc private func appendRow(_ sender: Any?) {
        var t = table
        t.rows.append(Array(repeating: "", count: t.columnCount))
        commit(t)
        edit(row: t.rows.count - 1, column: 0)
    }

    @objc private func appendColumn(_ sender: Any?) { insertColumn(at: table.columnCount) }

    // MARK: - Keyboard: add rows and columns from a cell

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let cell = editingCell, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad])
        let key = event.charactersIgnoringModifiers?.unicodeScalars.first?.value ?? 0
        let storageRow = cell.row < order.count ? order[cell.row] : table.rows.count - 1
        switch (key, mods) {
        case (13, [.command]), (3, [.command]):                       // ⌘↩
            window?.makeFirstResponder(tableView)
            insertRow(at: storageRow + 1, column: cell.column)
        case (13, [.command, .shift]), (3, [.command, .shift]):       // ⇧⌘↩
            window?.makeFirstResponder(tableView)
            insertRow(at: storageRow, column: cell.column)
        case (UInt32(NSRightArrowFunctionKey), [.command, .option]):  // ⌥⌘→
            window?.makeFirstResponder(tableView)
            insertColumn(at: cell.column + 1)
        case (UInt32(NSLeftArrowFunctionKey), [.command, .option]):   // ⌥⌘←
            window?.makeFirstResponder(tableView)
            insertColumn(at: cell.column)
        default:
            return super.performKeyEquivalent(with: event)
        }
        return true
    }

    // MARK: - Hover

    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds.insetBy(dx: -28, dy: -8), options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    private func setHover(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            for b in [addRow, addColumn] {
                if on { b.alphaValue = 0; b.isHidden = false }
                b.animator().alphaValue = on ? 1 : 0
            }
        } completionHandler: { [weak self] in
            guard let self, !on else { return }
            self.addRow.isHidden = true
            self.addColumn.isHidden = true
        }
    }

    /// Hover buttons may sit just outside the table's own frame.
    override func hitTest(_ point: NSPoint) -> NSView? {
        for b in [addRow, addColumn] where !b.isHidden && b.frame.contains(convert(point, from: superview)) { return b }
        return super.hitTest(point)
    }

    /// Cell editing starts on the first click (not select-then-click).
    fileprivate func shouldEditOnClick(_ view: NSView) -> Bool { view is CellField }
}

// MARK: - Pieces

/// An NSTableView whose editable cells take the first click.
private final class CellTableView: NSTableView {
    weak var owner: BitTableView?
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let v = responder as? NSView, owner?.shouldEditOnClick(v) == true { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
    // No focus ring around the whole table.
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// A cell's text field: shows rendered markdown, edits the raw text.
final class CellField: NSTextField {
    var raw = ""
    override func becomeFirstResponder() -> Bool {
        stringValue = raw
        return super.becomeFirstResponder()
    }
}

private final class CellView: NSTableCellView {
    let field = CellField()
    var padding: CGFloat = 8 { didSet { needsLayout = true } }

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        field.isBordered = false
        field.drawsBackground = false
        field.isEditable = true
        field.isSelectable = true
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        addSubview(field)
        textField = field
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        let h = field.intrinsicContentSize.height
        field.frame = CGRect(x: padding, y: ((bounds.height - h) / 2).rounded(), width: bounds.width - 2 * padding, height: h)
    }
}

/// The header: no fill, no bezels; text drawn by `QuietHeaderCell`, the rules by `RulesView`.
final class QuietHeaderView: NSTableHeaderView {
    var sort: PipeTable.Sort?
    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        for (i, column) in table.tableColumns.enumerated() {
            let rect = headerRect(ofColumn: i)
            guard rect.intersects(dirtyRect), let cell = column.headerCell as? QuietHeaderCell else { continue }
            cell.sortIndicator = sort?.column == i ? (sort!.descending ? "chevron.down" : "chevron.up") : nil
            cell.draw(withFrame: rect, in: self)
        }
    }
}

final class QuietHeaderCell: NSTableHeaderCell {
    var sortIndicator: String?
    /// The first column of a collection table starts on the rules' edge.
    var leadingInset: CGFloat?

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let padding = (cellFrame.height * 0.28).rounded()
        var textRect = cellFrame.insetBy(dx: padding, dy: 0)
        if let leadingInset { textRect.size.width += textRect.minX - cellFrame.minX - leadingInset; textRect.origin.x = cellFrame.minX + leadingInset }
        if let symbol = sortIndicator, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))) {
            let size = image.size
            let x = alignment == .right ? textRect.minX : textRect.maxX - size.width
            image.draw(in: CGRect(x: x, y: (cellFrame.midY - size.height / 2).rounded(), width: size.width, height: size.height))
            if alignment == .right { textRect.origin.x += size.width + 4 }
            textRect.size.width -= size.width + 4
        }
        let text = attributedStringValue
        let h = text.size().height
        text.draw(with: CGRect(x: textRect.minX, y: cellFrame.midY - h / 2, width: textRect.width, height: h),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// Booktabs-style rules: a firm rule above the header and below the last row,
/// a lighter one under the header, hairlines between rows.
final class RulesView: NSView {
    var rowHeight: CGFloat = 28
    var rows = 0
    var contentWidth: CGFloat = 0
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let w = contentWidth
        let scale = window?.backingScaleFactor ?? 2
        let hair = 1 / scale
        NSColor.labelColor.withAlphaComponent(0.55).setFill()
        CGRect(x: 0, y: 0, width: w, height: 1).fill()
        CGRect(x: 0, y: rowHeight * CGFloat(rows + 1), width: w, height: 1).fill()
        NSColor.labelColor.withAlphaComponent(0.3).setFill()
        CGRect(x: 0, y: rowHeight - hair, width: w, height: max(hair, 0.75)).fill()
        NSColor.separatorColor.setFill()
        for r in 1..<max(1, rows) {
            CGRect(x: 0, y: rowHeight * CGFloat(r + 1) - hair, width: w, height: hair).fill()
        }
    }
}

/// A small borderless "+" (or "+ New Row") that appears on hover.
final class HoverButton: NSButton {
    convenience init(symbol: String, label: String?) {
        self.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label ?? "Add Column")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        title = label ?? ""
        imagePosition = label == nil ? .imageOnly : .imageLeading
        isBordered = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        contentTintColor = .tertiaryLabelColor
        toolTip = label ?? "Add Column"
        setAccessibilityLabel(label ?? "Add Column")
    }
}

/// Menu items that run a closure (kept in `representedObject`).
final class MenuClosure: NSObject {
    static let shared = MenuClosure()
    final class Box: NSObject { let run: () -> Void; init(_ run: @escaping () -> Void) { self.run = run } }
    static func item(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = shared
        item.representedObject = Box(handler)
        return item
    }
    @objc func run(_ sender: NSMenuItem) { (sender.representedObject as? Box)?.run() }
}
#endif

#if os(macOS)
/// A soft edge where a wide table is clipped (your note): a fade on the side
/// that has more columns, appearing only while there is something hidden
/// there. AppKit's scroll edge effects only exist for title bars and split
/// item accessories, so this is a gradient mask on the scroll view.
enum EdgeFade {
    static let width: CGFloat = 28

    static func update(_ scroll: NSScrollView) {
        guard let doc = scroll.documentView else { return }
        let clip = scroll.contentView.bounds
        let left = clip.minX > 0.5
        let right = doc.frame.width - clip.maxX > 0.5
        scroll.wantsLayer = true
        guard left || right, scroll.bounds.width > 2 * width else { scroll.layer?.mask = nil; return }
        let mask = (scroll.layer?.mask as? CAGradientLayer) ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = scroll.bounds
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        let f = Double(width / scroll.bounds.width)
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor
        mask.colors = [left ? clear : solid, solid, solid, right ? clear : solid]
        mask.locations = [0, NSNumber(value: f), NSNumber(value: 1 - f), 1]
        scroll.layer?.mask = mask
        CATransaction.commit()
    }
}

/// What the app's table self-test (`-BitShow tabletest`) and cursor check look at.
@_spi(Checks) public protocol CheckableTable: NSView {
    var tableView: NSTableView { get }
    /// The cell being edited.
    var editingPosition: (row: Int, column: Int)? { get }
}

extension BitTableView: CheckableTable {
    var editingPosition: (row: Int, column: Int)? { editingCell.map { ($0.row, $0.column) } }
}

extension BitTextView {
    /// The table views laid over this text, in document order.
    @_spi(Checks) public var checkableTables: [any CheckableTable] { tableViews }
}
#endif
