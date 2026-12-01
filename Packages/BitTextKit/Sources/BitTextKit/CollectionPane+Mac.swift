#if os(macOS)
import AppKit
import BitKit

/// A collection's rows on the Mac (M4, D9): a quiet toolbar (the named
/// views' switcher with its menu, M6-1; Group, Sort as stock pull-downs;
/// Filter, a stock `NSPredicateEditor` in a popover, M6-3; New), then one of
///
/// - **Table:** a stock `NSTableView` in the M3 table look (booktabs rules,
///   semibold header, header click sorts, columns resize). One row per child
///   page; a click on its title opens it; every other cell edits its value in
///   place with the stock control for its type. The header's menu renames,
///   retypes, edits options, hides or deletes a property; a hover + adds one.
/// - **List:** a stock source-style list (icon, title, up to three properties, the edit date).
/// - **Gallery:** an `NSCollectionView` of cards: the page's first image
///   (the M3 blob thumbnails) or its first lines.
/// - **Calendar:** a drawn month grid (`CalendarGridView`) by a date property,
///   with the month's name and back / Today / forward in the toolbar.
///
/// Grouped (M6-2), the table, list and gallery show a header per group (its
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
    private var context: CollectionContext?
    private var rows: [CollectionRow] = []
    /// What the table and list show: rows, with a header per group when grouped (M6-2).
    private var items: [Item] = []
    /// The gallery's sections (one, untitled, when not grouped).
    private var sections: [Section] = []
    private var current = CollectionView(kind: .table)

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
    private var columns: [PropDef] = [] { didSet { columnsByKey = Dictionary(columns.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) } }
    /// `columns` by key, for the cells (a lookup per cell while scrolling).
    private var columnsByKey: [String: PropDef] = [:]
    private var observation: StoreObservation?

    let bar = NSStackView()
    let titleLabel = LinkButton()
    private var collectionTitle = ""
    let switcher = NSSegmentedControl()
    /// The views the switcher shows (the rest are in `viewsButton`'s menu, M6-1).
    private var switcherViews: [String] = []
    private var switcherFit: (key: String, width: CGFloat)?
    /// The views' menu: those that don't fit, New View, Rename, Duplicate, Delete, Move.
    let viewsButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let groupButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let sortButton = BarPopUpButton(frame: .zero, pullsDown: true)
    let filterButton = NSButton()
    private var filterPopover: NSPopover?
    /// The open filter editor (checks read it).
    public private(set) weak var filterEditor: FilterEditorController?
    let newButton = NSButton()
    let more = LinkButton()
    private let empty = NSTextField(labelWithString: "No pages yet")
    private var cursorTracker: OverlayCursorTracker?

    // The calendar (2-3).
    let calendarGrid = CalendarGridView()
    private let monthLabel = NSTextField(labelWithString: "")
    /// Back / Today / forward, Calendar.app's momentary segmented control.
    private let monthNav = NSSegmentedControl()
    static let calendarHeaderHeight: CGFloat = 34
    private let dateButton = BarPopUpButton(frame: .zero, pullsDown: true)
    private let addDate = NSButton(title: "Add Date Property", target: nil, action: nil)
    /// The month shown; nil = this month.
    private var month: MonthGrid?

    let tableScroll: NSScrollView = SidewaysScroller()
    let table = PaneTableView()
    private let rules = RulesView()
    private let addProperty = HoverButton(symbol: "plus", help: "Add Property")
    let listScroll = NSScrollView()
    let list = PaneTableView()
    let galleryScroll = GalleryScrollView()
    let gallery = NSCollectionView()
    /// Where the whole gallery sits in the pane. Its scroll view covers only the part of it on screen (`placeGallerySlice`).
    private var galleryArea: CGRect = .zero
    private var pageScrollObservers: [NSObjectProtocol] = []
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
        titleLabel.action = #selector(openCollection)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // A stock view switcher (Finder's): regular size, the system's widths and selection animation (your note).
        // One segment per named view (M6-1): its kind's symbol and its name.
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
        // Filter: a stock predicate editor in a popover (Finder's smart folders, M6-3).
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
    private func reload(rowsOnly: Bool = false) {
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
    private var shownRows: Int { items.count }
    /// Pages shown (not headers).
    private var shownRowCount: Int {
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
    /// among them); the others are in the views menu (M6-1).
    private func configureSwitcher(_ snap: CollectionSnapshot, width: CGFloat) {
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

    // MARK: - Layout

    public func fittingHeight(width: CGFloat) -> CGFloat {
        var h = Self.barHeight + 6
        let n = shownRows
        switch current.kind {
        case .calendar:
            if !addDate.isHidden { return h + 64 }
            return h + Self.calendarHeaderHeight + CalendarGridView.height(compact: calendarGrid.compact) + 6
        case _ where rows.isEmpty: return h + 44
        // The table's top rule sits just under the bar (your note: the gap was far too tall).
        case .table: h += Self.tableGap - 6 + theme.tableRowHeight * CGFloat(n + 1) + theme.tableMargin + 1
        case .list: h += listHeight + 12
        case .gallery: h += galleryHeight(width) + 4
        }
        if shownRowCount < rows.count { h += 26 }
        return h.rounded(.up)
    }

    /// A group's header is a row's height: no per-row heights (that costs the 500-row open).
    static let listHeaderHeight: CGFloat = listRowHeight
    static let galleryHeaderHeight: CGFloat = 32

    private var listHeight: CGFloat {
        items.reduce(0) { h, item in h + (item.row == nil ? Self.listHeaderHeight : Self.listRowHeight) }
    }

    private func galleryHeight(_ width: CGFloat) -> CGFloat {
        let perRow = max(1, Int((width + 12) / (Self.card.width + 12)))
        let card = galleryCardHeight
        return sections.reduce(0) { h, s in
            h + (s.group == nil ? 0 : Self.galleryHeaderHeight) + CGFloat((s.rows.count + perRow - 1) / perRow) * (card + 12)
        }
    }

    /// Whether any card of the gallery has a line of properties under its title. When none
    /// has, the cards are that line shorter: a blank line kept for it put a title nearer to the
    /// next row's card than to its own.
    private var galleryShowsMeta: Bool {
        sections.contains { $0.rows.contains { !CollectionSupport.metaLine($0, columns: columns, max: 2, checkedAsName: false).isEmpty } }
    }
    private var galleryCardHeight: CGFloat { Self.card.height - (galleryShowsMeta ? 0 : GalleryCard.metaHeight) }

    public override func layout() {
        super.layout()
        let w = bounds.width
        if let snap, switcherFit.map({ abs($0.width - w) >= 1 }) ?? true { configureSwitcher(snap, width: w) }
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
            listScroll.frame = CGRect(x: -8, y: top, width: w + 16, height: listHeight + 8)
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
                let itemSize = CGSize(width: itemWidth, height: galleryCardHeight)
                if abs(flow.itemSize.width - itemWidth) > 0.5 || flow.itemSize.height != itemSize.height { flow.itemSize = itemSize }
                let header = sections.first?.group == nil ? NSSize.zero : NSSize(width: w, height: Self.galleryHeaderHeight)
                if flow.headerReferenceSize != header { flow.headerReferenceSize = header }
            }
            let height = galleryHeight(w)
            galleryArea = CGRect(x: 0, y: top, width: w, height: height)
            if gallery.frame.size != galleryArea.size { gallery.frame = CGRect(x: 0, y: 0, width: w, height: height) }
            placeGallerySlice()
            contentBottom = galleryArea.maxY
        }
        more.sizeToFit()
        more.frame.origin = CGPoint(x: 0, y: contentBottom + 2)
    }

    // MARK: - The gallery makes only the cards on screen

    /// The gallery's scroll view covers only the part of the gallery that is on screen (and
    /// as much again above and below), scrolled to that part; the page's own scroll view still
    /// does the scrolling. A collection view makes an item for everything its scroll view
    /// shows. Sized to the whole gallery, as it was, that was every card of the collection:
    /// 5,000 cards built and laid out to open the page (13 s), and walked on every scroll step.
    private func placeGallerySlice(scrolled: Bool = false) {
        guard current.kind == .gallery, !galleryScroll.isHidden, galleryArea.height > 0 else { return }
        let visible = visibleRect
        let reach = max(240, visible.height)
        if scrolled {
            // Still half a screen of cards past each edge of the screen: leave it, so most scroll steps do nothing here.
            let needed = galleryArea.intersection(visible.insetBy(dx: 0, dy: -reach / 2))
            let covered = galleryScroll.frame.insetBy(dx: GalleryScrollView.bleed, dy: GalleryScrollView.bleed)
            if needed.isNull || needed.height < 1 || covered.insetBy(dx: -1, dy: -1).contains(needed) { return }
        }
        var slice = galleryArea.intersection(visible.insetBy(dx: 0, dy: -reach))
        if slice.isNull || slice.height < 1 {
            // Nothing of it near the screen: a sliver at the nearer end, so the collection view keeps a place.
            let y = visible.maxY <= galleryArea.minY ? galleryArea.minY : max(galleryArea.minY, galleryArea.maxY - 1)
            slice = CGRect(x: galleryArea.minX, y: y, width: galleryArea.width, height: min(1, galleryArea.height))
        }
        slice.origin.x = galleryArea.minX
        slice.size.width = galleryArea.width
        // The scroll view is the slice and the shadows' room around it; its content insets put
        // the cards back where the slice is (the clip view's origin is that much before the cards').
        let bleed = GalleryScrollView.bleed
        let frame = slice.insetBy(dx: -bleed, dy: -bleed)
        if galleryScroll.frame != frame { galleryScroll.frame = frame }
        let origin = CGPoint(x: -bleed, y: slice.minY - galleryArea.minY - bleed)
        if galleryScroll.contentView.bounds.origin != origin {
            galleryScroll.contentView.scroll(to: origin)
            galleryScroll.reflectScrolledClipView(galleryScroll.contentView)
        }
    }

    /// The page scrolled or its window changed size: another part of the gallery is on screen.
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pageScrollObservers.forEach { NotificationCenter.default.removeObserver($0) }
        pageScrollObservers = []
        guard window != nil, let clip = enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            pageScrollObservers.append(NotificationCenter.default.addObserver(forName: name, object: clip, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeGallerySlice(scrolled: true) }
            })
        }
        placeGallerySlice()
    }

    // MARK: - Actions

    @objc private func switchView(_ sender: NSSegmentedControl) {
        guard sender.selectedSegment >= 0, sender.selectedSegment < switcherViews.count else { return }
        switchTo(switcherViews[sender.selectedSegment])
    }

    /// Shows a view (a segment, the views menu). A block in a page: its own text says which view it shows.
    private func switchTo(_ id: String) {
        guard let snap else { return }
        if fixedViewId != nil { onChangeView?(id); return }
        CollectionSupport.switchView(toId: id, in: snap.context)
        reload()
    }

    /// The bar's items and the switcher's segments, for checks (`-BitShow collectionbar`).
    public func barReport() -> [String] {
        var out = bar.arrangedSubviews.map { v in "\(type(of: v)) hidden=\(v.isHidden) frame=\(v.frame.integral)" }
        out.append("segments: " + (0..<switcher.segmentCount).map { switcher.label(forSegment: $0) ?? "?" }.joined(separator: " | ")
                   + " selected=\(switcher.selectedSegment) bar=\(bar.frame.integral)")
        out.append("items: " + items.map { if case .header(let g, let f) = $0 { "[\(g.title) \(g.rows.count)\(f ? " folded" : "")]" } else { "row" } }.joined(separator: " "))
        return out
    }

    /// Shows the view with this name (checks: `-BitShow filters:<view>`).
    public func showView(titled title: String) {
        if let v = snap?.views.first(where: { $0.title == title }) { switchTo(v.id) }
    }

    /// View ▸ Filter Rows…: the filter popover.
    public func showFilters() { showFilters(filterButton) }

    /// The app's View ▸ Collection View and Group By menus (M6-1, M6-2): the same items as the pane's own.
    public enum MenuKind { case views, group }

    public func fillMenu(_ menu: NSMenu, _ kind: MenuKind) {
        guard let snap else { return }
        var items: [CollectionSupport.MenuItem]
        switch kind {
        case .views:
            items = snap.views.map { v in .init(v.title, symbol: v.kind.symbol, checked: v.id == current.id) { [weak self] in self?.switchTo(v.id) } }
            items.append(.separator)
            items += viewsMenu(snap, overflow: false)
        case .group:
            items = current.kind == .calendar ? [] : CollectionSupport.groupMenu(snap.context, view: current)
        }
        let built = CollectionSupport.nsMenu(items)
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    /// Filter: the predicate editor in a popover under the button (M6-3).
    @objc private func showFilters(_ sender: NSButton) {
        guard let snap else { return }
        if let p = filterPopover, p.isShown { p.close(); return }
        let editor = FilterEditorController(context: snap.context, view: current)
        filterEditor = editor
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = editor
        filterPopover = popover
        // The button's tooltip would otherwise come up over the open popover; it's back once it closes.
        filterButton.toolTip = nil
        NotificationCenter.default.addObserver(self, selector: #selector(filterPopoverClosed(_:)), name: NSPopover.didCloseNotification, object: popover)
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    @objc private func filterPopoverClosed(_ note: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSPopover.didCloseNotification, object: note.object)
        filterButton.toolTip = Self.filterTip
    }

    static let filterTip = "Show only rows that match"

    /// A group's header: fold or unfold (per device).
    private func toggleFold(_ group: CollectionGroup) {
        let folded = CollectionSupport.foldedGroups(current, in: collectionId).contains(group.id)
        CollectionSupport.setFolded(!folded, group: group.id, view: current, in: collectionId)
        reload()
    }

    @objc private func newRow() {
        // In a calendar, New dates the row today (or the 1st of the month shown), so it lands on the grid.
        if isCalendar, let snap, CollectionQuery.calendarDate(current, schema: snap.schema) != nil {
            return newRow(dated: calendarGrid.grid.defaultDay(today: DailyNotes.today()))
        }
        newRow(dated: nil)
    }

    /// New, or a day in the calendar, or a group's +: a row with the active
    /// filters' values (so it stays visible), from a day that date, in a
    /// group its value; the row template (M6-4) fills the rest.
    private func newRow(dated iso: String?, group: CollectionGroup? = nil) {
        let id = collectionId
        guard let store = CollectionSupport.store else { return }
        let starting = snap.map { CollectionQuery.newRowProps(current, schema: $0.schema, dated: iso, group: group, day: CollectionSupport.day($0)) } ?? [:]
        Task { @MainActor [weak self] in
            do {
                let page = try await store.addRow(to: id, props: starting)
                self?.onOpen?(page.id)
            } catch { CollectionSupport.failed(error) }
        }
    }

    @objc private func openCollection() { onOpen?(collectionId) }

    @objc private func monthNavClicked(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: stepMonth(-1)
        case 2: stepMonth(1)
        default: month = nil; reloadCalendar()
        }
    }

    private func stepMonth(_ n: Int) {
        month = calendarGrid.grid.adding(months: n)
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
        CollectionSupport.addDateProperty(in: snap.context)
    }

    @objc private func listClicked(_ g: NSClickGestureRecognizer) {
        let r = list.row(at: g.location(in: list))
        guard r >= 0, r < items.count else { return }
        switch items[r] {
        case .row(let row): onOpen?(row.id)
        case .header(let group, _): toggleFold(group)
        }
    }

    @objc private func openRow(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpen?(id) }
    }

    @objc private func addPropertyMenu(_ sender: NSButton) {
        guard let snap else { return }
        let ctx = snap.context
        let menu = CollectionSupport.nsMenu(CollectionSupport.addPropertyMenu(ctx, ask: ask) + CollectionSupport.hiddenMenu(ctx, view: current))
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    /// Prompts as sheets on this pane's window (menus keep it weakly).
    private var ask: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, in: self?.window, done: done) }
    }

    // MARK: - Menus (sort, filter, header)

    // MARK: - Rows' right-click menu (the sidebar's, in the same order)

    private func rowMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        rowMenus.append(menu)
        return menu
    }
    private var rowMenus: [NSMenu] = []
    private var menuRow: String?

    /// The row under the right-click in whichever view shows.
    private func clickedRowId() -> String? {
        if current.kind == .gallery {
            let p = gallery.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            guard let path = gallery.indexPathForItem(at: p), path.section < sections.count, path.item < sections[path.section].rows.count else { return nil }
            return sections[path.section].rows[path.item].id
        }
        let i = current.kind == .list ? list.clickedRow : table.clickedRow
        return i >= 0 && i < items.count ? items[i].row?.id : nil
    }

    private func fillRowMenu(_ menu: NSMenu) {
        menuRow = clickedRowId()
        guard menuRow != nil else { return }
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        add("Open", #selector(menuOpenRow))
        if Self.openInNewWindow != nil { add("Open in New Window", #selector(menuOpenRowInNewWindow)) }
        menu.addItem(.separator())
        add("Copy Page Link", #selector(menuCopyRowLink))
        menu.addItem(.separator())
        add("Move to Trash", #selector(menuTrashRow))
    }

    @objc private func menuOpenRow() { if let id = menuRow { onOpen?(id) } }
    @objc private func menuOpenRowInNewWindow() { if let id = menuRow { Self.openInNewWindow?(id) } }

    @objc private func menuCopyRowLink() {
        guard let id = menuRow, let r = rows.first(where: { $0.id == id }) else { return }
        // (rows: every page the view shows, grouped or not)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(PageLink.markdown(id: id, title: r.displayTitle), forType: .string)
        Self.didCopyLink?(window)
    }

    @objc private func menuTrashRow() {
        guard let id = menuRow, let store = CollectionSupport.store else { return }
        if let trash = Self.trash { return trash(id) }
        Task { try? await store.trash(id) }
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        if rowMenus.contains(where: { $0 === menu }) {
            menu.removeAllItems()
            fillRowMenu(menu)
            return
        }
        guard let snap else { return }
        var items: [CollectionSupport.MenuItem] = []
        if menu === bar.menu {
            items = [.init("Open \(collectionTitle)", symbol: "arrow.up.right.square") { [weak self] in self?.openCollection() }, .separator]
            // The row template (M6-4): New starts a row from it.
            items += CollectionSupport.templateMenu(snap.context, hasTemplate: snap.hasTemplate) { [weak self] id in self?.onOpen?(id) }
            if let remove = onRemove { items += [.init("", inline: true), .init("Remove from Page", symbol: "trash", destructive: true) { remove() }] }
        } else if menu === sortButton.menu { items = CollectionSupport.sortMenu(snap.context, view: current) }
        else if menu === groupButton.menu { items = CollectionSupport.groupMenu(snap.context, view: current) }
        else if menu === viewsButton.menu || menu === switcher.menu { items = viewsMenu(snap, overflow: menu === viewsButton.menu) }
        else if menu === dateButton.menu {
            // Several date properties: which one places rows on the calendar (the view's own `dateKey`).
            let chosen = CollectionQuery.calendarDate(current, schema: snap.schema)?.key
            let view = current, ctx = snap.context
            items = snap.schema.filter { $0.type == .date }.map { def in
                .init(def.name, symbol: "calendar", checked: def.key == chosen) {
                    var v = view
                    v.dateKey = def.key
                    CollectionSupport.save(v, in: ctx)
                }
            }
        }
        else if menu === table.headerView?.menu {
            let c = table.headerView.map { $0.column(at: $0.convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)) } ?? -1
            if c > 0, c < table.tableColumns.count, let def = columns.first(where: { $0.key == table.tableColumns[c].identifier.rawValue }) {
                items = CollectionSupport.propertyMenu(def, in: snap.context, view: current, ask: ask)
            }
            items += [.separator] + CollectionSupport.addPropertyMenu(snap.context, ask: ask).map { var m = $0; m.title = "Add \($0.title) Property"; return m }
        }
        let built = CollectionSupport.nsMenu(items)
        let keepTitle = (menu === sortButton.menu || menu === groupButton.menu || menu === dateButton.menu || menu === viewsButton.menu) ? menu.items.first : nil
        menu.removeAllItems()
        if let keepTitle { menu.addItem(keepTitle) }       // a pull-down's first item is its title
        for item in built.items { built.removeItem(item); menu.addItem(item) }
    }

    /// The views' menu (M6-1): the views that don't fit in the switcher, then
    /// New View, and Rename, Duplicate, Delete and Move for the current one.
    private func viewsMenu(_ snap: CollectionSnapshot, overflow: Bool) -> [CollectionSupport.MenuItem] {
        let ctx = snap.context, view = current
        var items: [CollectionSupport.MenuItem] = []
        let hidden = snap.views.filter { !switcherViews.contains($0.id) }
        if overflow, !hidden.isEmpty {
            items += hidden.map { v in .init(v.title, symbol: v.kind.symbol, checked: v.id == view.id) { [weak self] in self?.switchTo(v.id) } }
            items.append(.separator)
        }
        let isBlock = fixedViewId != nil
        items.append(.init("New View", symbol: "plus", children: CollectionView.Kind.allCases.map { kind in
            .init(kind.title, symbol: kind.symbol) { [weak self] in
                let (views, new) = CollectionViews.adding(kind, to: ctx.views)
                CollectionSupport.saveViews(views, in: ctx)
                if isBlock { self?.onChangeView?(new.id) } else { CollectionSupport.setCurrentViewId(new.id, for: ctx.pageId) }
            }
        }))
        items += CollectionSupport.viewMenu(view, in: ctx, ask: ask)
        if let i = snap.views.firstIndex(where: { $0.id == view.id }), snap.views.count > 1 {
            items.append(.separator)
            items.append(.init("Move View Left", action: i > 0 ? { CollectionSupport.moveView(from: i, to: i - 1, in: ctx) } : nil))
            items.append(.init("Move View Right", action: i + 1 < snap.views.count ? { CollectionSupport.moveView(from: i, to: i + 1, in: ctx) } : nil))
        }
        return items
    }

    // MARK: - Table and list

    public func numberOfRows(in tableView: NSTableView) -> Int { shownRows }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if row < items.count, case .header = items[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard row < items.count, case .header = items[row] else {
            guard tableView === list else { return nil }
            return tableView.makeView(withIdentifier: ListRowView.id, owner: self) as? ListRowView ?? ListRowView()
        }
        return tableView.makeView(withIdentifier: PlainGroupRowView.id, owner: self) as? PlainGroupRowView ?? PlainGroupRowView()
    }

    private func headerCell(_ tableView: NSTableView, _ group: CollectionGroup, folded: Bool) -> NSView {
        let cell = reuse(tableView, "group") { GroupHeaderView() }
        cell.configure(group, folded: folded, font: tableView === table ? BitFonts.font(theme.font, size: theme.tableFontSize, weight: .semibold) : nil,
                       leading: tableView === table ? 0 : ListCell.leading, canAdd: true)
        cell.onFold = { [weak self] in self?.toggleFold(group) }
        cell.onNew = { [weak self] in self?.newRow(dated: nil, group: group) }
        return cell
    }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !configuring, tableView === table, let snap, let d = tableView.sortDescriptors.first, let key = d.key else { return }
        var v = current
        v.sort = .init(key: key, descending: !d.ascending)
        CollectionSupport.save(v, in: snap.context)
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < items.count else { return nil }
        let r: CollectionRow
        switch items[row] {
        case .header(let g, let folded): return tableColumn == nil ? headerCell(tableView, g, folded: folded) : nil
        case .row(let row): r = row
        }
        if tableView === list { return listCell(r) }
        guard let key = tableColumn?.identifier.rawValue, let context else { return nil }
        let padding = TableLook.padding(theme)
        if key == "title" {
            let cell = reuse(tableView, "title") { TitleCell() }
            // The names start on the rules' leading edge (and the block's title's).
            cell.configure(r, theme: theme, padding: padding, leading: 0)
            cell.button.target = self
            cell.button.action = #selector(openRow(_:))
            return cell
        }
        guard let def = columnsByKey[key] else { return nil }
        let value = r.value(def)
        // One reuse pool per type: a cell never swaps its control while scrolling.
        let cell = reuse(tableView, "value." + def.type.rawValue) { ValueCell() }
        cell.configure(def: def, value: value, row: r.id, theme: theme, padding: padding, collection: context, onLoosePage: false)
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
        cell.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 3))
        return cell
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { tableView === list && row < items.count && items[row].row != nil }

    // MARK: - Gallery

    public func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        section < sections.count ? sections[section].rows.count : 0
    }

    public func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                               at indexPath: IndexPath) -> NSView {
        let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: GroupHeaderView.galleryId, for: indexPath)
        if let h = header as? GroupHeaderView, indexPath.section < sections.count, let g = sections[indexPath.section].group {
            h.configure(g, folded: sections[indexPath.section].folded, font: nil, leading: 0, canAdd: true)
            h.onFold = { [weak self] in self?.toggleFold(g) }
            h.onNew = { [weak self] in self?.newRow(dated: nil, group: g) }
        }
        return header
    }

    private func galleryRow(_ indexPath: IndexPath) -> CollectionRow? {
        guard indexPath.section < sections.count, indexPath.item < sections[indexPath.section].rows.count else { return nil }
        return sections[indexPath.section].rows[indexPath.item]
    }

    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GalleryCard.id, for: indexPath)
        if let card = item as? GalleryCard, let r = galleryRow(indexPath) {
            let width = (gallery.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize.width ?? Self.card.width
            card.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 2, checkedAsName: false), width: width)
        }
        return item
    }

    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        collectionView.deselectItems(at: indexPaths)
        guard let path = indexPaths.first, let r = galleryRow(path) else { return }
        onOpen?(r.id)
    }

    @objc private func thumbnailLoaded(_ note: Notification) {
        guard current.kind == .gallery, let src = note.userInfo?["src"] as? String else { return }
        let paths = sections.enumerated().flatMap { s, section in
            section.rows.enumerated().filter { $0.element.firstImage == src }.map { IndexPath(item: $0.offset, section: s) }
        }
        if !paths.isEmpty { gallery.reloadItems(at: Set(paths)) }
    }
}

