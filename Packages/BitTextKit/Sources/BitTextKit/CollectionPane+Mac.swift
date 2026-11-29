#if os(macOS)
import AppKit
import BitKit

/// A collection's rows on the Mac (M4, D9): a quiet toolbar (the view
/// switcher, Sort and Filter as stock pull-down menus, New), then one of
///
/// - **Table:** a stock `NSTableView` in the M3 table look (booktabs rules,
///   semibold header, header click sorts, columns resize). One row per child
///   page; a click on its title opens it; every other cell edits its value in
///   place with the stock control for its type. The header's menu renames,
///   retypes, edits options, hides or deletes a property; a hover + adds one.
/// - **List:** a stock source-style list (icon, title, two properties).
/// - **Gallery:** an `NSCollectionView` of cards: the page's first image
///   (the M3 blob thumbnails) or its first lines.
/// - **Calendar:** a drawn month grid (`CalendarGridView`) by a date property,
///   with the month's name and back / Today / forward in the toolbar.
///
/// The same view shows a whole collection page (under its text) and a
/// ` ```bit-view ``` ` block inside any page (`embedded`, a fixed view, a
/// capped number of rows).
public final class MacCollectionPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSCollectionViewDataSource,
                                      NSCollectionViewDelegate, NSTextFieldDelegate, NSTokenFieldDelegate, NSMenuDelegate {

    public let collectionId: String
    public var onOpen: ((String) -> Void)?
    /// The rows or the view changed: the host lays out again (`fittingHeight`).
    public var onHeightChange: (() -> Void)?
    /// `bit-view` blocks: the view the block names, at most `maxRows` rows.
    public var fixedViewId: String? { didSet { if fixedViewId != oldValue { reload() } } }
    public var maxRows: Int? { didSet { if maxRows != oldValue { reload() } } }
    /// `bit-view` blocks: the switcher rewrites the block's `view=`; Remove deletes the block.
    public var onChangeView: ((CollectionView.Kind) -> Void)?
    public var onRemove: (() -> Void)?
    public var theme: EditorTheme { didSet { if theme != oldValue { reload() } } }

    private(set) var snap: CollectionSnapshot?
    private var rows: [CollectionRow] = []
    private var current = CollectionView(kind: .table)
    private var columns: [PropDef] = []
    private var observation: StoreObservation?

    private let bar = NSStackView()
    private let titleLabel = LinkButton()
    private var collectionTitle = ""
    private let switcher = NSSegmentedControl()
    private let sortButton = BarPopUpButton(frame: .zero, pullsDown: true)
    private let filterButton = BarPopUpButton(frame: .zero, pullsDown: true)
    private let newButton = NSButton()
    private let more = LinkButton()
    private let empty = NSTextField(labelWithString: "No pages yet")
    private var cursorTracker: OverlayCursorTracker?

    // The calendar (2-3).
    private let calendarGrid = CalendarGridView()
    private let monthLabel = NSTextField(labelWithString: "")
    /// Back / Today / forward, Calendar.app's momentary segmented control.
    private let monthNav = NSSegmentedControl()
    static let calendarHeaderHeight: CGFloat = 34
    private let dateButton = BarPopUpButton(frame: .zero, pullsDown: true)
    private let addDate = NSButton(title: "Add Date Property", target: nil, action: nil)
    /// The month shown; nil = this month.
    private var month: MonthGrid?

    private let tableScroll = NSScrollView()
    private let table = PaneTableView()
    private let rules = RulesView()
    private let addProperty = HoverButton(symbol: "plus", label: nil)
    private let listScroll = NSScrollView()
    private let list = PaneTableView()
    private let galleryScroll = NSScrollView()
    private let gallery = NSCollectionView()
    private var configuring = false

    static let barHeight: CGFloat = 30
    /// Between the bar's bottom and a table's top rule.
    static let tableGap: CGFloat = 2
    static let listRowHeight: CGFloat = 40
    static let card = CGSize(width: 176, height: 178)

    public init(collectionId: String, theme: EditorTheme) {
        self.collectionId = collectionId
        self.theme = theme
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 200))
        buildBar()
        buildTable()
        buildList()
        buildGallery()
        buildCalendar()
        empty.textColor = .tertiaryLabelColor
        empty.font = .systemFont(ofSize: NSFont.systemFontSize)
        addSubview(empty)
        more.bezelStyle = .inline
        more.isBordered = false
        more.contentTintColor = .secondaryLabelColor
        more.target = self
        more.action = #selector(openCollection)
        addSubview(more)
        cursorTracker = OverlayCursorTracker(self)
        if let store = CollectionSupport.store {
            observation = store.observeCollection(collectionId) { [weak self] snap in self?.apply(snap) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    /// The list runs 8 pt past the pane on each side (its inset rows line up
    /// with the text): those 8 pt take the row's click too.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point) { return hit }
        guard !listScroll.isHidden, let superview else { return nil }
        let local = convert(point, from: superview)
        return listScroll.frame.contains(local) ? listScroll.hitTest(convert(local, to: listScroll.superview)) : nil
    }

    // MARK: - Building

    private func buildBar() {
        // A `bit-view` block's name: a link to the collection (the whole label takes the click).
        titleLabel.isBordered = false
        titleLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .left
        titleLabel.target = self
        titleLabel.action = #selector(titleClicked)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        switcher.segmentCount = CollectionView.Kind.allCases.count
        for (i, kind) in CollectionView.Kind.allCases.enumerated() {
            switcher.setImage(NSImage(systemSymbolName: kind.symbol, accessibilityDescription: kind.title), forSegment: i)
            switcher.setToolTip(kind.title, forSegment: i)
        }
        // A stock view switcher (Finder's): regular size, the system's widths and selection animation (your note).
        switcher.trackingMode = .selectOne
        switcher.segmentStyle = .automatic
        switcher.target = self
        switcher.action = #selector(switchView(_:))
        switcher.setAccessibilityLabel("View")
        for (button, symbol, label) in [(sortButton, "arrow.up.arrow.down", "Sort"), (filterButton, "line.3.horizontal.decrease", "Filter"),
                                        (dateButton, "calendar", "Date")] {
            button.isBordered = false
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            button.menu = NSMenu()
            button.menu?.delegate = self
            button.addItem(withTitle: label)
            button.item(at: 0)?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
            button.contentTintColor = .secondaryLabelColor
            button.setAccessibilityLabel(label)
        }
        newButton.title = "New"
        newButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        newButton.imagePosition = .imageLeading
        newButton.bezelStyle = .push
        newButton.controlSize = .small
        newButton.target = self
        newButton.action = #selector(newRow as () -> Void)
        newButton.toolTip = "New page in this collection"
        dateButton.toolTip = "The date property the calendar uses"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        for v in [titleLabel, switcher, spacer, dateButton, sortButton, filterButton, newButton] {
            bar.addArrangedSubview(v)
        }
        for v in [sortButton, filterButton, dateButton] { bar.setCustomSpacing(0, after: v) }
        bar.setCustomSpacing(6, after: filterButton)
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.alignment = .centerY
        bar.menu = NSMenu()
        bar.menu?.delegate = self
        addSubview(bar)
    }

    private func buildCalendar() {
        // The month's name on the grid's leading edge, back / Today / forward on its trailing edge.
        monthLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        addSubview(monthLabel)
        monthNav.trackingMode = .momentary
        monthNav.segmentCount = 3
        monthNav.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous Month"), forSegment: 0)
        monthNav.setLabel("Today", forSegment: 1)
        monthNav.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next Month"), forSegment: 2)
        monthNav.setToolTip("Previous Month", forSegment: 0)
        monthNav.setToolTip("Next Month", forSegment: 2)
        monthNav.segmentStyle = .automatic
        monthNav.target = self
        monthNav.action = #selector(monthNavClicked(_:))
        monthNav.setAccessibilityLabel("Month")
        addSubview(monthNav)
        calendarGrid.onOpen = { [weak self] id in self?.onOpen?(id) }
        calendarGrid.onNew = { [weak self] iso in self?.newRow(dated: iso) }
        addSubview(calendarGrid)
        addDate.bezelStyle = .push
        addDate.controlSize = .small
        addDate.target = self
        addDate.action = #selector(addDateProperty)
        addSubview(addDate)
    }

    private func buildTable() {
        table.owner = self
        table.dataSource = self
        table.delegate = self
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.gridStyleMask = []
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        table.allowsColumnResizing = true
        table.headerView = QuietHeaderView()
        table.headerView?.menu = NSMenu()
        table.headerView?.menu?.delegate = self
        table.setAccessibilityLabel("Collection table")
        tableScroll.documentView = table
        tableScroll.drawsBackground = false
        tableScroll.hasHorizontalScroller = true
        tableScroll.hasVerticalScroller = false
        tableScroll.autohidesScrollers = true
        tableScroll.scrollerStyle = .overlay
        tableScroll.horizontalScroller?.controlSize = .mini
        tableScroll.verticalScrollElasticity = .none
        tableScroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: tableScroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let s = self?.tableScroll { EdgeFade.update(s) } }
        }
        addSubview(tableScroll)
        addSubview(rules)
        addProperty.target = self
        addProperty.action = #selector(addPropertyMenu(_:))
        addProperty.toolTip = "Add Property"
        addSubview(addProperty)
    }

    private func buildList() {
        list.owner = self
        list.dataSource = self
        list.delegate = self
        list.style = .inset
        list.headerView = nil
        list.backgroundColor = .clear
        list.rowHeight = Self.listRowHeight
        list.addTableColumn(NSTableColumn(identifier: .init("list")))
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        // Anywhere on a row opens it (its labels, the space after them, the inset edges).
        list.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(listClicked(_:))))
        list.setAccessibilityLabel("Collection list")
        listScroll.documentView = list
        listScroll.drawsBackground = false
        listScroll.hasVerticalScroller = false
        listScroll.verticalScrollElasticity = .none
        addSubview(listScroll)
    }

    private func buildGallery() {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = Self.card
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        gallery.collectionViewLayout = layout
        gallery.dataSource = self
        gallery.delegate = self
        gallery.isSelectable = true
        gallery.backgroundColors = [.clear]
        gallery.register(GalleryCard.self, forItemWithIdentifier: GalleryCard.id)
        gallery.setAccessibilityLabel("Collection gallery")
        galleryScroll.documentView = gallery
        galleryScroll.drawsBackground = false
        galleryScroll.hasVerticalScroller = false
        galleryScroll.verticalScrollElasticity = .none
        addSubview(galleryScroll)
        NotificationCenter.default.addObserver(self, selector: #selector(thumbnailLoaded(_:)), name: Attachments.didLoad, object: nil)
    }

    // MARK: - Data

    private func apply(_ new: CollectionSnapshot?) {
        snap = new
        reload()
    }

    private func reload() {
        guard let snap else {
            rows = []
            needsLayout = true
            return
        }
        if let fixedViewId { current = snap.views.first { $0.id == fixedViewId || $0.kind.rawValue == fixedViewId } ?? snap.views[0] }
        else { current = CollectionSupport.currentView(snap) }
        rows = CollectionQuery.apply(current, schema: snap.schema, rows: snap.rows)
        columns = CollectionSupport.columns(snap, view: current)
        collectionTitle = snap.page.title.isEmpty ? PageText.untitled : snap.page.title
        titleLabel.title = collectionTitle
        titleLabel.toolTip = "Open \(collectionTitle)"
        titleLabel.isHidden = fixedViewId == nil
        configureCalendar(snap)
        // Only when it differs (a change from elsewhere): setting it again under its own click cut its animation short.
        let segment = CollectionView.Kind.allCases.firstIndex(of: current.kind) ?? 0
        if switcher.selectedSegment != segment { switcher.selectedSegment = segment }
        filterButton.item(at: 0)?.title = CollectionSupport.filterTitle(current)
        filterButton.contentTintColor = current.filters.isEmpty ? .secondaryLabelColor : .controlAccentColor
        sortButton.contentTintColor = current.sort == nil ? .secondaryLabelColor : .controlAccentColor
        configuring = true
        configureColumns()
        configuring = false
        table.reloadData()
        list.reloadData()
        gallery.reloadData()
        let hidden = shownRows < rows.count
        more.isHidden = !hidden
        more.title = hidden ? "\(rows.count - shownRows) more in \(collectionTitle) →" : ""
        empty.isHidden = !rows.isEmpty
        empty.stringValue = (snap.rows.isEmpty) ? "No pages yet. Click New to add one." : "No pages match the filters."
        if current.kind == .calendar {
            // The grid shows even with no rows (a day takes a new one); without a date property, say so.
            let hasDate = CollectionQuery.calendarDate(current, schema: snap.schema) != nil
            empty.isHidden = hasDate
            empty.stringValue = "This collection has no date property."
            more.isHidden = true
        }
        needsLayout = true
        onHeightChange?()
    }

    private var shownRows: Int { current.kind == .calendar ? rows.count : min(rows.count, maxRows ?? .max) }

    private var isCalendar: Bool { current.kind == .calendar }

    private func configureCalendar(_ snap: CollectionSnapshot) {
        let on = current.kind == .calendar
        for v in [monthLabel, monthNav] as [NSView] { v.isHidden = !on }
        let dates = snap.schema.filter { $0.type == .date }
        let def = CollectionQuery.calendarDate(current, schema: snap.schema)
        dateButton.isHidden = !on || dates.count < 2
        dateButton.item(at: 0)?.title = def?.name ?? "Date"
        guard on else { return }
        let first = CollectionSupport.firstWeekday()
        let today = DailyNotes.today()
        let shown = month.map { MonthGrid(year: $0.year, month: $0.month, firstWeekday: first) } ?? MonthGrid.containing(today, firstWeekday: first)
        calendarGrid.firstWeekday = first
        calendarGrid.grid = shown
        calendarGrid.today = today
        calendarGrid.compact = fixedViewId != nil
        calendarGrid.byDay = CollectionQuery.byDay(current, schema: snap.schema, rows: snap.rows)
        monthLabel.stringValue = Self.monthTitle(shown)
        addDate.isHidden = def != nil
        if def == nil { monthLabel.isHidden = true; monthNav.isHidden = true }
    }

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMMy")
        return f
    }()

    static func monthTitle(_ grid: MonthGrid) -> String {
        let d = Calendar.current.date(from: DateComponents(year: grid.year, month: grid.month, day: 1, hour: 12)) ?? Date()
        return monthFormatter.string(from: d)
    }

    private func configureColumns() {
        let wanted = ["title"] + columns.map(\.key)
        if table.tableColumns.map(\.identifier.rawValue) != wanted {
            for c in table.tableColumns { table.removeTableColumn(c) }
            for key in wanted {
                let column = NSTableColumn(identifier: .init(key))
                column.headerCell = QuietHeaderCell()
                column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
                column.minWidth = 44
                column.maxWidth = 1200
                column.width = width(for: key)
                table.addTableColumn(column)
            }
        }
        for column in table.tableColumns {
            let key = column.identifier.rawValue
            let def = columns.first { $0.key == key }
            let name = key == "title" ? "Name" : def?.name ?? key
            column.headerCell.attributedStringValue = TableCellText.attributed(name, theme: theme, header: true, align: def?.type == .number ? .right : .left)
            column.headerCell.alignment = def?.type == .number ? .right : .natural
            (column.headerCell as? QuietHeaderCell)?.leadingInset = key == "title" ? 0 : nil
            column.headerToolTip = def.map { "\($0.name) (\($0.type.title))" } ?? "Name"
        }
        table.rowHeight = theme.tableRowHeight
        let sortIndex = current.sort.flatMap { s in table.tableColumns.firstIndex { $0.identifier.rawValue == s.key } }
        (table.headerView as? QuietHeaderView)?.sort = sortIndex.map { PipeTable.Sort(column: $0, descending: current.sort!.descending) }
        table.sortDescriptors = current.sort.map { [NSSortDescriptor(key: $0.key, ascending: !$0.descending)] } ?? []
        table.headerView?.needsDisplay = true
    }

    private func width(for key: String) -> CGFloat {
        if key == "title" { return 210 }
        switch columns.first(where: { $0.key == key })?.type {
        case .checkbox: return 70
        case .number: return 80
        case .date: return 112
        case .select: return 112
        case .url: return 170
        default: return 150
        }
    }

    // MARK: - Layout

    /// The height this pane wants at `width`.
    public func fittingHeight(width: CGFloat) -> CGFloat {
        var h = Self.barHeight + 6
        let n = shownRows
        if isCalendar {
            if !addDate.isHidden { return h + 64 }
            return h + Self.calendarHeaderHeight + CalendarGridView.height(compact: calendarGrid.compact) + 6
        }
        if rows.isEmpty { return h + 44 }
        switch current.kind {
        // The table's top rule sits just under the bar (your note: the gap was far too tall).
        case .table: h += Self.tableGap - 6 + theme.tableRowHeight * CGFloat(n + 1) + theme.tableMargin + 1
        case .list, .calendar: h += Self.listRowHeight * CGFloat(n) + 12
        case .gallery:
            let perRow = max(1, Int((width + 12) / (Self.card.width + 12)))
            h += CGFloat((n + perRow - 1) / perRow) * (Self.card.height + 12) + 4
        }
        if n < rows.count { h += 26 }
        return h.rounded(.up)
    }

    public override func layout() {
        super.layout()
        let w = bounds.width
        bar.frame = CGRect(x: 0, y: 0, width: w, height: Self.barHeight)
        let top = Self.barHeight + 6
        let n = shownRows
        tableScroll.isHidden = current.kind != .table || rows.isEmpty
        rules.isHidden = tableScroll.isHidden
        addProperty.isHidden = current.kind != .table || fixedViewId != nil
        listScroll.isHidden = current.kind != .list || rows.isEmpty
        galleryScroll.isHidden = current.kind != .gallery || rows.isEmpty
        calendarGrid.isHidden = !isCalendar || !addDate.isHidden
        if !isCalendar { addDate.isHidden = true }
        empty.frame = CGRect(x: 0, y: top + 8, width: w, height: 20)
        addDate.sizeToFit()
        addDate.frame.origin = CGPoint(x: 0, y: top + 32)
        var contentBottom = top
        switch current.kind {
        case .table:
            let h = theme.tableRowHeight
            let tableHeight = h * CGFloat(n + 1)
            table.headerView?.frame.size.height = h
            // The sideways scroller sits in the margin under the bottom rule (small, never over a row).
            let ruleTop = Self.barHeight + Self.tableGap
            tableScroll.frame = CGRect(x: 0, y: ruleTop, width: w, height: tableHeight + 1 + theme.tableMargin)
            let contentWidth = table.tableColumns.reduce(0) { $0 + $1.width }
            rules.frame = CGRect(x: 0, y: ruleTop, width: w, height: tableHeight + 1)
            // Sort and Filter end on the table's right edge, not the page's.
            bar.frame.size.width = min(w, max(bar.fittingSize.width, contentWidth))
            rules.rowHeight = h
            rules.rows = n
            rules.contentWidth = min(w, contentWidth)
            rules.needsDisplay = true
            EdgeFade.update(tableScroll)
            let s = addProperty.fittingSize
            addProperty.frame = CGRect(x: min(w - s.width, contentWidth + 4), y: ruleTop + (h - s.height) / 2, width: s.width, height: s.height)
            contentBottom = rules.frame.maxY + theme.tableMargin
        case .list:
            listScroll.frame = CGRect(x: -8, y: top, width: w + 16, height: Self.listRowHeight * CGFloat(n) + 8)
            contentBottom = listScroll.frame.maxY
        case .calendar:
            let hh = Self.calendarHeaderHeight
            monthLabel.sizeToFit()
            // A label draws 2 pt in from its frame: -2 puts the glyphs on the grid's edge.
            monthLabel.frame.origin = CGPoint(x: -2, y: top + ((hh - monthLabel.frame.height) / 2).rounded() - 2)
            monthNav.sizeToFit()
            monthNav.frame.origin = CGPoint(x: w - monthNav.frame.width, y: top + ((hh - monthNav.frame.height) / 2).rounded() - 2)
            calendarGrid.frame = CGRect(x: 0, y: top + hh, width: w, height: CalendarGridView.height(compact: calendarGrid.compact))
            contentBottom = calendarGrid.frame.maxY
        case .gallery:
            let perRow = max(1, Int((w + 12) / (Self.card.width + 12)))
            // Cards fill the row edge to edge, 12 pt apart.
            if let flow = gallery.collectionViewLayout as? NSCollectionViewFlowLayout {
                let itemWidth = ((w - 12 * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
                if abs(flow.itemSize.width - itemWidth) > 0.5 { flow.itemSize = CGSize(width: itemWidth, height: Self.card.height) }
            }
            let height = CGFloat((n + perRow - 1) / perRow) * (Self.card.height + 12)
            galleryScroll.frame = CGRect(x: 0, y: top, width: w, height: height)
            gallery.frame = CGRect(x: 0, y: 0, width: w, height: height)
            contentBottom = galleryScroll.frame.maxY
        }
        more.sizeToFit()
        more.frame.origin = CGPoint(x: 0, y: contentBottom + 2)
    }

    // MARK: - Actions

    @objc private func switchView(_ sender: NSSegmentedControl) {
        guard let snap, sender.selectedSegment >= 0 else { return }
        let kind = CollectionView.Kind.allCases[sender.selectedSegment]
        if fixedViewId != nil {
            // A block in a page: its own text says which view it shows.
            let view = CollectionSupport.view(kind, in: snap)
            if !snap.views.contains(where: { $0.id == view.id }) { CollectionSupport.save(view, in: snap) }
            onChangeView?(kind)
            return
        }
        let view = CollectionSupport.view(kind, in: snap)
        CollectionSupport.setCurrentViewId(view.id, for: snap.page.id)
        if !snap.views.contains(where: { $0.id == view.id }) { CollectionSupport.save(view, in: snap) }
        reload()
    }

    @objc private func newRow() {
        // In a calendar, New dates the row today (or the 1st of the month shown), so it lands on the grid.
        if isCalendar, let snap, CollectionQuery.calendarDate(current, schema: snap.schema) != nil {
            let today = DailyNotes.today()
            let grid = calendarGrid.grid
            return newRow(dated: grid.cells.contains(today) ? today : grid.cells.compactMap { $0 }.first ?? today)
        }
        newRow(dated: nil)
    }

    /// New, or a day in the calendar: a row with the active filters' values
    /// (so it stays visible) and, from a day, that date.
    private func newRow(dated iso: String?) {
        let id = collectionId
        guard let store = CollectionSupport.store else { return }
        // Filtered by a select value: the new row starts with it, so it shows.
        var props: [String: PropValue] = [:]
        if let snap, let iso, let def = CollectionQuery.calendarDate(current, schema: snap.schema) { props[def.key] = .date(iso) }
        if let snap {
            for f in current.filters where f.op == .is {
                guard let def = snap.schema.first(where: { $0.key == f.key }), let v = f.value else { continue }
                props[def.key] = def.type == .multiSelect ? .multi([v]) : PropValue(type: def.type, value: .string(v))
            }
            for f in current.filters where f.op == .checked { props[f.key] = .checkbox(true) }
        }
        let starting = props
        Task { @MainActor [weak self] in
            guard let page = try? await store.addRow(to: id, props: starting) else { return }
            self?.onOpen?(page.id)
        }
    }

    @objc private func openCollection() { onOpen?(collectionId) }
    @objc private func titleClicked() { onOpen?(collectionId) }

    @objc private func monthNavClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: stepMonth(-1)
        case 2: stepMonth(1)
        default: month = nil; reloadCalendar()
        }
    }

    private func stepMonth(_ n: Int) {
        let first = CollectionSupport.firstWeekday()
        month = calendarGrid.grid.adding(months: n, firstWeekday: first)
        reloadCalendar()
    }

    private func reloadCalendar() {
        guard let snap else { return }
        configureCalendar(snap)
        needsLayout = true
        onHeightChange?()
    }

    /// No date property yet: add one (the calendar then uses it).
    @objc private func addDateProperty() {
        guard let snap else { return }
        var schema = snap.schema
        let names = Set(schema.map { $0.name.lowercased() })
        let name = ["Date", "Due", "When"].first { !names.contains($0.lowercased()) } ?? "Date \(schema.count + 1)"
        schema.append(PropDef(name: name, type: .date))
        CollectionSupport.saveSchema(schema, in: snap)
    }

    @objc private func listClicked(_ g: NSClickGestureRecognizer) {
        let r = list.row(at: g.location(in: list))
        guard r >= 0, r < rows.count else { return }
        onOpen?(rows[r].id)
    }

    @objc private func openRow(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpen?(id) }
    }

    @objc private func addPropertyMenu(_ sender: NSButton) {
        guard let snap else { return }
        let menu = CollectionSupport.nsMenu(CollectionSupport.addPropertyMenu(snap) { [weak self] type, done in
            self?.ask(title: "New \(type.title) Property", value: type.title, done: done)
        } + CollectionSupport.hiddenMenu(snap, view: current).map { var m = $0; m.inline = false; return m })
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    /// A stock sheet with one text field (rename, new property, options).
    private func ask(title: String, value: String, done: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let multiline = value.contains("\n") || title.hasPrefix("Options")
        let field: NSTextField = multiline ? NSTextField(string: value) : NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: multiline ? 96 : 24)
        if multiline { field.usesSingleLineMode = false; field.cell?.wraps = true; field.lineBreakMode = .byWordWrapping }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { done(PageText.nfc(field.stringValue)) }
        }
    }

    // MARK: - Menus (sort, filter, header)

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard let snap else { return }
        var items: [CollectionSupport.MenuItem] = []
        if menu === bar.menu {
            items = [.init("Open \(collectionTitle)", symbol: "arrow.up.right.square") { [weak self] in self?.openCollection() }]
            if let remove = onRemove { items += [.init("", inline: true), .init("Remove from Page", symbol: "trash", destructive: true) { remove() }] }
        } else if menu === sortButton.menu { items = CollectionSupport.sortMenu(snap, view: current) }
        else if menu === filterButton.menu { items = CollectionSupport.filterMenu(snap, view: current) }
        else if menu === dateButton.menu {
            // Several date properties: which one places rows on the calendar (the view's own `dateKey`).
            let chosen = CollectionQuery.calendarDate(current, schema: snap.schema)?.key
            let view = current
            items = snap.schema.filter { $0.type == .date }.map { def in
                .init(def.name, symbol: "calendar", checked: def.key == chosen) {
                    var v = view
                    v.dateKey = def.key
                    CollectionSupport.save(v, in: snap)
                }
            }
        }
        else if menu === table.headerView?.menu {
            let c = table.headerView.map { $0.column(at: $0.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) } ?? -1
            if c > 0, c < table.tableColumns.count, let def = columns.first(where: { $0.key == table.tableColumns[c].identifier.rawValue }) {
                items = CollectionSupport.propertyMenu(def, snap: snap, view: current) { [weak self] title, value, done in
                    self?.ask(title: title, value: value, done: done)
                }
            }
            items += [CollectionSupport.MenuItem("", inline: true)] + CollectionSupport.addPropertyMenu(snap) { [weak self] type, done in
                self?.ask(title: "New \(type.title) Property", value: type.title, done: done)
            }.map { var m = $0; m.title = "Add \($0.title) Property"; return m }
        }
        let built = CollectionSupport.nsMenu(items)
        let keepTitle = (menu === sortButton.menu || menu === filterButton.menu || menu === dateButton.menu) ? menu.items.first : nil
        menu.removeAllItems()
        if let keepTitle { menu.addItem(keepTitle) }       // a pull-down's first item is its title
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    // MARK: - Table and list

    public func numberOfRows(in tableView: NSTableView) -> Int { shownRows }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !configuring, tableView === table, let snap, let d = tableView.sortDescriptors.first, let key = d.key else { return }
        var v = current
        v.sort = .init(key: key, descending: !d.ascending)
        CollectionSupport.save(v, in: snap)
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < rows.count else { return nil }
        let r = rows[row]
        if tableView === list { return listCell(r) }
        guard let key = tableColumn?.identifier.rawValue else { return nil }
        let padding = (theme.bodySize * 0.45).rounded()
        if key == "title" {
            let cell = reuse(tableView, "title") { TitleCell() }
            // The names start on the rules' leading edge (and the block's title's).
            cell.configure(r, theme: theme, padding: padding, leading: 0)
            cell.button.target = self
            cell.button.action = #selector(openRow(_:))
            return cell
        }
        guard let def = columns.first(where: { $0.key == key }) else { return nil }
        let value = r.value(def)
        // One reuse pool per type: a cell never swaps its control while scrolling.
        let cell = reuse(tableView, "value." + def.type.rawValue) { ValueCell() }
        cell.configure(def: def, value: value, row: r.id, theme: theme, padding: padding, owner: self)
        return cell
    }

    private func reuse<T: NSView>(_ tableView: NSTableView, _ id: String, make: () -> T) -> T {
        if let v = tableView.makeView(withIdentifier: .init(id), owner: self) as? T { return v }
        let v = make()
        v.identifier = .init(id)
        return v
    }

    private func listCell(_ r: CollectionRow) -> NSView {
        let cell = reuse(list, "row") { ListCell() }
        let meta = columns.prefix(3).compactMap { def -> String? in
            let t = CollectionSupport.text(r.value(def))
            return t.isEmpty ? nil : (def.type == .checkbox ? def.name : t)
        }
        cell.configure(r, meta: meta.joined(separator: ", "))
        return cell
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { tableView === list }

    // Value edits from cells.

    func set(_ value: PropValue?, row: String, key: String) {
        CollectionSupport.setValue(value, row: row, key: key)
    }

    func addOption(_ option: String, key: String) {
        guard let snap else { return }
        CollectionSupport.addOption(option, to: key, in: snap)
    }

    func askOption(_ done: @escaping (String) -> Void) { ask(title: "New Option", value: "", done: done) }

    fileprivate func def(_ key: String) -> PropDef? { columns.first { $0.key == key } }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let tag = field.identifier?.rawValue.split(separator: "\t"), tag.count == 2,
              let def = def(String(tag[1])) else { return }
        let rowId = String(tag[0])
        let text = PageText.nfc(field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        let old = rows.first { $0.id == rowId }?.value(def)
        var new: PropValue?
        switch def.type {
        case .number:
            new = text.isEmpty ? nil : PropValue(type: .text, value: .string(text)).number.map { .number($0) }
            if new == nil, !text.isEmpty { field.stringValue = old?.display ?? ""; return }     // not a number: keep the old value
        case .multiSelect:
            let tokens = (field as? NSTokenField)?.objectValue as? [String] ?? text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let clean = tokens.map { PageText.nfc($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            new = clean.isEmpty ? nil : .multi(clean)
            for t in clean where !def.options.contains(t) { addOption(t, key: def.key) }
        default:
            new = text.isEmpty ? nil : PropValue(type: def.type, value: .string(text))
        }
        if new != old { set(new, row: rowId, key: def.key) }
    }

    public func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String, indexOfToken tokenIndex: Int,
                           indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        guard let tag = tokenField.identifier?.rawValue.split(separator: "\t"), tag.count == 2, let def = def(String(tag[1])) else { return nil }
        return def.options.filter { $0.localizedCaseInsensitiveContains(substring) }
    }

    // MARK: - Gallery

    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { shownRows }

    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GalleryCard.id, for: indexPath)
        if let card = item as? GalleryCard, indexPath.item < rows.count {
            let r = rows[indexPath.item]
            let meta = columns.prefix(2).compactMap { def -> String? in
                let t = CollectionSupport.text(r.value(def))
                return t.isEmpty ? nil : t
            }.joined(separator: ", ")
            card.configure(r, meta: meta)
        }
        return item
    }

    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        collectionView.deselectItems(at: indexPaths)
        guard let i = indexPaths.first?.item, i < rows.count else { return }
        onOpen?(rows[i].id)
    }

    @objc private func thumbnailLoaded(_ note: Notification) {
        guard current.kind == .gallery, let src = note.userInfo?["src"] as? String else { return }
        let paths = rows.prefix(shownRows).enumerated().filter { $0.element.firstImage == src }.map { IndexPath(item: $0.offset, section: 0) }
        if !paths.isEmpty { gallery.reloadItems(at: Set(paths)) }
    }
}

