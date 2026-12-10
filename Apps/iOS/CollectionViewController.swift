import UIKit
import BitKit
import BitTextKit

/// A collection page on iPhone: its own screen, like a list in
/// Reminders. The page's text on top, live, then the views as tabs
/// under it, then the rows in the chosen view; the bottom toolbar sorts,
/// filters and adds (stock menus):
///
/// - **Table:** the print grid look (booktabs rules, a semibold header), as
///   wide as its columns, scrolling sideways; a tap on a title opens the
///   page, every other cell edits in place with the stock control for its type.
/// - **List:** a stock inset-grouped list (title, three properties).
/// - **Gallery:** a compositional grid of cards (first image or first lines).
/// - **Calendar:** a month (`CalendarMonthCell`), then the chosen day's rows.
final class CollectionViewController: UICollectionViewController {

    let collectionId: String
    var snap: CollectionSnapshot?
    private var rows: [CollectionRow] = []
    /// The rows in sections: one per group of a grouped view, else one
    /// without a header. Collection view section `n + 1` is `sections[n]`.
    var sections: [Section] = []
    struct Section {
        var group: CollectionGroup?
        var rows: [CollectionRow]
        var folded: Bool
        var shown: [CollectionRow] { folded ? [] : rows }
    }
    var isGrouped: Bool { sections.first?.group != nil }
    var current = CollectionView(kind: .table)
    var columns: [PropDef] = []
    /// The bars' items, made once (`makeBars`).
    var bars: CollectionBarItems?
    private var observation: StoreObservation?
    private var thumbnailObserver: NSObjectProtocol?
    private let tableLayout = TableGridLayout()
    private var layoutKind: CollectionView.Kind?
    /// The views (your note: the stock control, its thumb sliding): made once,
    /// owned here and pinned under the navigation bar, outside the reloaded
    /// content, so nothing reconfigures it while it animates.
    let tabs = UISegmentedControl(items: CollectionView.Kind.allCases.map(\.title))
    /// The views' ids, in the tabs' order (named views, several of a kind).
    var tabIds: [String] = []
    /// More than three views: the tabs size to their titles and scroll sideways.
    let tabScroll = UIScrollView()
    let tabBar = LayoutReportingView()
    /// The tabs live in the navigation bar's bottom palette (`NavigationPalette`),
    /// pinned under the title with the bar's glass; without it they sit under
    /// the text in the content and stick under the bar by hand.
    private(set) var tabsInPalette = false
    /// The soft scroll edge reaches under the switcher only while it sticks.
    private let tabEdge = UIScrollEdgeElementContainerInteraction()
    static let tabBarHeight: CGFloat = 48
    // Calendar: the month shown, the chosen day, rows by day.
    private var month = MonthGrid.containing(DailyNotes.today(), firstWeekday: CollectionSupport.firstWeekday())
    private var selectedDay = DailyNotes.today()
    private var byDay: [String: [CollectionRow]] = [:]
    private var dateDef: PropDef?
    var dayRows: [CollectionRow] { byDay[selectedDay] ?? [] }
    /// The page's text (your call: the collection screen is the page):
    /// a live editor at the top of the content, made once and kept here (not
    /// in a cell), saving through the editor's path.
    let textView = BitTextView(theme: .iPhone)
    var session: PageSession?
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
    var headerHeight: CGFloat { textHeight + (tabsInPalette ? 0 : Self.tabBarHeight) + Self.countHeight }

    init(collectionId: String) {
        self.collectionId = collectionId
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        // The page's own title line is the title (as in the editor).
        navigationItem.largeTitleDisplayMode = .never
        hidesBottomBarWhenPushed = false
        // Writing happens here too: the bar stays put while the caret scrolls the content.
        navigationItem.navigationBarMinimization = .never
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
        tabsInPalette = NavigationPalette.install(tabBar, height: Self.tabBarHeight, in: navigationItem)
        if tabsInPalette {
            tabBar.onLayout = { [weak self] in self?.layoutTabs() }
        } else {
            tabBar.layer.zPosition = 20
            tabEdge.scrollView = collectionView
            tabEdge.edge = .top
            collectionView.addSubview(tabBar)
        }
        configureText()
        bars = makeBars()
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
        showToolbar(true, animated: animated)
    }

    /// The next screen says whether it has a toolbar (hiding it here too
    /// toggled it twice on a push to a day, and on a cancelled back swipe).
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session?.save()
    }

    deinit {
        MainActor.assumeIsolated { session?.close() }
    }

    // MARK: - The page's text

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
            self?.navigationController?.showDay(iso)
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
            // The content's soft edge reaches under the floating buttons, as in the editor.
            let edge = UIScrollEdgeElementContainerInteraction()
            edge.scrollView = collectionView
            edge.edge = .bottom
            barHost.bar.addInteraction(edge)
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

    func apply(_ new: CollectionSnapshot?) {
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
        updateBars()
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
            c.image = UIImage(named: "bit.empty")
            c.text = "No Pages"
            c.secondaryText = "Each page you add here is a row, with its own properties."
            var b = UIButton.Configuration.borderedProminent()
            b.title = "New Page"
            c.button = b
            c.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.newRow() }
            contentUnavailableConfiguration = c
        } else {
            var c = UIContentUnavailableConfiguration.search()
            c.image = UIImage(named: "bit.search")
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

    /// The scroll edge effect lives in a container among the collection view's own
    /// subviews, and the page's text sits over the rows (zPosition 10), so it slid
    /// under the bar sharp while the rows blurred. The container goes over the text
    /// and the stuck tabs (25), under the formatting bar (30). Found by its edge
    /// views' class name; without them nothing changes. (Made with the bars, after
    /// the first layout: looked for as the content moves, until found.)
    private func raiseEdgeEffects() {
        guard let cv = collectionView, raisedEdges.anyObject == nil else { return }
        for v in cv.subviews where v.subviews.contains(where: { String(describing: type(of: $0)).hasSuffix("ScrollEdgeEffectView") }) {
            v.layer.zPosition = 25
            raisedEdges.add(v)
        }
    }
    private let raisedEdges = NSHashTable<UIView>.weakObjects()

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
        if !tabsInPalette {
            let barFrame = CGRect(x: cv.contentOffset.x, y: max(textHeight, top), width: cv.bounds.width, height: Self.tabBarHeight)
            if tabBar.frame.size != barFrame.size { tabBar.frame = barFrame; layoutTabs() } else { tabBar.frame = barFrame }
            if pinned, !tabBar.interactions.contains(where: { $0 === tabEdge }) { tabBar.addInteraction(tabEdge) }
            if !pinned, tabBar.interactions.contains(where: { $0 === tabEdge }) { tabBar.removeInteraction(tabEdge) }
        }
        raiseEdgeEffects()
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

    // MARK: - Calendar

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
        // The table layout's column header: the only other kind these layouts emit (registered in viewDidLoad).
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TableHeaderRow.id, for: ip)
        guard kind == TableGridLayout.header, let v = view as? TableHeaderRow else {
            assertionFailure("supplementary kind \(kind) has no view")
            return view
        }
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
