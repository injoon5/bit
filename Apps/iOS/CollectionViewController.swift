import UIKit
import BitKit
import BitTextKit

/// A collection page on iPhone (M4, D9): its own screen, like a list in
/// Reminders. The page's text on top, live (M5-12), then the views as tabs
/// under it, then the rows in the chosen view; the bottom toolbar sorts,
/// filters and adds (stock menus):
///
/// - **Table:** the M3 grid look (booktabs rules, a semibold header), as
///   wide as its columns, scrolling sideways; a tap on a title opens the
///   page, every other cell edits in place with the stock control for its type.
/// - **List:** a stock inset-grouped list (title, three properties).
/// - **Gallery:** a compositional grid of cards (first image or first lines).
/// - **Calendar:** a month (`CalendarMonthCell`), then the chosen day's rows.
final class CollectionViewController: UICollectionViewController {

    let collectionId: String
    private var snap: CollectionSnapshot?
    private var rows: [CollectionRow] = []
    /// The rows in sections (M6-2): one per group of a grouped view, else one
    /// without a header. Collection view section `n + 1` is `sections[n]`.
    private var sections: [Section] = []
    private struct Section {
        var group: CollectionGroup?
        var rows: [CollectionRow]
        var folded: Bool
        var shown: [CollectionRow] { folded ? [] : rows }
    }
    var isGrouped: Bool { sections.first?.group != nil }
    private var current = CollectionView(kind: .table)
    private var columns: [PropDef] = []
    private var observation: StoreObservation?
    private var thumbnailObserver: NSObjectProtocol?
    private let tableLayout = TableGridLayout()
    private var layoutKind: CollectionView.Kind?
    /// The views (your note: the stock control, its thumb sliding): made once,
    /// owned here and pinned under the navigation bar, outside the reloaded
    /// content, so nothing reconfigures it while it animates.
    private let tabs = UISegmentedControl(items: CollectionView.Kind.allCases.map(\.title))
    /// The views' ids, in the tabs' order (M6-1: named views, several of a kind).
    private var tabIds: [String] = []
    /// More than three views: the tabs size to their titles and scroll sideways.
    private let tabScroll = UIScrollView()
    private let tabBar = UIView()
    /// The soft scroll edge reaches under the switcher only while it sticks.
    private let tabEdge = UIScrollEdgeElementContainerInteraction()
    private static let tabBarHeight: CGFloat = 48
    // Calendar (2-3): the month shown, the chosen day, rows by day.
    private var month = MonthGrid.containing(DailyNotes.today(), firstWeekday: CollectionSupport.firstWeekday())
    private var selectedDay = DailyNotes.today()
    private var byDay: [String: [CollectionRow]] = [:]
    private var dateDef: PropDef?
    private var dayRows: [CollectionRow] { byDay[selectedDay] ?? [] }
    /// The page's text (M5-12, your call: the collection screen is the page):
    /// a live editor at the top of the content, made once and kept here (not
    /// in a cell), saving through the editor's path.
    let textView = BitTextView(theme: .iPhone)
    private var session: PageSession?
    private var textHeight: CGFloat = 0
    private var lastSettings: (String?, String?) = ("", "")
    var startEditingTitle = false
    /// The text's formatting bar; a page made from `[[` goes to the top level.
    private lazy var barHost = FormattingBarHost(screen: self, showsAttach: false) { [collectionId] _ in
        Completion.Context(pageId: collectionId, parentId: nil)
    }
    private var keyboardOverlap: CGFloat = 0
    /// The row count under the switcher.
    private static let countHeight: CGFloat = 26
    /// Section 0: the text, the switcher's place and the count; the rows follow.
    var headerHeight: CGFloat { textHeight + Self.tabBarHeight + Self.countHeight }