// MARK: - Pieces

/// Who a value cell writes through: the collection pane or a page's properties grid.
@MainActor
protocol ValueCellOwner: AnyObject, NSTextFieldDelegate, NSTokenFieldDelegate {
    func set(_ value: PropValue?, row: String, key: String)
    func addOption(_ option: String, key: String)
    func askOption(_ done: @escaping (String) -> Void)
}

extension MacCollectionPane: @MainActor ValueCellOwner {}

/// A toolbar pull-down (Sort, Filter, Date) whose click area is the whole
/// bar height and a little either side of its label, not just the glyphs:
/// the gaps between the bar's items take the click of the item they belong to.
final class BarPopUpButton: NSPopUpButton {
    static let padding: CGFloat = 6
    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 2 * Self.padding, height: max(s.height, 24))
    }
    override func draw(_ dirtyRect: NSRect) {
        // The label stays where a tight button would draw it.
        cell?.draw(withFrame: bounds.insetBy(dx: Self.padding, dy: 0), in: self)
    }
}

extension MacCollectionPane {
    /// `-BitShow cursors`: probes over this pane's parts (`report(name, view, point in view)`).
    @_spi(Checks) public func probeCursors(_ report: (String, NSView, NSPoint) -> Void) {
        func mid(_ v: NSView) -> NSPoint { NSPoint(x: v.bounds.midX, y: v.bounds.midY) }
        report("bar", bar, NSPoint(x: bar.bounds.midX, y: 4))
        for (name, v) in [("title", titleLabel as NSView), ("switcher", switcher), ("sort", sortButton), ("filter", filterButton), ("new", newButton)]
            where !v.isHidden && v.window != nil { report(name, v, mid(v)) }
        if !tableScroll.isHidden, table.numberOfRows > 0 {
            let r0 = table.rect(ofRow: 0)
            report("table.rowTitle", table, NSPoint(x: 16, y: r0.midY))
            if table.numberOfColumns > 2 { report("table.value", table, NSPoint(x: table.rect(ofColumn: 2).minX + 12, y: r0.midY)) }
        }
        if !listScroll.isHidden, list.numberOfRows > 0 { let r = list.rect(ofRow: 0); report("list.row", list, NSPoint(x: r.maxX - 40, y: r.midY)) }
        if !galleryScroll.isHidden, let item = gallery.item(at: IndexPath(item: 0, section: 0)) { report("gallery.card", item.view, NSPoint(x: 8, y: 8)) }
        if !calendarGrid.isHidden { report("calendar", calendarGrid, NSPoint(x: calendarGrid.bounds.midX, y: calendarGrid.bounds.midY)) }
        if !more.isHidden { report("more", more, mid(more)) }
    }