// MARK: - Pieces

/// A group's header (M6-2): a disclosure triangle, the group's name and row
/// count, and + for a new row in the group. The whole header folds it.
final class GroupHeaderView: NSView, NSCollectionViewElement {
    static let galleryId = NSUserInterfaceItemIdentifier("group-header")
    var onFold: (() -> Void)?
    var onNew: (() -> Void)?
    private let disclosure = NSButton()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let add = HoverButton(symbol: "plus", help: "New Page in This Group")
    private var leading: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(fold)
        disclosure.controlSize = .small
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        add.target = self
        add.action = #selector(newRow)
        for v in [disclosure, title, count, add] as [NSView] { addSubview(v) }
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(fold)))
        setAccessibilityRole(.group)
    }

    convenience init() { self.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func configure(_ group: CollectionGroup, folded: Bool, font: NSFont?, leading: CGFloat, canAdd: Bool) {
        title.stringValue = group.title
        title.font = font ?? .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = group.value == nil && group.id == "none" ? .secondaryLabelColor : .labelColor
        count.stringValue = "\(group.rows.count)"
        disclosure.state = folded ? .off : .on
        disclosure.setAccessibilityLabel(folded ? "Show \(group.title)" : "Hide \(group.title)")
        add.isHidden = !canAdd
        self.leading = leading
        setAccessibilityLabel("\(group.title), \(group.rows.count)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let d = disclosure.fittingSize
        disclosure.frame = CGRect(x: leading, y: ((h - d.height) / 2).rounded(), width: d.width, height: d.height)
        title.sizeToFit()
        let maxTitle = max(40, bounds.width - disclosure.frame.maxX - 80)
        title.frame = CGRect(x: disclosure.frame.maxX + 2, y: ((h - title.frame.height) / 2).rounded(), width: min(title.frame.width, maxTitle), height: title.frame.height)
        count.sizeToFit()
        count.frame.origin = CGPoint(x: title.frame.maxX + 6, y: ((h - count.frame.height) / 2).rounded())
        let a = add.fittingSize
        add.frame = CGRect(x: count.frame.maxX + 6, y: ((h - a.height) / 2).rounded(), width: a.width, height: a.height)
    }

    @objc private func fold() { onFold?() }
    @objc private func newRow() { onNew?() }
}

/// A group row that draws nothing of its own (the header view is the look).
final class PlainGroupRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("group-row")
    override init(frame: NSRect) { super.init(frame: frame); identifier = Self.id }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// A list row's look (D-33): a hover fill and the selection, both with 6 pt corners, across the
/// row (which reaches 8 pt past the column on each side).
final class ListRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("list-row")
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) { super.init(frame: frame); identifier = Self.id }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawBackground(in dirtyRect: NSRect) {
        guard hovering, !isSelected else { return }
        NSColor.quaternarySystemFill.setFill()
        PillsView.continuousRect(bounds, radius: 6).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        PillsView.continuousRect(bounds, radius: 6).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }
}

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