    init(collectionId: String) {
        self.collectionId = collectionId
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        // The page's own title line is the title (as in the editor).
        navigationItem.largeTitleDisplayMode = .never
        hidesBottomBarWhenPushed = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemBackground
        collectionView.alwaysBounceVertical = true
        collectionView.keyboardDismissMode = .interactive
        collectionView.register(HeaderCell.self, forCellWithReuseIdentifier: HeaderCell.id)
        collectionView.register(TableRowCell.self, forCellWithReuseIdentifier: TableRowCell.id)
        collectionView.register(UICollectionViewListCell.self, forCellWithReuseIdentifier: "list")
        collectionView.register(CardCell.self, forCellWithReuseIdentifier: CardCell.id)
        collectionView.register(CalendarMonthCell.self, forCellWithReuseIdentifier: CalendarMonthCell.id)
        collectionView.register(GroupHeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: GroupHeaderView.id)
        // The table layout's supplementary kinds, once (S-26: they were registered on every prepare).
        collectionView.register(TableHeaderRow.self, forSupplementaryViewOfKind: TableGridLayout.header, withReuseIdentifier: TableHeaderRow.id)
        collectionView.register(GroupHeaderView.self, forSupplementaryViewOfKind: TableGridLayout.groupHeader, withReuseIdentifier: GroupHeaderView.id)
        tableLayout.owner = self
        // The fades are layers in the background color: resolved again when light and dark switch (S-27).
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in self.updateFades() }
        tabs.addAction(UIAction { [weak self] _ in
            guard let self, self.tabs.selectedSegmentIndex >= 0, self.tabs.selectedSegmentIndex < self.tabIds.count else { return }
            let id = self.tabIds[self.tabs.selectedSegmentIndex]
            // After the control's own turn: its slide starts first.
            DispatchQueue.main.async { self.switchTo(id) }
        }, for: .valueChanged)
        tabScroll.showsHorizontalScrollIndicator = false
        tabScroll.alwaysBounceVertical = false
        tabScroll.addSubview(tabs)
        tabBar.addSubview(tabScroll)
        tabBar.preservesSuperviewLayoutMargins = true
        tabBar.layer.zPosition = 20
        tabEdge.scrollView = collectionView
        tabEdge.edge = .top
        collectionView.addSubview(tabBar)
        configureText()
        observation = App.store.observeCollection(collectionId) { [weak self] snap in self?.apply(snap) }
        thumbnailObserver = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { [weak self] note in
            let src = note.userInfo?["src"] as? String
            MainActor.assumeIsolated {
                guard let self, self.current.kind == .gallery, let src else { return }
                let paths = self.indexPaths { $0.firstImage == src }
                if !paths.isEmpty { self.collectionView.reloadItems(at: paths) }
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session?.save()
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    deinit {
        MainActor.assumeIsolated { session?.close() }
    }

    // MARK: - The page's text (M5-12)

    private func configureText() {
        textView.automaticFullLayout = false
        // Its own undo: this screen's undo manager holds the rows' steps.
        textView.ownsUndo = true
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        barHost.textView = textView
        textView.completionDelegate = barHost
        textView.layer.zPosition = 10
        // Find in Page (⋯, or ⌘F on a hardware keyboard), as in the editor.
        textView.isFindInteractionEnabled = true
        collectionView.addSubview(textView)
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.textHeightMayHaveChanged()
        }
        PageHost.wire(textView, in: self, pageId: { [collectionId] in collectionId }, openPage: { [weak self] id in self?.open(id) }, openDate: { [weak self] iso in
            Task { @MainActor in
                guard let page = try? await App.store.dailyPage(iso) else { return }
                self?.open(page.id)
            }
        })
        let session = PageSession(pageId: collectionId, textView: textView)
        session.pageChanged = { [weak self] page in self?.textPageChanged(page) }
        self.session = session
        textPageChanged(session.page)
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { self?.keyboardMoved(end) }
        }
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keyboardMoved(.zero) }
        }
    }

    private func textPageChanged(_ page: Page?) {
        guard let page else { return }
        guard (page.font, page.width) != lastSettings else { return }
        lastSettings = (page.font, page.width)
        textView.setPage(font: page.font.flatMap(PageFont.init(rawValue:)) ?? PageDefaults.font)
        textHeightMayHaveChanged()
    }

    /// The text's height (it doesn't scroll; the rows' scroller does).
    private func measureText() -> CGFloat {
        let width = collectionView.bounds.width
        guard width > 0 else { return 0 }
        return ceil(textView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height)
    }

    private func textHeightMayHaveChanged() {
        let h = measureText()
        guard abs(h - textHeight) > 0.5 else { return }
        textHeight = h
        placeTabBar()
        collectionView.collectionViewLayout.invalidateLayout()
        if current.kind == .table { tableLayout.invalidateLayout() }
    }

    private func keyboardMoved(_ end: CGRect) {
        guard let window = collectionView.window else { return }
        let frame = collectionView.convert(collectionView.bounds, to: window)
        keyboardOverlap = end == .zero ? 0 : max(0, frame.maxY - end.minY)
        // A hardware keyboard leaves only its small shortcuts row: no bar then.
        let showsBar = textView.isFirstResponder && keyboardOverlap > 120
        let barSpace: CGFloat = showsBar ? FormattingBar.height + 4 : 0
        // The toolbar's inset is the system's; the keyboard's covers it.
        collectionView.contentInset.bottom = max(0, keyboardOverlap - collectionView.safeAreaInsets.bottom) + barSpace + calendarBottom
        setBarVisible(showsBar)
        DispatchQueue.main.async { self.revealCaret() }
    }

    private func revealCaret() {
        guard textView.isFirstResponder, let r = textView.selectedTextRange else { return }
        let caret = textView.caretRect(for: r.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        collectionView.scrollRectToVisible(collectionView.convert(caret, from: textView).insetBy(dx: 0, dy: -16), animated: true)
    }

    /// The calendar's day rows and New Page end 12 pt clear of the floating
    /// toolbar (whose height the safe area already holds; D-28).
    private var calendarBottom: CGFloat { current.kind == .calendar ? 12 : 0 }

    private func setBarVisible(_ show: Bool) {
        if show && !barHost.isMade {
            barHost.bar.layer.zPosition = 30
            collectionView.addSubview(barHost.bar)
        }
        guard barHost.isMade else { return }
        placeTabBar()
        barHost.fade(show)
    }

    /// First responder after a row's Trash (as in the Library), so shake and
    /// ⌘Z reach the undo manager; only while there is something to undo.
    override var canBecomeFirstResponder: Bool { PageUndo.manager.canUndo || PageUndo.manager.canRedo }

    /// The rows' steps; the page's text keeps its own undo (`ownsUndo`).
    override var undoManager: UndoManager? { PageUndo.manager }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if startEditingTitle {
            startEditingTitle = false
            textView.becomeFirstResponder()
            let end = (textView.text as NSString).range(of: "\n").location
            textView.selectedRange = NSRange(location: end == NSNotFound ? (textView.text as NSString).length : end, length: 0)
        }
    }

    // MARK: - Data

    private func apply(_ new: CollectionSnapshot?) {
        guard let new else {
            navigationController?.popViewController(animated: true)
            return
        }
        snap = new
        current = CollectionSupport.currentView(new.context)
        updateTabs(new.views)
        rows = CollectionSupport.rows(new, view: current)
        columns = current.columns(new.schema)
        let groups = current.kind == .calendar ? nil : CollectionQuery.groups(current, schema: new.schema, rows: rows)
        let folded = CollectionSupport.foldedGroups(current, in: collectionId)
        sections = groups.map { $0.map { Section(group: $0, rows: $0.rows, folded: folded.contains($0.id)) } } ?? [Section(group: nil, rows: rows, folded: false)]
        dateDef = current.kind == .calendar ? CollectionQuery.calendarDate(current, schema: new.schema) : nil
        byDay = dateDef == nil ? [:] : CollectionQuery.byDay(current, schema: new.schema, rows: new.rows)
        navigationItem.backButtonTitle = new.page.displayTitle
        navigationItem.backButtonDisplayMode = .minimal
        configureBars()
        // A list is inset-grouped: the whole screen takes its background.
        collectionView.backgroundColor = current.kind == .list ? .systemGroupedBackground : .systemBackground
        if layoutKind != current.kind {
            layoutKind = current.kind
            if keyboardOverlap == 0 { collectionView.contentInset.bottom = calendarBottom }
            collectionView.setCollectionViewLayout(layout(for: current.kind), animated: false)
            // A new view starts at its left edge (the list/gallery left a stale sideways offset).
            collectionView.contentOffset.x = -collectionView.adjustedContentInset.left
            updateFades()
        }
        tableLayout.invalidateLayout()
        collectionView.reloadData()
        setNeedsUpdateContentUnavailableConfiguration()
        onApply?()
    }

    /// Each refresh from the store, applied (the `collection` bench's edit round trip).
    var onApply: (() -> Void)?

    /// Stock empty states: no pages yet, or none that pass the filters.
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        // Calendar: the month shows even with no rows (a day's New adds one);
        // without a date property there's nothing to place them by.
        if let snap, current.kind == .calendar {
            guard dateDef == nil else { contentUnavailableConfiguration = nil; return }
            var c = UIContentUnavailableConfiguration.empty()
            c.image = UIImage(systemName: "calendar")
            c.text = "No Dates"
            c.secondaryText = "A calendar places pages by a date property. Add one to put them on their days."
            var b = UIButton.Configuration.borderedProminent()
            b.title = "Add Date Property"
            c.button = b
            c.buttonProperties.primaryAction = UIAction { _ in CollectionSupport.addDateProperty(in: snap.context) }
            contentUnavailableConfiguration = c
            return
        }
        guard let snap, rows.isEmpty else { contentUnavailableConfiguration = nil; return }
        if snap.rows.isEmpty {
            var c = UIContentUnavailableConfiguration.empty()
            c.image = UIImage(systemName: "square.grid.2x2")
            c.text = "No Pages"
            c.secondaryText = "Each page you add here is a row, with its own properties."
            var b = UIButton.Configuration.borderedProminent()
            b.title = "New Page"
            c.button = b
            c.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.newRow() }
            contentUnavailableConfiguration = c
        } else {
            var c = UIContentUnavailableConfiguration.search()
            c.text = "No Matches"
            c.secondaryText = "No pages pass \(current.filters.count == 1 ? "the filter" : "these filters")."
            var b = UIButton.Configuration.bordered()
            b.title = "Clear Filters"
            c.button = b
            c.buttonProperties.primaryAction = UIAction { [weak self] _ in
                guard let self, let snap = self.snap else { return }
                var v = self.current
                v.filters = []
                CollectionSupport.save(v, in: snap.context)
            }
            contentUnavailableConfiguration = c
        }
    }

    /// Touch and hold a row (any view): the page's preview and the shared
    /// page menu (Open first; Move to Trash, which Undo takes back, last).
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let r = row(at: ip), let s = App.store.summary(r.id) else { return nil }
        let id = r.id
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { [weak self] _ in
            guard let self else { return nil }
            return PageActions.menu(for: s, from: self, sourceView: collectionView.cellForItem(at: ip),
                                    open: { [weak self] in self?.open(id) }, onDeleted: {})
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                 animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.open(id) }
    }


    private func layout(for kind: CollectionView.Kind) -> UICollectionViewLayout {
        if kind == .table { return tableLayout }
        return UICollectionViewCompositionalLayout { [weak self] section, env in
            if section == 0 {
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(self?.headerHeight ?? 100)))
                let group = NSCollectionLayoutGroup.vertical(layoutSize: item.layoutSize, subitems: [item])
                return NSCollectionLayoutSection(group: group)
            }
            if kind == .calendar {
                var config = UICollectionLayoutListConfiguration(appearance: .plain)
                config.showsSeparators = false
                config.backgroundColor = .systemBackground
                config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.swipeActions(ip) }
                return NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
            }
            let grouped = self?.isGrouped ?? false
            if kind == .list {
                var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
                config.headerMode = grouped ? .supplementary : .none
                config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.swipeActions(ip) }
                return NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
            }
            // Gallery: two cards a row (three when there's room).
            let perRow = env.container.effectiveContentSize.width > 600 ? 3 : 2
            // Tiles 14 pt apart, edges on the system margins (with the large title).
            let edge = self?.collectionView.layoutMargins.left ?? 16
            let width = env.container.effectiveContentSize.width - 2 * edge
            let tileWidth = ((width - 14 * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
            // A row's cards and the next row's stand 14 pt apart, under the title (and the properties, when any card has them).
            let columns = self?.columns ?? []
            let meta = self?.sections.contains { $0.rows.contains { !CollectionSupport.metaLine($0, columns: columns, max: 2).isEmpty } } ?? true
            let height = CardCell.height(width: tileWidth, meta: meta)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(tileWidth), heightDimension: .absolute(height)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                                                           subitems: Array(repeating: item, count: perRow))
            group.interItemSpacing = .fixed(14)
            let s = NSCollectionLayoutSection(group: group)
            s.interGroupSpacing = 14
            s.contentInsets = .init(top: 4, leading: edge, bottom: grouped ? 12 : 24, trailing: edge)
            if grouped {
                let header = NSCollectionLayoutBoundarySupplementaryItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(44)),
                                                                         elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
                s.boundarySupplementaryItems = [header]
            }
            return s
        }
    }

    // MARK: - Bars

    private func configureBars() {
        guard let snap else { return }
        let view = current, ctx = snap.context
        let sort = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: CollectionSupport.uiMenu(CollectionSupport.sortMenu(ctx, view: view), title: "Sort By"))
        sort.accessibilityLabel = "Sort"
        sort.style = view.sort == nil ? .plain : .prominent
        // Filters (M6-3): the sheet; the button is filled while any are on.
        let filter = UIBarButtonItem(image: UIImage(systemName: view.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"),
                                     primaryAction: UIAction { [weak self] _ in self?.showFilters() })
        filter.accessibilityLabel = CollectionSupport.filterTitle(view)
        filter.style = view.filters.isEmpty ? .plain : .prominent
        // Group By (M6-2), next to Sort and Filter; a calendar doesn't group.
        let group = UIBarButtonItem(image: UIImage(systemName: "rectangle.3.group"),
                                    menu: CollectionSupport.uiMenu(CollectionSupport.groupMenu(ctx, view: view), title: "Group By"))
        group.accessibilityLabel = "Group By"
        group.style = CollectionQuery.groupDef(view, schema: snap.schema) == nil ? .plain : .prominent
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.newRow() })
        add.accessibilityLabel = "New Page"
        // The views are tabs under the title (visible, one tap); the toolbar sorts, filters, groups and adds.
        toolbarItems = view.kind == .calendar ? [sort, filter, .flexibleSpace(), add] : [sort, filter, group, .flexibleSpace(), add]
        // Calendar: which date property places the rows (when there's a choice).
        let dates = snap.schema.filter { $0.type == .date }
        if view.kind == .calendar, dates.count > 1 {
            let chosen = CollectionQuery.calendarDate(view, schema: snap.schema)?.key
            let menu = UIMenu(title: "Show By", options: .singleSelection, children: dates.map { def in
                UIAction(title: def.name, state: def.key == chosen ? .on : .off) { [weak self] _ in
                    guard let self, let snap = self.snap else { return }
                    var v = self.current
                    v.dateKey = def.key
                    CollectionSupport.save(v, in: snap.context)
                }
            })
            let item = UIBarButtonItem(image: UIImage(systemName: "calendar.badge.clock"), menu: menu)
            item.accessibilityLabel = "Date Property"
            toolbarItems = [sort, filter, item, .flexibleSpace(), add]
        }

        // Views (M6-1): one View submenu (the current view's name under it): New View, this
        // view's Rename, Duplicate and Reorder, Turn into Page, then Delete View.
        let viewItems = CollectionSupport.viewMenu(view, in: ctx, ask: asker)
        var edits = CollectionSupport.uiMenu(Array(viewItems.prefix(2))).children
        if snap.views.count > 1 {
            edits.append(UIAction(title: "Reorder Views…", image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in self?.showReorderViews() })
        }
        let views = UIMenu(title: "View", subtitle: view.title, image: UIImage(systemName: view.kind.symbol), children: [
            UIMenu(options: .displayInline, children: [
                UIMenu(title: "New View", image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                       children: CollectionSupport.uiMenu(CollectionSupport.newViewMenu(ctx)).children),
            ] + edits),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Turn into Page", image: UIImage(systemName: "doc")) { [weak self] _ in self?.turnIntoPage() },
            ]),
            UIMenu(options: .displayInline, children: CollectionSupport.uiMenu(Array(viewItems.suffix(1))).children),
        ])
        // The collection's properties (Add Property first, then each property) and the
        // row template (M6-4: New starts a row from it), in one Properties submenu.
        let properties = UIMenu(title: "Properties", image: UIImage(systemName: "list.bullet.rectangle"), children: [
            UIMenu(options: .displayInline, children: [
                UIMenu(title: "Add Property", image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                       children: CollectionSupport.uiMenu(CollectionSupport.addPropertyMenu(ctx, ask: asker)).children),
            ]),
            UIMenu(options: .displayInline, children: snap.schema.map { def in
                CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, in: ctx, view: view, ask: asker), title: def.name)
            } + CollectionSupport.hiddenMenu(ctx, view: view).map { item in
                UIAction(title: item.title, image: item.symbol.flatMap(UIImage.init(systemName:))) { _ in item.action?() }
            }),
            UIMenu(options: .displayInline, children: CollectionSupport.uiMenu(
                CollectionSupport.templateMenu(ctx, hasTemplate: snap.hasTemplate, open: { [weak self] id in self?.open(id) })).children),
        ])
        // The page's own menu as the editor has it (parity-5: Pin, Move, Duplicate, Find in
        // Page, Share, Print, Revert To, Move to Trash), with the view, the properties and CSV
        // in its sections; submenus keep it within the screen.
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let s = App.store.summary(self.collectionId) else { return completion([]) }
                completion(self.pageMenu(s, extra: [views, properties]).children)
            },
        ]))
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in self?.showSettings() })
        aa.accessibilityLabel = "Page settings"
        navigationItem.rightBarButtonItems = [more, aa]
    }

    /// The page's own sections of ⋯ (`PageActions`, as in the editor).
    private func pageMenu(_ s: PageSummary, extra: [UIMenuElement]) -> UIMenu {
        PageActions.menu(for: s, from: self, sourceView: nil,
                         onDeleted: { [weak self] in self?.navigationController?.popViewController(animated: true) },
            content: [UIAction(title: "Find in Page", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in self?.findInPage() }]
                + extra,
            exports: [UIAction(title: "Export as CSV", image: UIImage(systemName: "tablecells")) { [weak self] _ in self?.exportCSV() },
                      UIAction(title: "Print or Export…", image: UIImage(systemName: "printer")) { [weak self] _ in
                          guard let self else { return }
                          session?.save()
                          PDFExport.run(pageId: collectionId, markdown: textView.text, font: textView.theme.font, from: self)
                      }],
            output: [PageActions.revertMenu(collectionId, from: self, session: { [weak self] in self?.session },
                                            text: { [weak self] in self?.textView.text ?? "" })],
            screenMenu: true)
    }

    /// ⋯ ▸ Find in Page: the stock find navigator over the page's text.
    func findInPage() {
        textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// ⋯ ▸ Turn into Page: the same page, in the editor.
    private func turnIntoPage() {
        let id = collectionId
        CollectionSupport.write { try await $0.setCollection(id, false) }
        navigationController?.setViewControllers((navigationController?.viewControllers.dropLast() ?? []) + [EditorViewController(pageId: id)], animated: false)
    }

    /// A view tab: that view becomes the one this device shows.
    private func switchTo(_ id: String) {
        guard let snap else { return }
        CollectionSupport.switchView(toId: id, in: snap.context)
        apply(snap)
    }

    /// The tabs follow the views (named, in their order); the current one selected.
    private func updateTabs(_ views: [CollectionView]) {
        let ids = views.map(\.id)
        let titles = views.map(\.title)
        let shown = (0..<tabs.numberOfSegments).map { tabs.titleForSegment(at: $0) ?? "" }
        if ids != tabIds || titles != shown {
            tabIds = ids
            tabs.removeAllSegments()
            for (i, t) in titles.enumerated() { tabs.insertSegment(withTitle: t, at: i, animated: false) }
            // Past three, each tab is as wide as its name and the row scrolls (M6-1).
            tabs.apportionsSegmentWidthsByContent = views.count > 3
            layoutTabs()
        }
        let index = ids.firstIndex(of: current.id) ?? 0
        if tabs.selectedSegmentIndex != index { tabs.selectedSegmentIndex = index }
    }

    private func layoutTabs() {
        // The system margin, as the text and the rows use.
        let m = max(16, collectionView?.layoutMargins.left ?? 16)
        let available = tabBar.bounds.width - 2 * m
        guard available > 0 else { return }
        tabScroll.frame = CGRect(x: 0, y: (tabBar.bounds.height - 32) / 2, width: tabBar.bounds.width, height: 32)
        tabScroll.contentInset = UIEdgeInsets(top: 0, left: m, bottom: 0, right: m)
        let width = tabIds.count > 3 ? max(available, ceil(tabs.sizeThatFits(CGSize(width: 0, height: 32)).width)) : available
        let frame = CGRect(x: 0, y: 0, width: width, height: 32)
        if tabs.frame != frame {
            tabs.frame = frame
            tabScroll.contentSize = frame.size
            tabScroll.contentOffset.x = -m
        }
        tabScroll.isScrollEnabled = width > available
    }

    func showFilters() {
        FilterSheet.present(from: self, view: current, collectionId: collectionId, context: { [weak self] in self?.snap?.context },
                            today: { [weak self] in self?.snap?.today ?? DailyNotes.today() })
    }

    /// Reorder Views… (M6-1): a stock list in edit mode, as for properties (M5-16).
    private func showReorderViews() {
        guard let snap else { return }
        let items = snap.views.map { (key: $0.id, name: $0.title, symbol: $0.kind.symbol) }
        let sheet = ReorderSheet(title: "Reorder Views", items: items) { [weak self] ids in
            guard let ctx = self?.snap?.context else { return }
            // The whole order at once (the snapshot may not have caught up with the last move).
            let byId = Dictionary(ctx.views.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            CollectionSupport.saveViews(CollectionViews.named(ids.compactMap { byId[$0] }), in: ctx)
        }
        presentSheet(sheet)
    }

    private func showSettings() {
        let sheet = PageSettingsSheet(pageId: collectionId, text: snap?.page.body ?? "")
        presentFitting(sheet, keepsPageLive: true)
    }

    /// ⋯ ▸ Export as CSV (13-2): the current view's rows, through the share sheet.
    private func exportCSV() {
        guard let snap else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(MarkdownExporter.fileName(snap.page.displayTitle) + ".csv")
        do { try Data(CollectionCSV.csv(snap, view: current).utf8).write(to: url, options: .atomic) } catch { return CollectionSupport.failed(error) }
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(vc, animated: true)
    }

    /// A group's header: folded or open (per device, per view).
    private func toggleFold(_ group: String) {
        guard let snap, let i = sections.firstIndex(where: { $0.group?.id == group }) else { return }
        CollectionSupport.setFolded(!sections[i].folded, group: group, view: current, in: collectionId)
        apply(snap)
    }

    /// New in a group's header: the row starts with the group's value.
    private func newRow(in group: CollectionGroup) { newRow(dated: nil, group: group) }

    private func newRow(dated day: String? = nil, group: CollectionGroup? = nil) {
        let id = collectionId
        let starting = snap.map { CollectionQuery.newRowProps(current, schema: $0.schema, dated: day, group: group, day: CollectionSupport.day($0)) } ?? [:]
        Task { @MainActor in
            do {
                let page = try await App.store.addRow(to: id, props: starting)
                let editor = EditorViewController(pageId: page.id)
                editor.startEditingTitle = true
                self.navigationController?.pushViewController(editor, animated: true)
            } catch { CollectionSupport.failed(error) }
        }
    }

    func open(_ id: String) {
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    /// Prompts as alerts on this screen (menus keep it weakly).
    private var asker: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, from: self, done: done) }
    }

    /// The row at an index path (calendar: the chosen day's rows follow the month).
    private func row(at ip: IndexPath) -> CollectionRow? {
        if current.kind == .calendar {
            guard ip.section == 1 else { return nil }
            let i = ip.item - 1
            return i >= 0 && i < dayRows.count ? dayRows[i] : nil
        }
        guard ip.section >= 1, ip.section - 1 < sections.count else { return nil }
        let shown = sections[ip.section - 1].shown
        return ip.item < shown.count ? shown[ip.item] : nil
    }

    private func swipeActions(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = row(at: ip)?.id else { return nil }
        // As in the Library: Trash, and Undo (shake, three fingers) brings it back.
        let trash = UIContextualAction(style: .destructive, title: "Trash") { [weak self] _, _, done in
            PageUndo.trash(id)
            if self?.textView.isFirstResponder != true { self?.becomeFirstResponder() }
            done(true)
        }
        trash.image = UIImage(systemName: "trash.fill")
        return UISwipeActionsConfiguration(actions: [trash])
    }

    // MARK: - Data source

    override func numberOfSections(in collectionView: UICollectionView) -> Int {
        current.kind == .calendar ? 2 : 1 + max(1, sections.count)
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if section == 0 { return 1 }
        if current.kind == .calendar { return dateDef == nil ? 0 : 1 + dayRows.count + 1 }
        return section - 1 < sections.count ? sections[section - 1].shown.count : 0
    }

    /// Index paths of the rows shown, by id (a thumbnail arrived, a card to zoom from).
    private func indexPaths(where match: (CollectionRow) -> Bool) -> [IndexPath] {
        sections.enumerated().flatMap { s, section in
            section.shown.enumerated().filter { match($0.element) }.map { IndexPath(item: $0.offset, section: s + 1) }
        }
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        if ip.section == 0 {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: HeaderCell.id, for: ip) as! HeaderCell
            cell.configure(count: rows.count, total: snap?.rows.count ?? 0)
            return cell
        }
        if current.kind == .calendar { return calendarCell(at: ip) }
        let r = row(at: ip)!
        switch current.kind {
        case .table:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: TableRowCell.id, for: ip) as! TableRowCell
            let last = ip.section == sections.count && ip.item == sections[ip.section - 1].shown.count - 1
            cell.configure(r, columns: columns, widths: tableLayout.widths, owner: self, last: last)
            return cell
        case .list, .calendar:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "list", for: ip) as! UICollectionViewListCell
            cell.contentConfiguration = CollectionCells.listContent(r, columns: columns, max: 3)
            cell.accessories = [.disclosureIndicator()]
            return cell
        case .gallery:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CardCell.id, for: ip) as! CardCell
            cell.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 2))
            return cell
        }
    }

    /// A table wider than the screen fades where it's clipped (your note): two
    /// gradients in the background color over the rows (a mask would show the
    /// window behind this full-screen scroll view).
    private lazy var fades: [CAGradientLayer] = [CAGradientLayer(), CAGradientLayer()]

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        placeTabBar()
        updateFades()
    }

    private var laidOutWidth: CGFloat = 0

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The text lines up with the switcher and the rows (the system margin).
        let m = max(16, collectionView.layoutMargins.left)
        let inset = UIEdgeInsets(top: 8, left: m, bottom: 14, right: m)
        if collectionView.bounds.width != laidOutWidth || textView.textContainerInset != inset {
            laidOutWidth = collectionView.bounds.width
            if textView.textContainerInset != inset { textView.textContainerInset = inset }
            textHeightMayHaveChanged()
        }
        placeTabBar()
        updateFades()
    }

    /// The text sits at the top of the content; the switcher right under it,
    /// then sticking under the navigation bar once the text scrolls away; both
    /// stay on screen when a wide table scrolls sideways. The bar floats above
    /// the keyboard while the text is edited.
    private func placeTabBar() {
        guard let cv = collectionView else { return }
        if textHeight == 0, cv.bounds.width > 0 { textHeight = measureText() }
        textView.frame = CGRect(x: cv.contentOffset.x, y: 0, width: cv.bounds.width, height: textHeight)
        let top = cv.contentOffset.y + cv.safeAreaInsets.top
        let pinned = top > textHeight
        let barFrame = CGRect(x: cv.contentOffset.x, y: max(textHeight, top), width: cv.bounds.width, height: Self.tabBarHeight)
        if tabBar.frame.size != barFrame.size { tabBar.frame = barFrame; layoutTabs() } else { tabBar.frame = barFrame }
        if pinned, !tabBar.interactions.contains(where: { $0 === tabEdge }) { tabBar.addInteraction(tabEdge) }
        if !pinned, tabBar.interactions.contains(where: { $0 === tabEdge }) { tabBar.removeInteraction(tabEdge) }
        // Past the text, the bar shows the title the text scrolled away with.
        let title = pinned ? snap?.page.displayTitle : nil
        if navigationItem.title != title { navigationItem.title = title }
        if barHost.isMade {
            let bottom = cv.contentOffset.y + cv.bounds.height - max(keyboardOverlap, cv.safeAreaInsets.bottom)
            barHost.bar.frame = CGRect(x: cv.contentOffset.x + cv.safeAreaInsets.left, y: bottom - FormattingBar.height - 4,
                                       width: cv.bounds.width - cv.safeAreaInsets.left - cv.safeAreaInsets.right, height: FormattingBar.height)
        }
    }

    private func updateFades() {
        guard let cv = collectionView else { return }
        let b = cv.bounds
        let top = max(b.minY, tableLayout.rowsTop)
        let show = current.kind == .table && b.maxY > top
        let left = show && b.minX > -cv.adjustedContentInset.left + 0.5
        let right = show && cv.contentSize.width - b.maxX > 0.5
        let bg = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
        let clear = UIColor.systemBackground.resolvedColor(with: traitCollection).withAlphaComponent(0).cgColor
        // The sideways indicator sits just under the table's bottom rule (your
        // note), not at the bottom of the screen; on a long table it reaches the
        // usual place once the last row scrolls up.
        if current.kind == .table {
            let tableBottom = tableLayout.collectionViewContentSize.height - 40 - b.minY
            // (The system adds the toolbar's inset on top of this one.)
            let inset = max(0, b.height - tableBottom - 12 - cv.adjustedContentInset.bottom)
            if abs(cv.horizontalScrollIndicatorInsets.bottom - inset) > 0.5 {
                cv.horizontalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: 16, bottom: inset, right: 16)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, f) in fades.enumerated() {
            if f.superlayer == nil { cv.layer.addSublayer(f); f.zPosition = 10 }
            let w: CGFloat = 20
            f.frame = CGRect(x: i == 0 ? b.minX : b.maxX - w, y: top, width: w, height: max(0, b.maxY - top))
            f.startPoint = CGPoint(x: 0, y: 0.5)
            f.endPoint = CGPoint(x: 1, y: 0.5)
            f.colors = i == 0 ? [bg, clear] : [clear, bg]
            f.isHidden = !(i == 0 ? left : right)
        }
        CATransaction.commit()
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt ip: IndexPath) {
        collectionView.deselectItem(at: ip, animated: true)
        if ip.section == 0 { return }
        if current.kind == .calendar {
            if let r = row(at: ip) { open(r.id) } else if ip.item == 1 + dayRows.count { newRow(dated: selectedDay) }
            return
        }
        guard current.kind != .table, let id = row(at: ip)?.id else { return }
        guard current.kind == .gallery else { return open(id) }
        // A card opens into its page and the back swipe shrinks it into the
        // card again, with the finger's speed (stock zoom, wave.md candidate 7).
        let vc = PageRouter.controller(for: id)
        vc.preferredTransition = .zoom { [weak self] _ in
            guard let self, self.current.kind == .gallery, let ip = self.indexPaths(where: { $0.id == id }).first else { return nil }
            return self.collectionView.cellForItem(at: ip)
        }
        navigationController?.pushViewController(vc, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool {
        current.kind != .table && ip.section >= 1 && !(current.kind == .calendar && ip.item == 0)
    }

    // MARK: - Calendar (2-3)

    /// A new chosen day (or month): the grid updates in place, the day's rows
    /// under it are swapped without moving the grid.
    private func selectDay(_ iso: String, cell: CalendarMonthCell?) {
        let before = dayRows.count
        selectedDay = iso
        followWeekStart()
        cell?.configure(month: month, byDay: byDay, selected: iso)
        let after = dayRows.count
        UIView.performWithoutAnimation {
            collectionView.performBatchUpdates {
                collectionView.deleteItems(at: (1...(before + 1)).map { IndexPath(item: $0, section: 1) })
                collectionView.insertItems(at: (1...(after + 1)).map { IndexPath(item: $0, section: 1) })
            }
        }
    }

    /// The month keeps the week start of the setting (Settings ▸ Journal).
    private func followWeekStart() {
        let first = CollectionSupport.firstWeekday()
        if month.firstWeekday != first { month = MonthGrid(year: month.year, month: month.month, firstWeekday: first) }
    }

    private func calendarCell(at ip: IndexPath) -> UICollectionViewCell {
        if ip.item == 0 {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CalendarMonthCell.id, for: ip) as! CalendarMonthCell
            followWeekStart()
            cell.configure(month: month, byDay: byDay, selected: selectedDay)
            cell.onPick = { [weak self, weak cell] iso in
                guard let self else { return }
                // A neighbouring month's day: go to its month.
                if !self.month.contains(iso) { self.month = MonthGrid.containing(iso, firstWeekday: self.month.firstWeekday) }
                self.selectDay(iso, cell: cell)
            }
            cell.onMonth = { [weak self, weak cell] delta in
                guard let self else { return }
                self.month = self.month.adding(months: delta)
                // The chosen day follows: today in its month, else the 1st.
                self.selectDay(self.month.defaultDay(today: DailyNotes.today()), cell: cell)
            }
            cell.onToday = { [weak self, weak cell] in
                guard let self else { return }
                self.month = MonthGrid.containing(DailyNotes.today(), firstWeekday: self.month.firstWeekday)
                self.selectDay(DailyNotes.today(), cell: cell)
            }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "list", for: ip) as! UICollectionViewListCell
        var c = UIListContentConfiguration.subtitleCell()
        if let r = row(at: ip) {
            c = CollectionCells.listContent(r, columns: columns, max: 2)
            cell.accessories = [.disclosureIndicator()]
        } else {
            // New: a row dated the chosen day.
            c = UIListContentConfiguration.cell()
            c.text = "New Page"
            c.textProperties.color = .tintColor
            c.image = UIImage(systemName: "plus")
            c.imageProperties.tintColor = .tintColor
            cell.accessories = []
            cell.accessibilityHint = "Adds a page dated \(selectedDay)"
        }
        cell.contentConfiguration = c
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at ip: IndexPath) -> UICollectionReusableView {
        if kind == TableGridLayout.groupHeader || kind == UICollectionView.elementKindSectionHeader {
            let v = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: GroupHeaderView.id, for: ip) as! GroupHeaderView
            let s = ip.section - 1
            guard s >= 0, s < sections.count, let group = sections[s].group else { return v }
            // The list's headers line up with its inset rows' text; the others with the margin.
            // (A gallery's section is already inset to the tiles' edge.)
            v.inset = current.kind == .list ? collectionView.layoutMargins.left + 20 : current.kind == .gallery ? 0 : collectionView.layoutMargins.left
            v.configure(group, folded: sections[s].folded, onToggle: { [weak self] in self?.toggleFold(group.id) },
                        onAdd: { [weak self] in self?.newRow(in: group) })
            return v
        }
        let v = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TableHeaderRow.id, for: ip) as! TableHeaderRow
        // Opaque: pinned under the tabs, the rows scroll under it.
        v.backgroundColor = .systemBackground
        v.configure(columns: columns, widths: tableLayout.widths, sort: current.sort,
                    onTap: { [weak self] key in self?.headerTapped(key) }, menu: { [weak self] key in self?.headerMenu(key) })
        return v
    }

    /// A header tap sorts by that column (again: the other way); its menu edits the property.
    private func headerTapped(_ key: String) {
        guard let snap else { return }
        var v = current
        v.toggleSort(key)
        CollectionSupport.save(v, in: snap.context)
    }

    private func headerMenu(_ key: String) -> UIMenu? {
        guard let snap, let def = snap.schema.first(where: { $0.key == key }) else { return nil }
        return CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, in: snap.context, view: current, ask: asker), title: def.name)
    }
}

