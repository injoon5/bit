#if os(macOS)
import AppKit
import BitKit

/// A pipe table shown as a stock `NSTableView` over the space its first line
/// reserves in the text. Quiet like the print style: a rule above and
/// below, hairlines between rows, a semibold header in secondary color.
///
/// Everything you do here is written back as one plain-text edit of the
/// table's lines (undoable with the page's ⌘Z):
/// - click a cell to edit it (raw markdown while editing); Tab / ⇧Tab and
///   Return move between cells; Tab past the last cell adds a row;
/// - double-click a header to rename the column; a click on a header does nothing else, so
///   the rename's first click never sorts (B-10);
/// - the context menu's Sort sorts (`sort=` in the `{: }` line; rows keep their order in the text);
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
    private let scroll = SidewaysScroller()
    let tableView: NSTableView = CellTableView()
    private let rules = RulesView()
    private var configuring = false
    private var resizeWrite: DispatchWorkItem?
    let addRow = HoverButton(symbol: "plus", title: "New Row", help: "New Row")
    let addColumn = HoverButton(symbol: "plus", help: "Add Column")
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
        let header = QuietHeaderView()
        // A right-click on a header gives the table's menu (with Sort), not the text's (M-06).
        header.onMenu = { [weak self] c in self?.menu(row: -1, column: c, editing: false) }
        tableView.headerView = header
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
        // A full reload would end the cell being edited: keep typing undisturbed, but show what
        // changed elsewhere meanwhile (sync, the other pane) in every other cell (S-32). If the
        // edit reorders a sorted table, the rows wait for the editing to end, as before.
        if !force, editingCell != nil || headerEditor != nil, new.columnCount == table.columnCount, new.rows.count == table.rows.count {
            let old = table
            let editing = editingCell
            table = new
            guard newTheme == theme, new.displayOrder() == order else { return }
            configuring = true
            defer { configuring = false }
            for (r, i) in order.enumerated() where old.rows[i] != new.rows[i] {
                let columns = IndexSet((0..<new.columnCount).filter { c in
                    old.rows[i].dropFirst(c).first != new.rows[i].dropFirst(c).first && !(editing?.row == r && editing?.column == c)
                })
                if !columns.isEmpty { tableView.reloadData(forRowIndexes: [r], columnIndexes: columns) }
            }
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

    var padding: CGFloat { TableLook.padding(theme) }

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
        updateHoverArea()
    }

    /// The cell being edited (view-based tables don't keep `editedRow`).
    var editingCell: (row: Int, column: Int, field: CellField)? {
        guard let editor = window?.firstResponder as? NSTextView, let field = editor.delegate as? CellField,
              field.isDescendant(of: self) else { return nil }
        let row = tableView.row(for: field)
        return row >= 0 ? (row, field.tag, field) : nil
    }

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
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
            // The row above or below, same column; past the first or last row, out of the table.
            let down = selector == #selector(NSResponder.moveDown(_:))
            let x = convert(tableView.rect(ofColumn: c), from: tableView).minX + padding
            let next = row + (down ? 1 : -1)
            window?.makeFirstResponder(tableView)
            if next >= 0, next < table.rows.count { edit(row: next, column: c) }
            else if let onLeave { onLeave(down ? .down(x) : .up(x)) }
            else { edit(row: row, column: c) }
        case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)):
            // As in Numbers: Left at the start of a cell's text goes to the end of the cell
            // before, Right at its end to the start of the next (rows wrap; not past the
            // first or last cell). Elsewhere, or with a selection, the caret moves as usual (M-16).
            let right = selector == #selector(NSResponder.moveRight(_:))
            let sel = textView.selectedRange()
            guard sel.length == 0, sel.location == (right ? (textView.string as NSString).length : 0),
                  let next = table.cell(after: row, column: c, step: right ? 1 : -1),
                  next.displayRow != row || next.column != c else { return false }
            window?.makeFirstResponder(tableView)          // commits the current cell
            edit(row: next.displayRow, column: next.column, caretAtEnd: !right)
        case #selector(NSResponder.cancelOperation(_:)):
            field.abortEditing()
            field.attributedStringValue = TableCellText.attributed(field.raw, theme: theme, header: false, align: table.align[c])
            if let onLeave { onLeave(.select) } else { window?.makeFirstResponder(superview) }
        default:
            return false
        }
        return true
    }

    /// Tab: the next cell, wrapping to the next row; past the last one, a new row.
    private func move(from row: Int, column c: Int, by step: Int) {
        let next = table.cell(after: row, column: c, step: step)
        window?.makeFirstResponder(tableView)          // commits the current cell
        guard let next else {
            var t = table
            t.appendRow()
            commit(t)
            return edit(row: t.rows.count - 1, column: 0)
        }
        edit(row: next.displayRow, column: next.column)
    }

    /// How the keyboard left the cells: Up from the first row or Down from the last (with the
    /// cell's left edge, in this view), or Esc.
    enum Leave { case up(CGFloat), down(CGFloat), select }
    var onLeave: ((Leave) -> Void)?

    /// Starts editing the cell of `row` under `x` (this view's coordinates), or the nearest
    /// one. Without `x`: the first column, or the last when `fromEnd`.
    func edit(row: Int, nearestTo x: CGFloat?, fromEnd: Bool = false) {
        let columns = tableView.numberOfColumns
        guard columns > 0 else { return }
        var column = fromEnd ? columns - 1 : 0
        if let x {
            let px = tableView.convert(CGPoint(x: x, y: 0), from: self).x
            func distance(_ c: Int) -> CGFloat {
                let r = tableView.rect(ofColumn: c)
                return px < r.minX ? r.minX - px : px > r.maxX ? px - r.maxX : 0
            }
            column = (0..<columns).min { distance($0) < distance($1) } ?? 0
        }
        edit(row: row, column: column)
    }

    /// Starts editing a cell on the next turn: a cell commit rewrites the
    /// text, and the table view reloads after that settles. Its text is selected, or with
    /// `caretAtEnd` the caret goes to its end (true) or start (false).
    func edit(row: Int, column: Int, caretAtEnd: Bool? = nil) {
        DispatchQueue.main.async { [weak self] in
            DispatchQueue.main.async {
                guard let self, row < self.tableView.numberOfRows, column < self.tableView.numberOfColumns else { return }
                self.tableView.scrollColumnToVisible(column)
                self.tableView.editColumn(column, row: row, with: nil, select: true)
                if let caretAtEnd, let editor = self.editingCell?.field.currentEditor() {
                    editor.selectedRange = NSRange(location: caretAtEnd ? (editor.string as NSString).length : 0, length: 0)
                }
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
        field.allowsWritingTools = false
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

    /// A right-click in a cell's padding: the table view's own menu, for the clicked cell.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        addItems(to: menu, row: tableView.clickedRow, column: tableView.clickedColumn)
    }

    /// The table's menu for a cell (row -1: a header), wherever the right-click lands: its
    /// text, a header, the padding (M-06). A cell being edited starts it with Cut, Copy and
    /// Paste, which go to its field editor (the first responder).
    func menu(row: Int, column: Int, editing: Bool) -> NSMenu {
        let menu = NSMenu()
        if editing {
            menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
            menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "")
            menu.addItem(.separator())
        }
        addItems(to: menu, row: row, column: column)
        return menu
    }

    fileprivate func menu(for field: CellField, editing: Bool) -> NSMenu? {
        let row = tableView.row(for: field)
        guard row >= 0 else { return nil }
        return menu(row: row, column: field.tag, editing: editing)
    }

    private func addItems(to menu: NSMenu, row: Int, column c: Int) {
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
        if let storageRow {
            menu.addItem(item("Delete Row") { [unowned self] in
                var t = self.table; t.rows.remove(at: storageRow); self.commit(t)
            })
        }
        if c >= 0, table.columnCount > 1 {
            menu.addItem(item("Delete Column") { [unowned self] in var t = self.table; t.removeColumn(at: c); self.commit(t) })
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
        t.insertRow(at: index)
        commit(t)
        // Rows show in storage order unless sorted; a new empty row sorts last.
        edit(row: table.sort == nil ? max(0, min(index, t.rows.count - 1)) : t.rows.count - 1, column: min(column, t.columnCount - 1))
    }

    private func insertColumn(at index: Int) {
        var t = table
        let i = max(0, min(index, t.columnCount))
        t.insertColumn(at: i)
        commit(t)
        // After the table reloads (the header text must be the new, empty one).
        DispatchQueue.main.async { [weak self] in DispatchQueue.main.async { self?.renameColumn(i) } }
    }

    @objc private func appendRow(_ sender: Any?) {
        var t = table
        t.appendRow()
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

    /// The + buttons sit partly outside the table's frame (below the bottom rule, right of the
    /// last column), so the hover area can't be the table's own: `.inVisibleRect` makes it the
    /// table's bounds and the buttons faded on the way to them (B-09). It lives on the text
    /// view instead, around the table and both buttons, in the text view's coordinates.
    private var tracking: NSTrackingArea?
    private weak var trackingHost: NSView?

    /// The table, a little room around it, and its buttons, in the superview's coordinates.
    var hoverRect: CGRect {
        var r = frame.insetBy(dx: -28, dy: -8)
        for b in [addRow, addColumn] { r = r.union(convert(b.frame, to: superview)) }
        return r
    }

    private func updateHoverArea() {
        if let tracking { trackingHost?.removeTrackingArea(tracking) }
        tracking = nil
        guard let host = superview else { return }
        let area = NSTrackingArea(rect: hoverRect, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self, userInfo: nil)
        host.addTrackingArea(area)
        tracking = area
        trackingHost = host
    }

    var hoverArea: NSTrackingArea? { tracking }

    override var frame: NSRect { didSet { if frame != oldValue { updateHoverArea() } } }

    override func viewWillMove(toSuperview newSuperview: NSView?) {
        // The area doesn't keep its owner: it goes with the table.
        if let tracking { trackingHost?.removeTrackingArea(tracking) }
        tracking = nil
        super.viewWillMove(toSuperview: newSuperview)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        updateHoverArea()
    }

    override func mouseEntered(with event: NSEvent) { setHover(true) }
    override func mouseExited(with event: NSEvent) { setHover(false) }

    func setHover(_ on: Bool) {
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
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// A cell's text field: shows rendered markdown, edits the raw text.
final class CellField: NSTextField {
    var raw = ""
    override func becomeFirstResponder() -> Bool {
        stringValue = raw
        return super.becomeFirstResponder()
    }

    private var table: BitTableView? {
        sequence(first: self as NSView) { $0.superview }.lazy.compactMap { $0 as? BitTableView }.first
    }

    /// A right-click on the cell's text gives the table's menu (M-06).
    override func menu(for event: NSEvent) -> NSMenu? {
        table?.menu(for: self, editing: false) ?? super.menu(for: event)
    }

    /// While the cell is edited the click lands on its field editor, whose delegate this field
    /// is (NSTextViewDelegate): the table's menu, with Cut, Copy and Paste.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        table?.menu(for: self, editing: true) ?? menu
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
        field.allowsWritingTools = false        // no AI: its field editor offers none (M-07)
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

    /// The field is inset and only as tall as its text: a click in the rest of the drawn cell
    /// edits it too, the caret at the end (B-12).
    override func mouseDown(with event: NSEvent) {
        guard field.isEditable, window?.makeFirstResponder(field) == true else { return super.mouseDown(with: event) }
        let end = (field.currentEditor()?.string as NSString?)?.length ?? 0
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
    }
}
#endif