/// Value cells take the first click (like the M3 table).
final class PaneTableView: NSTableView {
    weak var owner: MacCollectionPane?
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if responder is NSTextField || responder is NSControl { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// The title: a link-style button with the page's icon; a click opens the page.
/// Medium weight; the underline shows only while the pointer is over the cell (D-27).
private final class TitleCell: NSTableCellView {
    let button = LinkButton()
    private var padding: CGFloat = 8
    private var title = NSAttributedString()
    private var hovering = false { didSet { if hovering != oldValue { showTitle() } } }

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

    /// What the cell shows; a row that shows the same is not configured again (scrolling makes a screenful at once).
    private struct Shown: Equatable {
        var id, title, symbol: String
        var iconColor: String?
        var font: PageFont
        var size, padding, leading: CGFloat
    }
    private var shown: Shown?
    /// Row glyphs by symbol and point size: a symbol image with a configuration is made once, not per row.
    private static var glyphs: [String: NSImage] = [:]

    private static func glyph(_ symbol: String, size: CGFloat) -> NSImage? {
        let key = "\(symbol) \(size)"
        if let image = glyphs[key] { return image }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        if glyphs.count > 256 { glyphs.removeAll() }
        glyphs[key] = image
        return image
    }

    func configure(_ r: CollectionRow, theme: EditorTheme, padding: CGFloat, leading: CGFloat) {
        let now = Shown(id: r.id, title: r.title, symbol: r.symbol, iconColor: r.iconColor, font: theme.font,
                        size: theme.tableFontSize, padding: padding, leading: leading)
        guard now != shown else { return }
        if now.padding != shown?.padding || now.leading != shown?.leading { needsLayout = true }
        shown = now
        self.padding = padding
        self.leading = leading
        button.identifier = .init(r.id)
        let font = BitFonts.font(theme.font, size: theme.tableFontSize, weight: .medium)
        title = NSAttributedString(string: r.displayTitle, attributes: [
            .font: font, .foregroundColor: r.title.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ])
        showTitle()
        button.image = Self.glyph(r.symbol, size: theme.tableFontSize - 2)
        button.contentTintColor = IconColor.platformColor(r.iconColor) ?? .tertiaryLabelColor
        button.setAccessibilityLabel("Open \(r.displayTitle)")
    }

    override func layout() {
        super.layout()
        // The whole cell opens the row, not only the title's glyphs (PLAN §20.6).
        button.frame = CGRect(x: leading, y: 0, width: max(10, bounds.width - leading - padding + 2), height: bounds.height)
    }

    private func showTitle() {
        guard hovering else { button.attributedTitle = title; return }
        let t = NSMutableAttributedString(attributedString: title)
        t.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.tertiaryLabelColor],
                        range: NSRange(location: 0, length: t.length))
        button.attributedTitle = t
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }
}