extension CollectionViewController: CollectionTableOwner {
    var tableColumns: [PropDef] { columns }
    var sectionRowCounts: [Int] { sections.map(\.shown.count) }
    var collectionContext: CollectionContext? { snap?.context }
    var columnHeaderPin: CGFloat { Self.tabBarHeight }

    func ask(_ prompt: CollectionSupport.Prompt, done: @escaping (String) -> Void) { CollectionSupport.ask(prompt, from: self, done: done) }

    func pickDate(_ iso: String?, done: @escaping (String?) -> Void) {
        presentFitting(DateSheet(iso: iso, done: done))
    }

    func pickPages(_ title: String, chosen: [PageRef], done: @escaping ([PageRef]) -> Void) {
        PageLinkSheet.present(from: self, title: title, chosen: chosen, multiple: true, done: done)
    }
}

/// What the table's layout asks of the collection screen (the rows ask `CollectionCellOwner`).
@MainActor protocol CollectionTableOwner: CollectionCellOwner {
    /// Section 0's height: the text, the view tabs and the count.
    var headerHeight: CGFloat { get }
    var tableColumns: [PropDef] { get }
    /// Rows shown in each section after section 0 (a folded group: 0).
    var sectionRowCounts: [Int] { get }
    /// Whether each section has a group header row.
    var isGrouped: Bool { get }
    /// How far under the top of the visible area the column header pins
    /// once scrolled past: the view tabs' height (S-21).
    var columnHeaderPin: CGFloat { get }
}