    @_spi(Checks) public struct HitProbe {
        @_spi(Checks) public let name: String
        @_spi(Checks) public let view: NSView
        @_spi(Checks) public let point: NSPoint
        @_spi(Checks) public var clicks = 1
    }

    /// `-BitShow hits`: the places that should take a click, and where.
    @_spi(Checks) public func hitProbes() -> [HitProbe] {
        var out: [HitProbe] = []
        layoutSubtreeIfNeeded()
        if !titleLabel.isHidden {
            out.append(HitProbe(name: "title", view: titleLabel, point: NSPoint(x: titleLabel.bounds.maxX - 2, y: titleLabel.bounds.midY)))
        }
        if !tableScroll.isHidden, table.numberOfRows > 0 {
            let r = table.rect(ofRow: 0), c = table.rect(ofColumn: 0)
            out.append(HitProbe(name: "table.title(text)", view: table, point: NSPoint(x: c.minX + 30, y: r.midY)))
            out.append(HitProbe(name: "table.title(after text)", view: table, point: NSPoint(x: c.maxX - 6, y: r.midY)))
        }
        if !listScroll.isHidden, list.numberOfRows > 0 {
            let r = list.rect(ofRow: 0)
            out.append(HitProbe(name: "list.row(title)", view: list, point: NSPoint(x: r.minX + 60, y: r.midY - 6)))
            out.append(HitProbe(name: "list.row(right edge)", view: list, point: NSPoint(x: r.maxX - 4, y: r.midY)))
        }
        if !galleryScroll.isHidden, let item = gallery.item(at: IndexPath(item: 0, section: 0)) {
            let b = item.view.bounds
            out.append(HitProbe(name: "gallery.card(image)", view: item.view, point: NSPoint(x: b.midX, y: b.maxY - 30)))
            out.append(HitProbe(name: "gallery.card(empty corner)", view: item.view, point: NSPoint(x: b.maxX - 4, y: 4)))
        }
        if !calendarGrid.isHidden {
            let grid = calendarGrid
            if let day = grid.byDay.keys.sorted().first(where: { grid.grid.cells.contains($0) }), let i = grid.index(of: day) {
                let chip = grid.chipRect(grid.cellRect(i), 0)
                out.append(HitProbe(name: "calendar.chip(\(day))", view: grid, point: NSPoint(x: chip.midX, y: chip.midY)))
            }
            if let empty = grid.days.firstIndex(where: { $0.inMonth && grid.byDay[$0.iso] == nil }) {
                let r = grid.cellRect(empty)
                out.append(HitProbe(name: "calendar.day(double-click \(grid.days[empty].iso))", view: grid,
                                    point: NSPoint(x: r.midX, y: r.maxY - 6), clicks: 2))
            }
        }
        if !more.isHidden { out.append(HitProbe(name: "more", view: more, point: NSPoint(x: more.bounds.maxX - 3, y: more.bounds.midY))) }
        return out
    }