/// A list row (D-33): the glyph on the column's edge, where the title and the view bar
/// start (the list scrolls 8 pt wider than the column on each side, for the fills).
private final class ListCell: NSTableCellView {
    static let leading: CGFloat = 8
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
        icon.image = NSImage(systemSymbolName: r.symbol, accessibilityDescription: nil)
        icon.contentTintColor = IconColor.platformColor(r.iconColor) ?? .secondaryLabelColor
        title.stringValue = r.displayTitle
        title.textColor = r.title.isEmpty ? .tertiaryLabelColor : .labelColor
        meta.stringValue = text.isEmpty ? r.preview : text
        // The date the row last changed: its tooltip says so (D-26).
        let changed = ValueDates.words(DailyNotes.isoDate(r.updatedAt))
        date.stringValue = changed
        date.toolTip = "Changed \(changed)"
        needsLayout = true
    }

    /// On the selection, the quieter labels turn to the selected text color with the title.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            meta.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            date.textColor = selected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let x = Self.leading
        icon.frame = CGRect(x: x, y: (h - 18) / 2, width: 18, height: 18)
        let dw = date.fittingSize.width
        date.frame = CGRect(x: bounds.width - dw - x, y: (h - 16) / 2, width: dw, height: 16)
        let textX = x + 26
        let textW = bounds.width - textX - dw - x - 8
        title.frame = CGRect(x: textX, y: h / 2 - 17, width: textW, height: 17)
        meta.frame = CGRect(x: textX, y: h / 2 + 1, width: textW, height: 15)
        if meta.stringValue.isEmpty { title.frame.origin.y = (h - 17) / 2 }
    }
}