// MARK: - Table layout

/// The table on iPhone: rows as wide as their columns (wider than the screen
/// scrolls sideways), the page header pinned to the left edge, the column
/// header as a supplementary row. A plain `UICollectionViewLayout`, because
/// compositional layouts don't scroll in two directions.
final class TableGridLayout: UICollectionViewLayout {
    weak var owner: (any CollectionTableOwner)?
    static let header = "columns"
    /// A group's header row (M6-2), pinned to the screen's left edge like the text.
    static let groupHeader = "group"
    let rowHeight: CGFloat = 44
    /// The system's side margin, so the table lines up with the large title.
    var margin: CGFloat { collectionView?.layoutMargins.left ?? 16 }
    private(set) var widths: [CGFloat] = []
    private var headerHeight: CGFloat = 120
    private var top: UICollectionViewLayoutAttributes?
    private var columnHeader: UICollectionViewLayoutAttributes?
    /// Rows and group headers, top to bottom (uniform height, so a visible
    /// range is a slice).
    private var items: [UICollectionViewLayoutAttributes] = []
    private var cells: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var groupHeaders: [Int: UICollectionViewLayoutAttributes] = [:]
    private var bottom: CGFloat = 0

    var tableWidth: CGFloat { widths.reduce(0, +) }
    /// Where the column header starts (the fades cover from here down).
    var rowsTop: CGFloat { headerHeight }