    /// Runs `body` with opens and new rows recorded instead of done.
    @_spi(Checks) public func recording(_ body: () async -> Void) async -> [String] {
        var log: [String] = []
        let open = onOpen, new = calendarGrid.onNew
        onOpen = { log.append("open \($0 == self.collectionId ? "collection" : "row \($0.prefix(6))")") }
        calendarGrid.onNew = { log.append("new row dated \($0)") }
        await body()
        onOpen = open
        calendarGrid.onNew = new
        return log
    }
}

/// Value cells take the first click (like the M3 table).
private final class PaneTableView: NSTableView {
    weak var owner: MacCollectionPane?
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if responder is NSTextField || responder is NSControl { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// The title: a link-style button with the page's icon; a click opens the page.
private final class TitleCell: NSTableCellView {
    let button = LinkButton()
    private var padding: CGFloat = 8

    init() {
        super.init(frame: .zero)
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.alignment = .left
        button.lineBreakMode = .byTruncatingTail
        button.imageHugsTitle = true
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var leading: CGFloat = 8

    func configure(_ r: CollectionRow, theme: EditorTheme, padding: CGFloat, leading: CGFloat) {
        self.padding = padding
        self.leading = leading
        button.identifier = .init(r.id)
        let font = BitFonts.font(theme.font, size: theme.tableFontSize, weight: .medium)
        button.attributedTitle = NSAttributedString(string: r.displayTitle, attributes: [
            .font: font, .foregroundColor: r.title.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.quaternaryLabelColor,
        ])
        button.image = NSImage(systemSymbolName: r.icon ?? "doc.text", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: theme.tableFontSize - 2, weight: .regular))
        button.contentTintColor = r.iconColor.flatMap(NSColor.bitIcon) ?? .tertiaryLabelColor
        button.setAccessibilityLabel("Open \(r.displayTitle)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The whole cell opens the row, not only the title's glyphs (PLAN §20.6).
        button.frame = CGRect(x: leading, y: 0, width: max(10, bounds.width - leading - padding + 2), height: bounds.height)
    }
}

/// A property cell: the stock control for the type, borderless.
final class ValueCell: NSTableCellView {
    private var control: NSView?
    private var padding: CGFloat = 8
    private var kind: PropType?
    private weak var owner: (any ValueCellOwner)?
    private var rowId = ""
    private var def: PropDef?
    private var value: PropValue?
    private var popupOptions: [String]?

    func configure(def: PropDef, value: PropValue?, row: String, theme: EditorTheme, padding: CGFloat, owner: any ValueCellOwner, fontSize: CGFloat? = nil, numbersRight: Bool = true) {
        self.padding = padding
        self.owner = owner
        self.rowId = row
        self.def = def
        self.value = value
        let font = BitFonts.font(theme.font, size: fontSize ?? theme.tableFontSize)
        if kind != def.type || control == nil {
            control?.removeFromSuperview()
            control = make(def.type)
            addSubview(control!)
            kind = def.type
        }
        let tag = NSUserInterfaceItemIdentifier("\(row)\t\(def.key)")
        switch control {
        case let field as NSTokenField:
            field.identifier = tag
            field.font = font
            field.objectValue = value?.strings ?? []
            field.delegate = owner
        case let field as NSTextField:
            field.identifier = tag
            field.font = font
            field.stringValue = value?.display ?? ""
            field.alignment = def.type == .number && numbersRight ? .right : .natural
            field.textColor = def.type == .url ? .linkColor : .labelColor
            field.delegate = owner
        case let popup as NSPopUpButton:
            // The menu is rebuilt only when the options change (it was most of a row's cost while scrolling).
            var options = def.options
            if let v = value?.display, !v.isEmpty, !options.contains(v) { options.append(v) }
            if popupOptions != options || popup.font != font {
                popupOptions = options
                popup.font = font
                popup.removeAllItems()
                popup.addItem(withTitle: "—")
                popup.lastItem?.representedObject = ""
                for o in options { popup.addItem(withTitle: o); popup.lastItem?.representedObject = o }
                popup.menu?.addItem(.separator())
                popup.addItem(withTitle: "New Option…")
                popup.lastItem?.representedObject = nil
            }
            popup.selectItem(withTitle: value?.display.isEmpty == false ? value!.display : "—")
        case let box as NSButton where def.type == .checkbox:
            box.state = value?.bool == true ? .on : .off
        case let button as NSButton:
            button.font = font
            button.title = value?.display.isEmpty == false ? value!.display : "—"
            button.contentTintColor = value?.isEmpty == false ? .labelColor : .tertiaryLabelColor
        default: break
        }
        control?.setAccessibilityLabel(def.name)
        needsLayout = true
    }

    private func make(_ type: PropType) -> NSView {
        switch type {
        case .checkbox:
            let b = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
            return b
        case .select:
            let p = NSPopUpButton(frame: .zero, pullsDown: false)
            p.isBordered = false
            p.target = self
            p.action = #selector(picked(_:))
            (p.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            return p
        case .date:
            let b = NSButton(title: "—", target: self, action: #selector(pickDate(_:)))
            b.isBordered = false
            b.alignment = .left
            return b
        case .multiSelect:
            let f = NSTokenField()
            f.isBordered = false
            f.drawsBackground = false
            f.focusRingType = .none
            f.tokenStyle = .squared
            f.cell?.wraps = false
            f.cell?.isScrollable = true
            return f
        default:
            let f = NSTextField()
            f.isBordered = false
            f.drawsBackground = false
            f.isEditable = true
            f.focusRingType = .none
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
            f.cell?.isScrollable = true
            f.placeholderString = ""
            return f
        }
    }

    override func layout() {
        super.layout()
        guard let control else { return }
        let h = min(bounds.height, (control as? NSControl)?.intrinsicContentSize.height ?? 20)
        var x = padding - 2, w = bounds.width - 2 * padding + 4
        if kind == .checkbox { let s = control.fittingSize; x = padding; w = s.width }
        control.frame = CGRect(x: x, y: ((bounds.height - h) / 2).rounded(), width: max(10, w), height: h)
    }

    @objc private func toggled(_ sender: NSButton) {
        guard let def else { return }
        owner?.set(sender.state == .on ? .checkbox(true) : nil, row: rowId, key: def.key)
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        guard let def, let item = sender.selectedItem else { return }
        guard let option = item.representedObject as? String else {
            // New Option…
            let row = rowId
            owner?.askOption { [weak owner] name in
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                owner?.addOption(n, key: def.key)
                owner?.set(.select(n), row: row, key: def.key)
            }
            return
        }
        owner?.set(option.isEmpty ? nil : .select(option), row: rowId, key: def.key)
    }

    @objc private func pickDate(_ sender: NSButton) {
        guard let def else { return }
        let picker = DatePickerController(iso: value?.string) { [weak self] iso in
            guard let self else { return }
            self.owner?.set(iso.map { .date($0) }, row: self.rowId, key: def.key)
        }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = picker
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }
}

/// A stock graphical date picker with Clear; ISO dates in, ISO dates out.
final class DatePickerController: NSViewController {
    private let iso: String?
    private let done: (String?) -> Void
    private let picker = NSDatePicker()

    init(iso: String?, done: @escaping (String?) -> Void) {
        self.iso = iso
        self.done = done
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    override func loadView() {
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBordered = false
        picker.drawsBackground = false
        picker.dateValue = iso.flatMap(Self.formatter.date(from:)) ?? Date()
        picker.target = self
        picker.action = #selector(changed)
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearDate))
        clear.controlSize = .small
        let today = NSButton(title: "Today", target: self, action: #selector(setToday))
        today.controlSize = .small
        let buttons = NSStackView(views: [clear, NSView(), today])
        let stack = NSStackView(views: [picker, buttons])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        buttons.widthAnchor.constraint(equalTo: picker.widthAnchor).isActive = true
        view = stack
    }

    @objc private func changed() { done(Self.formatter.string(from: picker.dateValue)) }
    @objc private func setToday() { picker.dateValue = Date(); changed() }
    @objc private func clearDate() {
        done(nil)
        view.window?.performClose(nil)
        presentingViewController?.dismiss(self)
    }
}

private final class ListCell: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        date.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        date.textColor = .tertiaryLabelColor
        for v in [icon, title, meta, date] { addSubview(v) }
        textField = title
        imageView = icon
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func configure(_ r: CollectionRow, meta text: String) {
        icon.image = NSImage(systemSymbolName: r.icon ?? "doc.text", accessibilityDescription: nil)
        icon.contentTintColor = r.iconColor.flatMap(NSColor.bitIcon) ?? .secondaryLabelColor
        title.stringValue = r.displayTitle
        title.textColor = r.title.isEmpty ? .tertiaryLabelColor : .labelColor
        meta.stringValue = text.isEmpty ? r.preview : text
        date.stringValue = r.updatedAt.formatted(date: .abbreviated, time: .omitted)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        icon.frame = CGRect(x: 6, y: (h - 18) / 2, width: 18, height: 18)
        let dw = date.fittingSize.width
        date.frame = CGRect(x: bounds.width - dw - 8, y: (h - 16) / 2, width: dw, height: 16)
        let textW = bounds.width - 34 - dw - 16
        title.frame = CGRect(x: 32, y: h / 2 - 17, width: textW, height: 17)
        meta.frame = CGRect(x: 32, y: h / 2 + 1, width: textW, height: 15)
        if meta.stringValue.isEmpty { title.frame.origin.y = (h - 17) / 2 }
    }
}

/// A gallery card: the first image (cropped) or the first lines, the title, two properties.
final class GalleryCard: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("card")
    /// A plain layer, aspect-filled (NSImageView aspect-fits and insets).
    private let image = NSView()
    private let skeleton = SkeletonView()
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let titleField = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private var src: String?
    /// The image whose skeleton is showing: when it arrives, it fades in once.
    private var waitingFor: String?

    override func loadView() {
        let box = CardView()
        image.wantsLayer = true
        image.layer?.contentsGravity = .resizeAspectFill
        image.layer?.masksToBounds = true
        preview.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        preview.textColor = .secondaryLabelColor
        preview.maximumNumberOfLines = 5
        titleField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        for v in [skeleton, image, preview, titleField, meta] { box.addSubview(v) }
        box.layoutHandler = { [weak self] b in self?.layoutCard(b) }
        view = box
    }

    func configure(_ r: CollectionRow, meta text: String) {
        titleField.stringValue = r.displayTitle
        meta.stringValue = text
        src = r.firstImage
        preview.stringValue = r.preview
        skeleton.isHidden = true
        if let src = r.firstImage {
            let max = MacCollectionPane.card.width * 2
            if let cg = Attachments.cachedImage(src, maxPixel: max) {
                image.layer?.contents = cg
                if waitingFor == src, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    // Over the skeleton, once, without moving anything.
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = 0
                    fade.toValue = 1
                    fade.duration = Attachments.fadeDuration
                    image.layer?.add(fade, forKey: "fade")
                    skeleton.isHidden = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + Attachments.fadeDuration) { [weak self] in
                        if self?.waitingFor == nil { self?.skeleton.isHidden = true }
                    }
                }
                waitingFor = nil
            } else {
                image.layer?.contents = nil
                skeleton.isHidden = false
                waitingFor = src
                _ = Attachments.describe(src)          // a blob another device added starts downloading
                Attachments.request(src, maxPixel: max)
            }
        } else {
            waitingFor = nil
        }
        image.isHidden = r.firstImage == nil
        preview.isHidden = r.firstImage != nil
        view.setAccessibilityLabel(r.displayTitle)
        view.needsLayout = true
    }

    private func layoutCard(_ b: NSView) {
        let w = b.bounds.width
        let top: CGFloat = 112
        image.frame = CGRect(x: 0, y: b.bounds.height - top, width: w, height: top)
        skeleton.frame = image.frame
        preview.frame = CGRect(x: 12, y: b.bounds.height - top + 4, width: w - 24, height: top - 12)
        titleField.frame = CGRect(x: 12, y: 30, width: w - 24, height: 18)
        meta.frame = CGRect(x: 12, y: 12, width: w - 24, height: 15)
    }

    override var isSelected: Bool { didSet { (view as? CardView)?.highlighted = isSelected } }
}

/// A photo still loading in a card: the skeleton (`Skeleton`), static.
final class SkeletonView: NSView {
    var radius: CGFloat = 0
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Skeleton.draw(in: bounds, radius: radius, fill: NSColor.quaternarySystemFill.cgColor,
                      glyph: NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor, in: ctx)
    }
}

private final class CardView: NSView {
    var layoutHandler: ((NSView) -> Void)?
    var highlighted = false { didSet { needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor
        layer?.borderColor = (highlighted ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
    }

    override func layout() {
        super.layout()
        layoutHandler?(self)
    }
}

extension NSColor {
    /// A page icon color by name (Q-P), nil for the default tint.
    static func bitIcon(_ name: String) -> NSColor? {
        switch IconColor(rawValue: name) {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .cyan: .systemCyan
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        case .gray: .systemGray
        case nil: nil
        }
    }
}
#endif