/// The gallery's scroll view never scrolls by a wheel or a swipe itself: it only shows the part
/// of the gallery the page has scrolled to (`MacCollectionPane.placeGallerySlice`).
final class GalleryScrollView: NSScrollView {
    /// How far the scroll view reaches past the gallery's cards on every side. A card's shadow
    /// falls outside its tile (further under the pointer), and the scroll view's clip view cut
    /// it in a hard line where the gallery ended: at the left of a row's first card, the right
    /// of its last, above the first row. The cards themselves don't move: the content is inset
    /// by the same amount (`contentInsets`), and the clip view still fills the scroll view, so
    /// what the cards cast into that room shows. More than any shadow reaches (a hovered card's:
    /// 8 pt of blur, 9 pt down, 2 pt sideways).
    static let bleed: CGFloat = 20

    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

    /// The room for shadows is only that: a click in it belongs to whatever is under it (the
    /// view tabs above the gallery, the "more" link below it).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.insetBy(dx: Self.bleed, dy: Self.bleed).contains(point) else { return nil }
        return super.hitTest(point)
    }
}

/// A gallery card: a tile with the title and two properties under it. The tile is the page's
/// first image, or the page itself in small (`PageTile`). It casts a soft shadow (tinted by its
/// photo), and under the pointer it leans a few degrees toward it, its shadow lifting.
final class GalleryCard: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("card")
    private let titleField = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    /// The image whose skeleton is showing: when it arrives, it fades in once.
    private var waitingFor: String?
    private var card: CardView? { view as? CardView }

    override func loadView() {
        let box = CardView()
        titleField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        box.addSubview(titleField)
        box.addSubview(meta)
        box.layoutHandler = { [weak self] b in self?.layoutCard(b) }
        view = box
    }

    /// The room under the tile for the title and the properties, and the properties' part of it.
    static let labelHeight: CGFloat = 46
    static let metaHeight: CGFloat = 18
    /// The tile's height, at the top of the card.
    static var imageHeight: CGFloat { MacCollectionPane.card.height - labelHeight }

    /// The decode size (long side, pixels) that fills a card `width` wide: the
    /// cards fill their row, so they are wider than `MacCollectionPane.card`,
    /// and the image is cropped to fill the tile, so a tall or wide image needs
    /// its long side larger than the tile's.
    static func maxPixel(_ src: String, width: CGFloat) -> CGFloat {
        let box = CGSize(width: width, height: imageHeight)
        var points = max(box.width, box.height)
        if let p = Attachments.describe(src).pixels, p.width > 0, p.height > 0 {
            let fill = max(box.width / p.width, box.height / p.height)
            points = min(max(p.width, p.height) * fill, 3 * points)
        }
        return Attachments.pixels(forPoints: points)
    }

    func configure(_ r: CollectionRow, meta text: String, width: CGFloat) {
        titleField.stringValue = r.displayTitle
        titleField.textColor = r.title.isEmpty ? .tertiaryLabelColor : .labelColor
        meta.stringValue = text
        if let src = r.firstImage {
            // `maxPixel` reads the header (describe), which also starts a download of a blob another device added.
            let max = Self.maxPixel(src, width: width)
            if let cg = Attachments.cachedImage(src, maxPixel: max) {
                // Over the skeleton, once, without moving anything.
                card?.show(image: cg, key: src, fading: waitingFor == src && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                waitingFor = nil
            } else {
                card?.showSkeleton()
                waitingFor = src
                Attachments.request(src, maxPixel: max)
            }
        } else {
            waitingFor = nil
            card?.show(page: r.displayTitle, preview: r.preview)
        }
        view.setAccessibilityLabel(r.displayTitle)
        view.needsLayout = true
    }

    private func layoutCard(_ b: NSView) {
        let w = b.bounds.width
        // The tile keeps its height; a card without the properties' line is that much shorter (the pane sizes it).
        let label = b.bounds.height - Self.imageHeight
        card?.tileFrame = CGRect(x: 0, y: label, width: w, height: Self.imageHeight)
        titleField.frame = CGRect(x: 2, y: label - 26, width: w - 4, height: 18)
        meta.frame = CGRect(x: 2, y: 3, width: w - 4, height: 15)
        meta.isHidden = label < Self.labelHeight - 1
    }

    override var isSelected: Bool { didSet { card?.highlighted = isSelected } }

    override func prepareForReuse() {
        super.prepareForReuse()
        card?.rest(animated: false)
    }
}

