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
        tableLayout.owner = self
        tabs.addAction(UIAction { [weak self] _ in
            guard let self, self.tabs.selectedSegmentIndex >= 0 else { return }
            let kind = CollectionView.Kind.allCases[self.tabs.selectedSegmentIndex]
            // After the control's own turn: its slide starts first.
            DispatchQueue.main.async { self.switchTo(kind) }
        }, for: .valueChanged)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        tabBar.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: tabBar.layoutMarginsGuide.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: tabBar.layoutMarginsGuide.trailingAnchor),
            tabs.centerYAnchor.constraint(equalTo: tabBar.centerYAnchor),
            tabs.heightAnchor.constraint(equalToConstant: 32),
        ])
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
                let paths = self.rows.enumerated().filter { $0.element.firstImage == src }.map { IndexPath(item: $0.offset, section: 1) }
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
        collectionView.addSubview(textView)
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.textHeightMayHaveChanged()
        }
        PageHost.wire(textView, in: self, openPage: { [weak self] id in self?.open(id) }, openDate: { [weak self] iso in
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
        textView.setPage(font: page.font.flatMap(PageFont.init(rawValue:)) ?? .sfPro)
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
        collectionView.contentInset.bottom = max(0, keyboardOverlap - collectionView.safeAreaInsets.bottom) + barSpace
        setBarVisible(showsBar)
        DispatchQueue.main.async { self.revealCaret() }
    }

    private func revealCaret() {
        guard textView.isFirstResponder, let r = textView.selectedTextRange else { return }
        let caret = textView.caretRect(for: r.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        collectionView.scrollRectToVisible(collectionView.convert(caret, from: textView).insetBy(dx: 0, dy: -16), animated: true)
    }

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
        let index = CollectionView.Kind.allCases.firstIndex(of: current.kind) ?? 0
        if tabs.selectedSegmentIndex != index { tabs.selectedSegmentIndex = index }
        rows = CollectionQuery.apply(current, schema: new.schema, rows: new.rows)
        columns = current.columns(new.schema)
        dateDef = current.kind == .calendar ? CollectionQuery.calendarDate(current, schema: new.schema) : nil
        byDay = dateDef == nil ? [:] : CollectionQuery.byDay(current, schema: new.schema, rows: new.rows)
        navigationItem.backButtonTitle = new.page.displayTitle
        navigationItem.backButtonDisplayMode = .minimal
        configureBars()
        // A list is inset-grouped: the whole screen takes its background.
        collectionView.backgroundColor = current.kind == .list ? .systemGroupedBackground : .systemBackground
        if layoutKind != current.kind {
            layoutKind = current.kind
            collectionView.setCollectionViewLayout(layout(for: current.kind), animated: false)
            // A new view starts at its left edge (the list/gallery left a stale sideways offset).
            collectionView.contentOffset.x = -collectionView.adjustedContentInset.left
            updateFades()
        }
        tableLayout.invalidateLayout()
        collectionView.reloadData()
        setNeedsUpdateContentUnavailableConfiguration()
    }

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
            if kind == .list {
                var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
                config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.swipeActions(ip) }
                return NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
            }
            // Gallery: two cards a row (three when there's room).
            let perRow = env.container.effectiveContentSize.width > 600 ? 3 : 2
            // Tiles 14 pt apart, edges on the system margins (with the large title).
            let edge = self?.collectionView.layoutMargins.left ?? 16
            let width = env.container.effectiveContentSize.width - 2 * edge
            let tileWidth = ((width - 14 * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(tileWidth), heightDimension: .absolute(CardCell.height(width: tileWidth))))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(CardCell.height(width: tileWidth))),
                                                           subitems: Array(repeating: item, count: perRow))
            group.interItemSpacing = .fixed(14)
            let s = NSCollectionLayoutSection(group: group)
            s.interGroupSpacing = 18
            s.contentInsets = .init(top: 4, leading: edge, bottom: 24, trailing: edge)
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
        let filter = UIBarButtonItem(image: UIImage(systemName: view.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"),
                                     menu: CollectionSupport.uiMenu(CollectionSupport.filterMenu(ctx, view: view), title: "Filter"))
        filter.accessibilityLabel = CollectionSupport.filterTitle(view)
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.newRow() })
        add.accessibilityLabel = "New Page"
        // The views are tabs under the title (visible, one tap); the toolbar sorts, filters and adds.
        toolbarItems = [sort, filter, .flexibleSpace(), add]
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

        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            CollectionSupport.uiMenu(CollectionSupport.addPropertyMenu(ctx, ask: asker), title: "Add Property"),
            UIMenu(title: "Properties", image: UIImage(systemName: "list.bullet.rectangle"), children: snap.schema.map { def in
                CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, in: ctx, view: view, ask: asker), title: def.name)
            } + CollectionSupport.hiddenMenu(ctx, view: view).map { item in
                UIAction(title: item.title, image: item.symbol.flatMap(UIImage.init(systemName:))) { _ in item.action?() }
            }),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.showSettings() },
                UIAction(title: "Export as CSV", image: UIImage(systemName: "tablecells")) { [weak self] _ in self?.exportCSV() },
                UIAction(title: "Turn into Page", image: UIImage(systemName: "doc")) { [weak self] _ in
                    guard let self else { return }
                    let id = self.collectionId
                    CollectionSupport.write { try await $0.setCollection(id, false) }
                    self.navigationController?.setViewControllers((self.navigationController?.viewControllers.dropLast() ?? []) + [EditorViewController(pageId: id)], animated: false)
                },
            ]),
        ]))
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in self?.showSettings() })
        aa.accessibilityLabel = "Page settings"
        navigationItem.rightBarButtonItems = [more, aa]
    }

    /// A view tab: that kind's view becomes the one this device shows.
    private func switchTo(_ kind: CollectionView.Kind) {
        guard let snap else { return }
        CollectionSupport.switchView(to: kind, in: snap.context)
        apply(snap)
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

    private func newRow(dated day: String? = nil) {
        let id = collectionId
        let starting = snap.map { CollectionQuery.newRowProps(current, schema: $0.schema, dated: day) } ?? [:]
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
        guard ip.section == 1 else { return nil }
        if current.kind == .calendar {
            let i = ip.item - 1
            return i >= 0 && i < dayRows.count ? dayRows[i] : nil
        }
        return ip.item < rows.count ? rows[ip.item] : nil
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

    override func numberOfSections(in collectionView: UICollectionView) -> Int { 2 }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if section == 0 { return 1 }
        if current.kind == .calendar { return dateDef == nil ? 0 : 1 + dayRows.count + 1 }
        return rows.count
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        if ip.section == 0 {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: HeaderCell.id, for: ip) as! HeaderCell
            cell.configure(count: rows.count, total: snap?.rows.count ?? 0)
            return cell
        }
        if current.kind == .calendar { return calendarCell(at: ip) }
        let r = rows[ip.item]
        switch current.kind {
        case .table:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: TableRowCell.id, for: ip) as! TableRowCell
            cell.configure(r, columns: columns, widths: tableLayout.widths, owner: self, last: ip.item == rows.count - 1)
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
        tabBar.frame = CGRect(x: cv.contentOffset.x, y: max(textHeight, top), width: cv.bounds.width, height: Self.tabBarHeight)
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

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateFades()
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
        guard current.kind != .table, ip.item < rows.count else { return }
        let id = rows[ip.item].id
        guard current.kind == .gallery else { return open(id) }
        // A card opens into its page and the back swipe shrinks it into the
        // card again, with the finger's speed (stock zoom, wave.md candidate 7).
        let vc = PageRouter.controller(for: id)
        vc.preferredTransition = .zoom { [weak self] _ in
            guard let self, self.current.kind == .gallery, let i = self.rows.firstIndex(where: { $0.id == id }) else { return nil }
            return self.collectionView.cellForItem(at: IndexPath(item: i, section: 1))
        }
        navigationController?.pushViewController(vc, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool {
        current.kind != .table && ip.section == 1 && !(current.kind == .calendar && ip.item == 0)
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
        let v = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: TableHeaderRow.id, for: ip) as! TableHeaderRow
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
    var rowCount: Int { rows.count }
    var collectionContext: CollectionContext? { snap?.context }

    func ask(_ prompt: CollectionSupport.Prompt, done: @escaping (String) -> Void) { CollectionSupport.ask(prompt, from: self, done: done) }

    func pickDate(_ iso: String?, done: @escaping (String?) -> Void) {
        presentFitting(DateSheet(iso: iso, done: done))
    }
}

/// What the table's layout asks of the collection screen (the rows ask `CollectionCellOwner`).
@MainActor protocol CollectionTableOwner: CollectionCellOwner {
    /// Section 0's height: the text, the view tabs and the count.
    var headerHeight: CGFloat { get }
    var tableColumns: [PropDef] { get }
    var rowCount: Int { get }
}

// MARK: - Table layout

/// The table on iPhone: rows as wide as their columns (wider than the screen
/// scrolls sideways), the page header pinned to the left edge, the column
/// header as a supplementary row. A plain `UICollectionViewLayout`, because
/// compositional layouts don't scroll in two directions.
final class TableGridLayout: UICollectionViewLayout {
    weak var owner: (any CollectionTableOwner)?
    static let header = "columns"
    let rowHeight: CGFloat = 44
    /// The system's side margin, so the table lines up with the large title.
    var margin: CGFloat { collectionView?.layoutMargins.left ?? 16 }
    private(set) var widths: [CGFloat] = []
    private var headerHeight: CGFloat = 120
    private var cache: [UICollectionViewLayoutAttributes] = []
    private var columnHeader: UICollectionViewLayoutAttributes?

    var tableWidth: CGFloat { widths.reduce(0, +) }
    /// Where the column header starts (the fades cover from here down).
    var rowsTop: CGFloat { headerHeight }

    override func prepare() {
        super.prepare()
        guard let cv = collectionView, let owner else { return }
        collectionView?.register(TableHeaderRow.self, forSupplementaryViewOfKind: Self.header, withReuseIdentifier: TableHeaderRow.id)
        // Fill the screen when the columns are narrower than it.
        widths = CollectionCells.tableWidths(owner.tableColumns, available: cv.bounds.width - 2 * margin)
        let header = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        headerHeight = owner.headerHeight
        header.frame = CGRect(x: cv.contentOffset.x, y: 0, width: cv.bounds.width, height: headerHeight)
        header.zIndex = 2
        cache = [header]
        let columns = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.header, with: IndexPath(item: 0, section: 1))
        columns.frame = CGRect(x: margin, y: headerHeight, width: tableWidth, height: rowHeight)
        columnHeader = columns
        for i in 0..<owner.rowCount {
            let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: 1))
            a.frame = CGRect(x: margin, y: headerHeight + rowHeight * CGFloat(i + 1), width: tableWidth, height: rowHeight)
            cache.append(a)
        }
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: tableWidth + 2 * margin, height: headerHeight + rowHeight * CGFloat((owner?.rowCount ?? 0) + 1) + 40)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let cv = collectionView else { return nil }
        var result: [UICollectionViewLayoutAttributes] = []
        if let h = cache.first {
            h.frame.origin.x = cv.contentOffset.x + cv.adjustedContentInset.left
            if h.frame.intersects(rect) { result.append(h) }
        }
        if let columnHeader, columnHeader.frame.intersects(rect) { result.append(columnHeader) }
        // Rows are uniform: only the visible range.
        let first = max(1, Int((rect.minY - headerHeight) / rowHeight))
        let last = min(cache.count - 1, Int((rect.maxY - headerHeight) / rowHeight) + 1)
        if first <= last { result += cache[first...last].filter { $0.frame.intersects(rect) } }
        return result
    }

    override func layoutAttributesForItem(at ip: IndexPath) -> UICollectionViewLayoutAttributes? {
        ip.section == 0 ? cache.first : (ip.item + 1 < cache.count ? cache[ip.item + 1] : nil)
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at ip: IndexPath) -> UICollectionViewLayoutAttributes? { columnHeader }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let cv = collectionView else { return false }
        return newBounds.width != cv.bounds.width || newBounds.minX != cv.bounds.minX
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