    /// A vertical scroll moves only the pinned column header (S-21): its
    /// invalidation says so, and `prepare` then places that one view.
    private final class Context: UICollectionViewLayoutInvalidationContext {
        var pinOnly = false
    }
    override class var invalidationContextClass: AnyClass { Context.self }
    private var needsPrepare = true

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        if (context as? Context)?.pinOnly != true { needsPrepare = true }
        super.invalidateLayout(with: context)
    }

    /// The column header's y: at its place under the count, or pinned under
    /// the view tabs once that has scrolled past.
    private func columnHeaderY(offset: CGFloat) -> CGFloat {
        guard let cv = collectionView else { return headerHeight }
        return max(headerHeight, offset + cv.safeAreaInsets.top + (owner?.columnHeaderPin ?? 0))
    }

    override func prepare() {
        super.prepare()
        guard let cv = collectionView, let owner else { return }
        guard needsPrepare else {
            columnHeader?.frame.origin.y = columnHeaderY(offset: cv.contentOffset.y)
            return
        }
        needsPrepare = false
        // Fill the screen when the columns are narrower than it.
        widths = CollectionCells.tableWidths(owner.tableColumns, available: cv.bounds.width - 2 * margin)
        let header = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        headerHeight = owner.headerHeight
        header.frame = CGRect(x: cv.contentOffset.x, y: 0, width: cv.bounds.width, height: headerHeight)
        header.zIndex = 2
        top = header
        let columns = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.header, with: IndexPath(item: 0, section: 1))
        columns.frame = CGRect(x: margin, y: columnHeaderY(offset: cv.contentOffset.y), width: tableWidth, height: rowHeight)
        // Over the rows and the group headers that scroll under it.
        columns.zIndex = 5
        columnHeader = columns
        items = []
        cells = [:]
        groupHeaders = [:]
        var y = headerHeight + rowHeight
        for (s, count) in owner.sectionRowCounts.enumerated() {
            if owner.isGrouped {
                let h = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.groupHeader, with: IndexPath(item: 0, section: s + 1))
                h.frame = CGRect(x: cv.contentOffset.x, y: y, width: cv.bounds.width, height: rowHeight)
                h.zIndex = 1
                items.append(h)
                groupHeaders[s + 1] = h
                y += rowHeight
            }
            for i in 0..<count {
                let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: s + 1))
                a.frame = CGRect(x: margin, y: y, width: tableWidth, height: rowHeight)
                items.append(a)
                cells[a.indexPath] = a
                y += rowHeight
            }
        }
        bottom = y
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: tableWidth + 2 * margin, height: bottom + 40)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let cv = collectionView else { return nil }
        var result: [UICollectionViewLayoutAttributes] = []
        if let h = top {
            h.frame.origin.x = cv.contentOffset.x + cv.adjustedContentInset.left
            if h.frame.intersects(rect) { result.append(h) }
        }
        if let columnHeader, columnHeader.frame.intersects(rect) { result.append(columnHeader) }
        // Uniform rows: only the visible range.
        let start = headerHeight + rowHeight
        let first = max(0, Int((rect.minY - start) / rowHeight))
        let last = min(items.count - 1, Int((rect.maxY - start) / rowHeight) + 1)
        if first <= last {
            for a in items[first...last] {
                if a.representedElementCategory == .supplementaryView { a.frame.origin.x = cv.contentOffset.x }
                if a.frame.intersects(rect) { result.append(a) }
            }
        }
        return result
    }

    override func layoutAttributesForItem(at ip: IndexPath) -> UICollectionViewLayoutAttributes? {
        ip.section == 0 ? top : cells[ip]
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at ip: IndexPath) -> UICollectionViewLayoutAttributes? {
        kind == Self.groupHeader ? groupHeaders[ip.section] : columnHeader
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let cv = collectionView else { return false }
        if newBounds.width != cv.bounds.width || newBounds.minX != cv.bounds.minX { return true }
        // Vertically: only while the column header is (or was) pinned.
        guard let columnHeader else { return false }
        return abs(columnHeaderY(offset: newBounds.minY) - columnHeader.frame.minY) > 0.01
    }

    override func invalidationContext(forBoundsChange newBounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        guard let cv = collectionView, let c = context as? Context,
              newBounds.width == cv.bounds.width, newBounds.minX == cv.bounds.minX else { return context }
        c.pinOnly = true
        c.invalidateSupplementaryElements(ofKind: Self.header, at: [IndexPath(item: 0, section: 1)])
        return c
    }
}

// MARK: - Cells

/// Section 0: room for the page's text and the switcher (both laid over it
/// by the controller), then the row count.
private final class HeaderCell: UICollectionViewCell {
    static let id = "header"
    private let count = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        count.font = .preferredFont(forTextStyle: .footnote)
        count.textColor = .tertiaryLabel
        count.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(count)
        NSLayoutConstraint.activate([
            count.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            count.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            count.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(count n: Int, total: Int) {
        count.text = n == total ? (n == 1 ? "1 page" : "\(n) pages") : "\(n) of \(total) pages"
    }
}