/// What a tile draws when it isn't a photo: the page in small, or a photo's skeleton.
nonisolated private final class TileContentLayer: CALayer {
    enum Content { case none, page(title: String, preview: String), skeleton }
    var content = Content.none { didSet { setNeedsDisplay() } }
    var colors = PageTile.Colors(paper: .white, title: .black, text: CGColor(gray: 0.4, alpha: 1)) { didSet { setNeedsDisplay() } }
    var skeletonFill = CGColor(gray: 0.5, alpha: 0.1), skeletonGlyph = CGColor(gray: 0.5, alpha: 0.3)

    override func draw(in context: CGContext) {
        switch content {
        case .none: break
        case .page(let title, let preview):
            PageTile.draw(title: title, preview: preview, in: bounds, colors: colors, yDown: false, context: context)
        case .skeleton:
            Skeleton.draw(in: bounds, radius: 0, fill: skeletonFill, glyph: skeletonGlyph, in: context)
        }
    }
}

private final class CardView: NSView {
    var layoutHandler: ((NSView) -> Void)?
    var highlighted = false { didSet { needsDisplay = true } }
    /// Where the tile sits in the card (the labels are under it).
    var tileFrame: CGRect = .zero { didSet { if tileFrame != oldValue { placeLayers() } } }

    static let radius: CGFloat = 12
    /// Casts the tile's shadow (the tile itself is clipped to its corners).
    private let glow = CALayer()
    private let tilt = CALayer()
    private let clip = CALayer()
    private let content = TileContentLayer()
    private let image = CALayer()
    private let ring = CAShapeLayer()
    private var tone: CGColor?
    private var imageKey: String?
    private var hovering = false
    private var tracking: NSTrackingArea?

    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        glow.shadowOffset = CGSize(width: 0, height: -2)
        glow.shadowRadius = 5
        clip.cornerRadius = Self.radius
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        image.contentsGravity = .resizeAspectFill
        image.masksToBounds = true
        ring.fillColor = nil
        // The tile stands in front of the glow's plane, all of it, however it leans. Core
        // Animation sorts the layers of one 3D space by depth and cuts them where they cross.
        // The tile turns about its middle, so the half that leans away went behind the plane
        // the glow lies in, and the glow (a blurred, half-clear fill of the photo's color, the
        // whole tile wide) was drawn over that half: a haze on one side of a line through the
        // tile's middle, which turned with the pointer and split whatever lay on it in two.
        // The tile's far corner goes about 8 pt back at the most; this is well clear of it.
        tilt.zPosition = 48
        layer?.addSublayer(glow)
        layer?.addSublayer(tilt)
        tilt.addSublayer(clip)
        clip.addSublayer(content)
        clip.addSublayer(image)
        tilt.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: What the tile shows

