#if os(macOS)
import AppKit
import BitKit

/// A collection's rows on the Mac: a quiet toolbar (the named
/// views' switcher with its menu; Group, Sort as stock pull-downs;
/// Filter, a stock `NSPredicateEditor` in a popover; New), then one of
///
/// - **Table:** a stock `NSTableView` in the in-text table look (booktabs rules,
///   semibold header, header click sorts, columns resize). One row per child
///   page; a click on its title opens it; every other cell edits its value in
///   place with the stock control for its type. The header's menu renames,
///   retypes, edits options, hides or deletes a property; a hover + adds one.
/// - **List:** a stock source-style list (icon, title, up to three properties, the edit date).
/// - **Gallery:** an `NSCollectionView` of cards: the page's first image
///   (the blob thumbnails) or its first lines.
/// - **Calendar:** a drawn month grid (`CalendarGridView`) by a date property,
///   with the month's name and back / Today / forward in the toolbar.
///
/// Grouped, the table, list and gallery show a header per group (its
/// name, row count, fold and New); folds are per device.
///
/// The same view shows a whole collection page (under its text) and a
/// ` ```bit-view ``` ` block inside any page (`embedded`, a fixed view, a
/// capped number of rows).
public final class MacCollectionPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSCollectionViewDataSource,
                                      NSCollectionViewDelegate, NSMenuDelegate {

    public let collectionId: String
    public var onOpen: ((String) -> Void)?
    /// The app's Open in New Window, for every pane (rows' right-click menu).
    nonisolated(unsafe) public static var openInNewWindow: ((String) -> Void)?
    /// A row's page link went to the pasteboard (its menu's Copy Page Link): the app says so, in the pane's window.
    nonisolated(unsafe) public static var didCopyLink: ((NSWindow?) -> Void)?
    /// The app's Move to Trash (Edit ▸ Undo puts the row back), for every pane.
    nonisolated(unsafe) public static var trash: ((String) -> Void)?
    /// The rows or the view changed: the host lays out again (`fittingHeight`).
    public var onHeightChange: (() -> Void)?
    /// `bit-view` blocks: the view the block names, at most `maxRows` rows.
    public var fixedViewId: String? { didSet { if fixedViewId != oldValue { reload() } } }
    public var maxRows: Int? { didSet { if maxRows != oldValue { reload() } } }
    /// `bit-view` blocks: the switcher rewrites the block's `view=` (a view's id); Remove deletes the block.
    public var onChangeView: ((String) -> Void)?
    public var onRemove: (() -> Void)?
    public var theme: EditorTheme { didSet { if theme != oldValue { reload() } } }

    private(set) var snap: CollectionSnapshot?
    /// The snapshot's collection, for the value cells' writes.
    var context: CollectionContext?
    var rows: [CollectionRow] = []
    /// What the table and list show: rows, with a header per group when grouped.
    var items: [Item] = []
    /// The gallery's sections (one, untitled, when not grouped).
    var sections: [Section] = []
    var current = CollectionView(kind: .table)

    enum Item: Equatable {
        case header(CollectionGroup, folded: Bool)
        case row(CollectionRow)
        var row: CollectionRow? { if case .row(let r) = self { r } else { nil } }
    }

    struct Section: Equatable {
        var group: CollectionGroup?
        var folded: Bool
        var rows: [CollectionRow]
    }
    var columns: [PropDef] = [] { didSet { columnsByKey = Dictionary(columns.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) } }
    /// `columns` by key, for the cells (a lookup per cell while scrolling).
    var columnsByKey: [String: PropDef] = [:]
    private var observation: StoreObservation?

    let bar = NSStackView()
    let titleLabel = LinkButton()
    var collectionTitle = ""
    let switcher = NSSegmentedControl()
    /// The views the switcher shows (the rest are in `viewsButton`'s menu).
    var switcherViews: [String] = []
    var switcherFit: (key: String, width: CGFloat)?
    /// The views' menu: those that don't fit, New View, Rename, Duplicate, Delete, Move.
    let viewsButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let groupButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let sortButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let filterButton = NSButton()
    var filterPopover: NSPopover?
    /// The open filter editor (checks read it).
    public internal(set) weak var filterEditor: FilterEditorController?
    let newButton = NSButton()
    let more = LinkButton()
    let empty = NSTextField(labelWithString: "No pages yet")
    private var cursorTracker: OverlayCursorTracker?

    // The calendar.
    let calendarGrid = CalendarGridView()
    let monthLabel = NSTextField(labelWithString: "")
    /// Back / Today / forward, Calendar.app's momentary segmented control.
    let monthNav = NSSegmentedControl()
    static let calendarHeaderHeight: CGFloat = 34
    let dateButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let addDate = NSButton(title: "Add Date Property", target: nil, action: nil)
    /// The month shown; nil = this month.
    var month: MonthGrid?

    let tableScroll: NSScrollView = SidewaysScroller()
    let table = PaneTableView()
    let rules = RulesView()
    let addProperty = HoverButton(symbol: "plus", help: "Add Property")
    let listScroll = NSScrollView()
    let list = PaneTableView()
    let galleryScroll = GalleryScrollView()
    let gallery = NSCollectionView()
    /// Where the whole gallery sits in the pane. Its scroll view covers only the part of it on screen (`placeGallerySlice`).
    var galleryArea: CGRect = .zero
    var pageScrollObservers: [NSObjectProtocol] = []
    var configuring = false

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
        titleLabel.action = #selector(openCollection)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // A stock view switcher (Finder's): regular size, the system's widths and selection animation (your note).
        // One segment per named view: its kind's symbol and its name.
        switcher.trackingMode = .selectOne
        switcher.segmentStyle = .automatic
        switcher.target = self
        switcher.action = #selector(switchView(_:))
        switcher.setAccessibilityLabel("View")
        switcher.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        switcher.menu = NSMenu()
        switcher.menu?.delegate = self
        for (button, symbol, label) in [(sortButton, "arrow.up.arrow.down", "Sort"), (groupButton, "rectangle.3.group", "Group"),
                                        (dateButton, "calendar", "Date"), (viewsButton, "chevron.down", "Views")] {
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
        viewsButton.item(at: 0)?.title = ""
        viewsButton.toolTip = "Views"
        groupButton.toolTip = "Group rows by a property"
        // Filter: a stock predicate editor in a popover (Finder's smart folders).
        filterButton.isBordered = false
        filterButton.controlSize = .small
        filterButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        filterButton.image = NSImage(systemSymbolName: "line.3.horizontal.decrease", accessibilityDescription: "Filter")?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        filterButton.imagePosition = .imageLeading
        filterButton.title = "Filter"
        filterButton.contentTintColor = .secondaryLabelColor
        filterButton.target = self
        filterButton.action = #selector(showFilters(_:))
        filterButton.toolTip = Self.filterTip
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
        for v in [titleLabel, switcher, viewsButton, spacer, dateButton, groupButton, sortButton, filterButton, newButton] {
            bar.addArrangedSubview(v)
        }
        for v in [groupButton, sortButton, dateButton] { bar.setCustomSpacing(0, after: v) }
        bar.setCustomSpacing(2, after: switcher)
        bar.setCustomSpacing(12, after: filterButton)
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
        table.floatsGroupRows = false
        table.headerView = QuietHeaderView()
        table.headerView?.menu = NSMenu()
        table.headerView?.menu?.delegate = self
        table.setAccessibilityLabel("Collection table")
        table.menu = rowMenu()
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
        addSubview(addProperty)
    }

    private func buildList() {
        list.owner = self
        list.dataSource = self
        list.delegate = self
        // Plain, so a row's glyph sits on the column's edge (D-33); `ListRowView` draws the
        // hover and the selection with the inset style's rounded look.
        list.style = .plain
        list.intercellSpacing = .zero
        list.headerView = nil
        list.floatsGroupRows = false
        list.backgroundColor = .clear
        list.rowHeight = Self.listRowHeight
        list.addTableColumn(NSTableColumn(identifier: .init("list")))
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        // Anywhere on a row opens it (its labels, the space after them, the inset edges).
        list.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(listClicked(_:))))
        list.setAccessibilityLabel("Collection list")
        list.menu = rowMenu()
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
        gallery.register(GroupHeaderView.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader, withIdentifier: GroupHeaderView.galleryId)
        gallery.setAccessibilityLabel("Collection gallery")
        gallery.menu = rowMenu()
        galleryScroll.documentView = gallery
        galleryScroll.drawsBackground = false
        galleryScroll.hasVerticalScroller = false
        galleryScroll.verticalScrollElasticity = .none
        // Room for the cards' shadows (see `GalleryScrollView.bleed`): the scroll view reaches
        // past the cards on every side, and its content is inset by as much, so the cards stay
        // where they were, on the text column.
        galleryScroll.automaticallyAdjustsContentInsets = false
        let bleed = GalleryScrollView.bleed
        galleryScroll.contentInsets = NSEdgeInsets(top: bleed, left: bleed, bottom: bleed, right: bleed)
        addSubview(galleryScroll)
        NotificationCenter.default.addObserver(self, selector: #selector(thumbnailLoaded(_:)), name: Attachments.didLoad, object: nil)
    }

    // MARK: - Data

    private func apply(_ new: CollectionSnapshot?) {
        // The same collection page (schema, views, title) with other rows: maybe only some rows' values.
        let samePage = snap != nil && snap?.page == new?.page && snap?.hasTemplate == new?.hasTemplate
        snap = new
        context = new?.context
        reload(rowsOnly: samePage)
    }

    /// Shows the snapshot. With `rowsOnly` (a change to the rows of the same collection page), and
    /// when the same rows are shown in the same places, only the rows whose values changed are
    /// made again: a full reload rebuilds every row on screen, about 85 ms of layout for a table,
    /// after every cell edit and every change that syncs in.
    func reload(rowsOnly: Bool = false) {
        guard let snap else {
            rows = []
            needsLayout = true
            return
        }
        let before = (items: items, sections: sections, columns: columns, view: current, shown: shownRowCount, all: rows.count)
        current = fixedViewId != nil ? CollectionView.resolve(fixedViewId, in: snap.views) : CollectionSupport.currentView(snap.context)
        rows = CollectionSupport.rows(snap, view: current)
        columns = current.columns(snap.schema)
        buildItems(snap)
        collectionTitle = snap.page.displayTitle
        titleLabel.title = collectionTitle
        titleLabel.toolTip = "Open \(collectionTitle)"
        titleLabel.isHidden = fixedViewId == nil
        configureCalendar(snap)
        configureSwitcher(snap, width: switcherFit?.width ?? bounds.width)
        filterButton.title = CollectionSupport.filterTitle(current)
        filterButton.contentTintColor = current.filters.isEmpty ? .secondaryLabelColor : .controlAccentColor
        sortButton.contentTintColor = current.sort == nil ? .secondaryLabelColor : .controlAccentColor
        let groupDef = CollectionQuery.groupDef(current, schema: snap.schema)
        groupButton.item(at: 0)?.title = groupDef?.name ?? "Group"
        groupButton.contentTintColor = groupDef == nil ? .secondaryLabelColor : .controlAccentColor
        groupButton.isHidden = current.kind == .calendar || !snap.schema.contains(where: CollectionQuery.canGroup(by:))
        configuring = true
        configureColumns()
        configuring = false
        if rowsOnly, before.columns == columns, before.view == current, before.shown == shownRowCount, before.all == rows.count,
           let changed = Self.changedRows(from: before.items, to: items), let paths = Self.changedCards(from: before.sections, to: sections) {
            if !changed.isEmpty {
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
                list.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<list.numberOfColumns))
            }
            if !paths.isEmpty { gallery.reloadItems(at: paths) }
            // Nothing moved and nothing changed height: the bar, the count and the layout are as they were.
            return
        }
        table.reloadData()
        list.reloadData()
        gallery.reloadData()
        let hidden = shownRowCount < rows.count
        more.isHidden = !hidden
        more.title = hidden ? "\(rows.count - shownRowCount) more in \(collectionTitle) →" : ""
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

    /// The rows whose values differ, when `new` shows the same rows and headers in the same
    /// places as `old`; nil when anything was added, removed, moved, regrouped or folded.
    static func changedRows(from old: [Item], to new: [Item]) -> IndexSet? {
        guard old.count == new.count else { return nil }
        var changed = IndexSet()
        for (i, (a, b)) in zip(old, new).enumerated() {
            switch (a, b) {
            case (.row(let x), .row(let y)):
                guard x.id == y.id else { return nil }
                if x != y { changed.insert(i) }
            case (.header(let g, let f), .header(let h, let k)):
                // A header shows its group's name and count.
                guard g.id == h.id, f == k, g.title == h.title, g.rows.count == h.rows.count else { return nil }
            default: return nil
            }
        }
        return changed
    }

    /// The same for the gallery's sections: the cards whose rows differ, nil when the shape does.
    static func changedCards(from old: [Section], to new: [Section]) -> Set<IndexPath>? {
        guard old.count == new.count else { return nil }
        var changed = Set<IndexPath>()
        for (s, (a, b)) in zip(old, new).enumerated() {
            guard a.group?.id == b.group?.id, a.folded == b.folded, a.group?.title == b.group?.title,
                  a.group?.rows.count == b.group?.rows.count, a.rows.count == b.rows.count else { return nil }
            for (i, (x, y)) in zip(a.rows, b.rows).enumerated() {
                guard x.id == y.id else { return nil }
                if x != y { changed.insert(IndexPath(item: i, section: s)) }
            }
        }
        return changed
    }

    /// Table and list rows shown (headers included); a block shows at most `maxRows` pages.
    var shownRows: Int { items.count }
    /// Pages shown (not headers).
    var shownRowCount: Int {
        current.kind == .calendar ? rows.count : current.kind == .gallery ? sections.reduce(0) { $0 + $1.rows.count } : items.filter { $0.row != nil }.count
    }

    /// Items and sections for the view: grouped with headers (folded groups
    /// show only their header), capped at `maxRows` pages for a block.
    private func buildItems(_ snap: CollectionSnapshot) {
        let cap = maxRows ?? .max
        var left = cap
        func take(_ rows: [CollectionRow]) -> [CollectionRow] {
            let n = max(0, min(left, rows.count))
            left -= n
            return Array(rows.prefix(n))
        }
        guard let groups = CollectionQuery.groups(current, schema: snap.schema, rows: rows) else {
            let shown = take(rows)
            items = shown.map(Item.row)
            sections = [Section(group: nil, folded: false, rows: shown)]
            return
        }
        let folded = CollectionSupport.foldedGroups(current, in: collectionId)
        items = []
        sections = []
        for g in groups where left > 0 {
            let isFolded = folded.contains(g.id)
            let shown = isFolded ? [] : take(g.rows)
            items.append(.header(g, folded: isFolded))
            items += shown.map(Item.row)
            sections.append(Section(group: g, folded: isFolded, rows: shown))
        }
    }

    /// One segment per view that fits in `width` (the current one always
    /// among them); the others are in the views menu.
    func configureSwitcher(_ snap: CollectionSnapshot, width: CGFloat) {
        let views = snap.views
        let key = views.map { "\($0.id)\u{0}\($0.title)\u{0}\($0.kind.rawValue)" }.joined(separator: "\u{1}") + "\u{2}" + current.id
        func show(_ shown: [CollectionView]) {
            switcher.segmentCount = shown.count
            for (i, v) in shown.enumerated() {
                switcher.setImage(NSImage(systemSymbolName: v.kind.symbol, accessibilityDescription: nil), forSegment: i)
                switcher.setLabel(v.title, forSegment: i)
                switcher.setToolTip("\(v.title) (\(v.kind.title))", forSegment: i)
                switcher.setWidth(0, forSegment: i)
            }
            switcherViews = shown.map(\.id)
        }
        // Room for the switcher: the bar less what else it holds (an estimate; the switcher shrinks last).
        let others: CGFloat = 330 + (titleLabel.isHidden ? 0 : min(200, titleLabel.intrinsicContentSize.width + 8))
        let budget = max(120, width - others)
        if switcherFit?.key == key, abs((switcherFit?.width ?? 0) - width) < 1, switcher.segmentCount == switcherViews.count {
            selectSegment()
            return
        }
        // How many fit, from the labels' widths (measuring the control per try cost ~10 ms on open).
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        func segmentWidth(_ v: CollectionView) -> CGFloat {
            ceil((v.title as NSString).size(withAttributes: [.font: font]).width) + 16 + 4 + 20
        }
        var n = views.count
        while n > 1, views.prefix(n).reduce(0, { $0 + segmentWidth($1) }) > budget { n -= 1 }
        var shown = Array(views.prefix(n))
        if !shown.contains(where: { $0.id == current.id }), let cur = views.first(where: { $0.id == current.id }) { shown[shown.count - 1] = cur }
        show(shown)
        switcherFit = (key, width)
        selectSegment()
        viewsButton.toolTip = views.count > switcherViews.count ? "\(views.count - switcherViews.count) more views" : "Views"
    }

    private func selectSegment() {
        // Only when it differs (a change from elsewhere): setting it again under its own click cut its animation short.
        let segment = switcherViews.firstIndex(of: current.id) ?? -1
        if switcher.selectedSegment != segment { switcher.selectedSegment = segment }
    }

    var isCalendar: Bool { current.kind == .calendar }

    func configureCalendar(_ snap: CollectionSnapshot) {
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
        calendarGrid.grid = shown
        calendarGrid.today = today
        calendarGrid.compact = fixedViewId != nil
        calendarGrid.byDay = CollectionQuery.byDay(current, schema: snap.schema, rows: snap.rows)
        monthLabel.stringValue = shown.title
        addDate.isHidden = def != nil
        if def == nil { monthLabel.isHidden = true; monthNav.isHidden = true }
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

    // MARK: - Menus (sort, filter, header)

    var rowMenus: [NSMenu] = []
    var menuRow: String?
}
#endif