    func show(page title: String, preview: String) {
        imageKey = nil
        tone = nil
        image.isHidden = true
        image.contents = nil
        content.content = .page(title: title, preview: preview)
        needsDisplay = true
    }

    func showSkeleton() {
        imageKey = nil
        tone = nil
        image.isHidden = true
        image.contents = nil
        content.content = .skeleton
        needsDisplay = true
    }

    func show(image cg: CGImage, key: String, fading: Bool) {
        image.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        image.contents = cg
        CATransaction.commit()
        if fading {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Attachments.fadeDuration
            image.add(fade, forKey: "fade")
        } else {
            content.content = .none
        }
        guard imageKey != key else { return }
        imageKey = key
        tone = ImageTone.cached(key)
        needsDisplay = true
        if tone == nil {
            ImageTone.tone(of: cg, key: key) { [weak self] color in
                guard let self, self.imageKey == key else { return }
                self.tone = color
                self.needsDisplay = true
            }
        }
    }

    // MARK: Layers

    private func placeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let local = CGRect(origin: .zero, size: tileFrame.size)
        glow.frame = tileFrame
        // Drawn in from the sides: the gallery clips at its own edges, and the first and last card of a row stand on them.
        glow.shadowPath = CGPath(roundedRect: local.insetBy(dx: 6, dy: 2), cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
        tilt.bounds = local
        tilt.position = CGPoint(x: tileFrame.midX, y: tileFrame.midY)
        clip.frame = local
        content.frame = local
        image.frame = local
        ring.frame = local
        ring.path = CGPath(roundedRect: local.insetBy(dx: 0.5, dy: 0.5), cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
        let scale = window?.backingScaleFactor ?? 2
        content.contentsScale = scale
        CATransaction.commit()
        content.setNeedsDisplay()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeLayers()
    }

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            content.colors = PageTile.Colors(paper: (dark ? NSColor.controlBackgroundColor : NSColor.textBackgroundColor).cgColor,
                                             title: NSColor.labelColor.cgColor, text: NSColor.secondaryLabelColor.cgColor)
            content.skeletonFill = NSColor.quaternarySystemFill.cgColor
            content.skeletonGlyph = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
            // A photo's card glows its photo's color underneath; a page's casts a plain glow.
            glow.shadowColor = tone ?? NSColor.black.cgColor
            glow.shadowOpacity = restingShadowOpacity(dark: dark)
            ring.strokeColor = (highlighted ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            ring.lineWidth = highlighted ? 2 : 1
        }
        CATransaction.commit()
    }

    private func restingShadowOpacity(dark: Bool) -> Float {
        if tone != nil { return dark ? 0.5 : 0.42 }
        return dark ? 0.5 : 0.12
    }

    override func layout() {
        super.layout()
        layoutHandler?(self)
    }

    // MARK: Under the pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { follow(event) }
    override func mouseMoved(with event: NSEvent) { follow(event) }
    override func mouseExited(with event: NSEvent) { rest(animated: true) }

    /// The tile lifts and leans toward the pointer; its highlight sits under it.
    private func follow(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard tileFrame.width > 1, tileFrame.insetBy(dx: -2, dy: -2).contains(p) else { return rest(animated: true) }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let x = (p.x - tileFrame.midX) / (tileFrame.width / 2), y = (p.y - tileFrame.midY) / (tileFrame.height / 2)
        var transform = CATransform3DIdentity
        if !reduce {
            transform.m34 = -1 / 700
            // A small lean. The gallery clips at its edges and a card there must not be cut: with
            // this perspective the corner nearest the eye draws 1.2 % larger at the full lean, so
            // the tile is drawn that much smaller and stays inside its own frame, too little to
            // read as shrinking. The lift is the shadow's.
            let lean = CGFloat.pi / 180 * 3
            transform = CATransform3DRotate(transform, -y * lean, 1, 0, 0)
            transform = CATransform3DRotate(transform, x * lean, 0, 1, 0)
            transform = CATransform3DScale(transform, 0.988, 0.988, 1)
        }
        CATransaction.begin()
        // The first move eases in; after that the tile keeps up with the pointer.
        CATransaction.setAnimationDuration(hovering ? 0.08 : 0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        tilt.removeAnimation(forKey: "rest")
        tilt.transform = transform
        // The shadow falls further and a little softer: the tile is higher off the page. It
        // stays under the tile (its path is drawn in from the sides), so it isn't a rim around
        // the photo and the gallery's edge doesn't cut it.
        glow.shadowRadius = 8
        glow.shadowOffset = CGSize(width: -x * 2, height: -7 - y * 2)
        CATransaction.commit()
        hovering = true
    }

    /// Back down, on a spring.
    func rest(animated: Bool) {
        guard hovering || !animated else { return }
        hovering = false
        let from = tilt.presentation()?.transform ?? tilt.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tilt.transform = CATransform3DIdentity
        glow.shadowRadius = 5
        glow.shadowOffset = CGSize(width: 0, height: -2)
        CATransaction.commit()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = from
        spring.toValue = CATransform3DIdentity
        spring.mass = 1
        spring.stiffness = 260
        spring.damping = 20
        spring.duration = spring.settlingDuration
        tilt.add(spring, forKey: "rest")
    }

    /// Screenshots (`-BitShow gallery:hover`): as with the pointer a third of the way in from the tile's top left.
    func checkHover() {
        guard let window else { return }
        let p = convert(CGPoint(x: tileFrame.minX + tileFrame.width * 0.3, y: tileFrame.maxY - tileFrame.height * 0.3), to: nil)
        if let event = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            follow(event)
        }
    }
}

extension MacCollectionPane {
    /// Screenshots: the gallery's first card as under the pointer.
    @_spi(Checks) public func checkHoverFirstCard() -> Bool {
        guard let item = gallery.visibleItems().min(by: { ($0.view.frame.minY, $0.view.frame.minX) < ($1.view.frame.minY, $1.view.frame.minX) }),
              let card = item.view as? CardView else { return false }
        card.checkHover()
        return true
    }
}
#endif
