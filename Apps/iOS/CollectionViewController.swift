import UIKit
import BitKit
import BitTextKit

/// A collection page on iPhone (M4, D9): its own screen, like a list in
/// Reminders. The page's title and the start of its text on top (tap to edit
/// the text), then the rows in one of three views, switched, sorted and
/// filtered from the bottom toolbar (stock menus):
///
/// - **Table:** the M3 grid look (booktabs rules, a semibold header), as
///   wide as its columns, scrolling sideways; a tap on a title opens the
///   page, every other cell edits in place with the stock control for its type.
/// - **List:** a stock inset-grouped list (title, two properties).
/// - **Gallery:** a compositional grid of cards (first image or first lines).
final class CollectionViewController: UICollectionViewController, BitTextViewCompletionDelegate {

    let collectionId: String
    private var snap: CollectionSnapshot?
    private var rows: [CollectionRow] = []
    private var current = CollectionView(kind: .table)
    private var columns: [PropDef] = []
    private var observation: StoreObservation?
    private var thumbnailObserver: NSObjectProtocol?
    private let tableLayout = TableGridLayout()
    /// The kind the collection view is laid out for.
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
    private var month = MonthGrid.containing(DailyNotes.today(), firstWeekday: JournalSettings.firstWeekday)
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
    private lazy var bar = FormattingBar()
    private var barReady = false
    private var keyboardOverlap: CGFloat = 0
    private var completionItems: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    /// The row count under the switcher.
    private static let countHeight: CGFloat = 26
    private static let benchmarking = UserDefaults.standard.integer(forKey: "BitSeedCollection") > 0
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

    private let created = CACurrentMediaTime()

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
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.completionDelegate = self
        textView.layer.zPosition = 10
        collectionView.addSubview(textView)
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.textHeightMayHaveChanged()
        }
        textView.callbacks.openPage = { [weak self] id in self?.open(id) }
        textView.callbacks.openDate = { [weak self] iso in
            Task { @MainActor in
                guard let page = try? await App.store.dailyPage(iso) else { return }
                self?.open(page.id)
            }
        }
        textView.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        textView.callbacks.editTable = { [weak self] table, save in
            let nav = UINavigationController(rootViewController: TableEditorController(table: table, save: save))
            nav.sheetPresentationController?.detents = [.medium(), .large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            self?.present(nav, animated: true)
        }
        textView.makeEmbed = { [weak self] id, view in
            let v = EmbeddedCollectionView(collectionId: id, view: view)
            v.onOpen = { id in self?.open(id) }
            return v
        }
        let session = PageSession(pageId: collectionId, textView: textView)
        session.pageChanged = { [weak self] page in self?.textPageChanged(page) }
        self.session = session
        textPageChanged(session.page)
        NotificationCenter.default.addObserver(forName: .bitSaveNow, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.session?.save() }
        }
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
        var theme = textView.engine.theme
        theme.font = page.font.flatMap(PageFont.init(rawValue:)) ?? .sfPro
        if theme != textView.engine.theme { textView.engine.theme = theme }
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
        let t0 = CACurrentMediaTime()
        placeTabBar()
        collectionView.collectionViewLayout.invalidateLayout()
        if current.kind == .table { tableLayout.invalidateLayout() }
        if Self.benchmarking {
            collectionView.layoutIfNeeded()
            let line = "collection text height change, \(rows.count) rows, \(current.kind.rawValue): relayout \(String(format: "%.1f", (CACurrentMediaTime() - t0) * 1000)) ms"
            benchLog(line)
        }
    }

    private func keyboardMoved(_ end: CGRect) {
        guard let window = collectionView.window else { return }
        let frame = collectionView.convert(collectionView.bounds, to: window)
        keyboardOverlap = end == .zero ? 0 : max(0, frame.maxY - end.minY)
        let barSpace: CGFloat = textView.isFirstResponder && keyboardOverlap > 0 ? FormattingBar.height + 4 : 0
        // The toolbar's inset is the system's; the keyboard's covers it.
        collectionView.contentInset.bottom = max(0, keyboardOverlap - collectionView.safeAreaInsets.bottom) + barSpace
        setBarVisible(textView.isFirstResponder && keyboardOverlap > 0)
        DispatchQueue.main.async { self.revealCaret() }
    }

    private func revealCaret() {
        guard textView.isFirstResponder, let r = textView.selectedTextRange else { return }
        let caret = textView.caretRect(for: r.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        collectionView.scrollRectToVisible(collectionView.convert(caret, from: textView).insetBy(dx: 0, dy: -16), animated: true)
    }

    private func setBarVisible(_ show: Bool) {
        if show && !barReady {
            barReady = true
            bar.textView = textView
            bar.showsAttach = false
            bar.onPick = { [weak self] item in self?.accept(item) }
            bar.layer.zPosition = 30
            collectionView.addSubview(bar)
        }
        guard barReady else { return }
        if show { bar.isHidden = false }
        placeTabBar()
        UIView.animate(withDuration: 0.2, animations: { self.bar.alpha = show ? 1 : 0 }) { _ in
            if !show && self.bar.alpha == 0 { self.bar.isHidden = true }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if startEditingTitle {
            startEditingTitle = false
            textView.becomeFirstResponder()
            let end = (textView.text as NSString).range(of: "\n").location
            textView.selectedRange = NSRange(location: end == NSNotFound ? (textView.text as NSString).length : end, length: 0)
        }
        if Self.benchmarking {
            benchLog("collection \(rows.count) rows, \(current.kind.rawValue): open to appeared \(Int((CACurrentMediaTime() - created) * 1000)) ms")
        }
    }

    // MARK: - Data

    private func apply(_ new: CollectionSnapshot?) {
        guard let new else {
            navigationController?.popViewController(animated: true)
            return
        }
        snap = new
        current = CollectionSupport.currentView(new)
        let index = CollectionView.Kind.allCases.firstIndex(of: current.kind) ?? 0
        if tabs.selectedSegmentIndex != index { tabs.selectedSegmentIndex = index }
        rows = CollectionQuery.apply(current, schema: new.schema, rows: new.rows)
        columns = CollectionSupport.columns(new, view: current)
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
            c.buttonProperties.primaryAction = UIAction { _ in
                CollectionSupport.saveSchema(snap.schema + [PropDef(name: "Date", type: .date)], in: snap)
            }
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
                CollectionSupport.save(v, in: snap)
            }
            contentUnavailableConfiguration = c
        }
    }

    /// Touch and hold a row (any view): open it, or move it to the trash.
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let r = row(at: ip) else { return nil }
        return UIContextMenuConfiguration(identifier: r.id as NSString, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "Open", image: UIImage(systemName: "doc.text")) { _ in self?.open(r.id) },
                UIAction(title: "Move to Trash", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                    Task { try? await App.store.trash(r.id) }
                },
            ])
        }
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
        let view = current
        let kinds = CollectionView.Kind.allCases.map { kind in
            UIAction(title: kind.title, image: UIImage(systemName: kind.symbol), state: kind == view.kind ? .on : .off) { [weak self] _ in
                guard let self, let snap = self.snap else { return }
                let v = CollectionSupport.view(kind, in: snap)
                CollectionSupport.setCurrentViewId(v.id, for: snap.page.id)
                if !snap.views.contains(where: { $0.id == v.id }) { CollectionSupport.save(v, in: snap) } else { self.apply(snap) }
            }
        }
        let viewItem = UIBarButtonItem(image: UIImage(systemName: view.kind.symbol), menu: UIMenu(title: "View", options: .singleSelection, children: kinds))
        viewItem.accessibilityLabel = "View: \(view.kind.title)"
        let sort = UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: CollectionSupport.uiMenu(CollectionSupport.sortMenu(snap, view: view), title: "Sort By"))
        sort.accessibilityLabel = "Sort"
        sort.style = view.sort == nil ? .plain : .prominent
        let filter = UIBarButtonItem(image: UIImage(systemName: view.filters.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill"),
                                     menu: CollectionSupport.uiMenu(CollectionSupport.filterMenu(snap, view: view), title: "Filter"))
        filter.accessibilityLabel = CollectionSupport.filterTitle(view)
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.newRow() })
        add.accessibilityLabel = "New Page"
        _ = viewItem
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
                    CollectionSupport.save(v, in: snap)
                }
            })
            let item = UIBarButtonItem(image: UIImage(systemName: "calendar.badge.clock"), menu: menu)
            item.accessibilityLabel = "Date Property"
            toolbarItems = [sort, filter, item, .flexibleSpace(), add]
        }

        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            CollectionSupport.uiMenu(CollectionSupport.addPropertyMenu(snap) { [weak self] type, done in
                self?.ask("New \(type.title) Property", value: type.title, done: done)
            }, title: "Add Property"),
            UIMenu(title: "Properties", image: UIImage(systemName: "list.bullet.rectangle"), children: snap.schema.map { def in
                CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, snap: snap, view: view) { [weak self] title, value, done in
                    self?.ask(title, value: value, done: done)
                }, title: def.name)
            } + CollectionSupport.hiddenMenu(snap, view: view).map { item in
                UIAction(title: item.title, image: item.symbol.flatMap(UIImage.init(systemName:))) { _ in item.action?() }
            }),
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in self?.showSettings() },
                UIAction(title: "Export as CSV", image: UIImage(systemName: "tablecells")) { [weak self] _ in self?.exportCSV() },
                UIAction(title: "Turn into Page", image: UIImage(systemName: "doc")) { [weak self] _ in
                    guard let self else { return }
                    let id = self.collectionId
                    Task { try? await App.store.setCollection(id, false) }
                    self.navigationController?.setViewControllers((self.navigationController?.viewControllers.dropLast() ?? []) + [EditorViewController(pageId: id)], animated: false)
                },
            ]),
        ]))
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in self?.showSettings() })
        aa.accessibilityLabel = "Page settings"
        navigationItem.rightBarButtonItems = [more, aa]
    }

    // MARK: - Completion (the bar becomes a suggestion strip, as in the editor)

    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?) {
        self.trigger = trigger
        let all = trigger.map { Completion.items(for: $0, excluding: collectionId) } ?? []
        let suggestions = all.filter { if case .create = $0.action { return false }; return true }
        let create = trigger.flatMap(Completion.createItem(for:))
        completionItems = suggestions + (create.map { [$0] } ?? [])
        if barReady { bar.show(suggestions: suggestions, create: create) }
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !completionItems.isEmpty else { return false }
        switch command {
        case .accept: accept(completionItems[0])
        case .cancel: textView.closeCompletion()
        case .up, .down: return false
        }
        return true
    }

    private func accept(_ item: CompletionItem) {
        guard let trigger else { return }
        if case .slash(let command) = item.action {
            textView.closeCompletion()
            if let edit = Completion.slashEdit(command, trigger: trigger, textView: textView) { textView.apply(edit) }
            return
        }
        textView.closeCompletion()
        let tv = textView
        Task { @MainActor in
            guard let insertion = await Completion.insertion(for: item, trigger: trigger, parentId: nil),
                  trigger.range.upperBound <= (tv.text as NSString).length else { return }
            let caret = trigger.range.lowerBound + (insertion as NSString).length
            tv.apply(TextEdit(range: trigger.range, replacement: insertion, selection: caret..<caret))
        }
    }

    /// A view tab: that kind's view (made once, then synced like the others).
    private func switchTo(_ kind: CollectionView.Kind) {
        guard let snap else { return }
        let v = CollectionSupport.view(kind, in: snap)
        CollectionSupport.setCurrentViewId(v.id, for: snap.page.id)
        if !snap.views.contains(where: { $0.id == v.id }) { CollectionSupport.save(v, in: snap) } else { apply(snap) }
    }

    /// What the header shows, for the table layout's sizing cell.
    var headerContent: (page: Page?, count: Int, total: Int, kind: CollectionView.Kind) {
        (snap?.page, rows.count, snap?.rows.count ?? 0, current.kind)
    }

    private func showSettings() {
        let sheet = PageSettingsSheet(pageId: collectionId, text: snap?.page.body ?? "")
        presentFitting(sheet)
    }

    /// ⋯ ▸ Export as CSV (13-2): the current view's rows, through the share sheet.
    private func exportCSV() {
        guard let snap else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(MarkdownExporter.fileName(snap.page.displayTitle) + ".csv")
        try? Data(CollectionCSV.csv(snap, view: current).utf8).write(to: url, options: .atomic)
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(vc, animated: true)
    }

    private func newRow(dated day: String? = nil) {
        var props: [String: PropValue] = [:]
        if let day, let def = dateDef { props[def.key] = .date(day) }
        if let snap {
            for f in current.filters where f.op == .is {
                guard let def = snap.schema.first(where: { $0.key == f.key }), let v = f.value else { continue }
                props[def.key] = def.type == .multiSelect ? .multi([v]) : PropValue(type: def.type, value: .string(v))
            }
            for f in current.filters where f.op == .checked { props[f.key] = .checkbox(true) }
        }
        let id = collectionId, starting = props
        Task { @MainActor in
            guard let page = try? await App.store.addRow(to: id, props: starting) else { return }
            let editor = EditorViewController(pageId: page.id)
            editor.startEditingTitle = true
            self.navigationController?.pushViewController(editor, animated: true)
        }
    }

    func open(_ id: String) {
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    func ask(_ title: String, value: String, done: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = value; $0.clearButtonMode = .whileEditing; $0.autocapitalizationType = .sentences }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done(PageText.nfc(alert.textFields?.first?.text ?? "")) })
        present(alert, animated: true)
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
        return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
            Task { try? await App.store.trash(id) }
            done(true)
        }])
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
            cell.configure(snap?.page, count: rows.count, total: snap?.rows.count ?? 0, kind: current.kind)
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
            var c = UIListContentConfiguration.subtitleCell()
            c.text = r.displayTitle
            c.textProperties.color = r.title.isEmpty ? .tertiaryLabel : .label
            c.secondaryText = meta(r, max: 3)
            c.secondaryTextProperties.color = .secondaryLabel
            c.image = UIImage(systemName: r.icon ?? "doc.text")
            c.imageProperties.tintColor = r.iconColor.flatMap(UIColor.bitIcon) ?? .secondaryLabel
            cell.contentConfiguration = c
            cell.accessories = [.disclosureIndicator()]
            return cell
        case .gallery:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CardCell.id, for: ip) as! CardCell
            cell.configure(r, meta: meta(r, max: 2))
            return cell
        }
    }

    private func meta(_ r: CollectionRow, max: Int) -> String {
        columns.prefix(max).compactMap { def -> String? in
            let t = CollectionSupport.text(r.value(def))
            return t.isEmpty ? nil : (def.type == .checkbox ? def.name : t)
        }.joined(separator: ", ")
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
        if barReady {
            let bottom = cv.contentOffset.y + cv.bounds.height - max(keyboardOverlap, cv.safeAreaInsets.bottom)
            bar.frame = CGRect(x: cv.contentOffset.x + cv.safeAreaInsets.left, y: bottom - FormattingBar.height - 4,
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
        open(rows[ip.item].id)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool {
        current.kind != .table && ip.section == 1 && !(current.kind == .calendar && ip.item == 0)
    }

    // MARK: - Calendar (2-3)

    /// A new chosen day (or month): the grid updates in place (a crossfade for
    /// a month), the day's rows under it are swapped without moving the grid.
    private func selectDay(_ iso: String, cell: CalendarMonthCell?, animated: Bool) {
        let before = dayRows.count
        selectedDay = iso
        cell?.configure(month: month, byDay: byDay, selected: iso, firstWeekday: JournalSettings.firstWeekday, animated: animated)
        let after = dayRows.count
        UIView.performWithoutAnimation {
            collectionView.performBatchUpdates {
                collectionView.deleteItems(at: (1...(before + 1)).map { IndexPath(item: $0, section: 1) })
                collectionView.insertItems(at: (1...(after + 1)).map { IndexPath(item: $0, section: 1) })
            }
        }
    }

    private func calendarCell(at ip: IndexPath) -> UICollectionViewCell {
        if ip.item == 0 {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: CalendarMonthCell.id, for: ip) as! CalendarMonthCell
            cell.configure(month: month, byDay: byDay, selected: selectedDay, firstWeekday: JournalSettings.firstWeekday)
            cell.onPick = { [weak self, weak cell] iso in
                guard let self else { return }
                // A neighbouring month's day: go to its month.
                if !iso.hasPrefix(String(format: "%04d-%02d", self.month.year, self.month.month)) {
                    self.month = MonthGrid.containing(iso, firstWeekday: JournalSettings.firstWeekday)
                    self.selectDay(iso, cell: cell, animated: true)
                } else {
                    self.selectDay(iso, cell: cell, animated: false)
                }
            }
            cell.onMonth = { [weak self, weak cell] delta in
                guard let self else { return }
                self.month = self.month.adding(months: delta, firstWeekday: JournalSettings.firstWeekday)
                // The chosen day follows: today in its month, else the 1st.
                let today = DailyNotes.today()
                self.selectDay(self.month.cells.contains(today) ? today : (self.month.cells.compactMap { $0 }.first ?? today), cell: cell, animated: true)
            }
            cell.onToday = { [weak self, weak cell] in
                guard let self else { return }
                self.month = MonthGrid.containing(DailyNotes.today(), firstWeekday: JournalSettings.firstWeekday)
                self.selectDay(DailyNotes.today(), cell: cell, animated: true)
            }
            return cell
        }
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "list", for: ip) as! UICollectionViewListCell
        var c = UIListContentConfiguration.subtitleCell()
        if let r = row(at: ip) {
            c.text = r.displayTitle
            c.textProperties.color = r.title.isEmpty ? .tertiaryLabel : .label
            c.secondaryText = meta(r, max: 2)
            c.secondaryTextProperties.color = .secondaryLabel
            c.image = UIImage(systemName: r.icon ?? "doc.text")
            c.imageProperties.tintColor = r.iconColor.flatMap(UIColor.bitIcon) ?? .secondaryLabel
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
        v.configure(columns: columns, widths: tableLayout.widths, sort: current.sort) { [weak self] key in self?.headerTapped(key) }
        return v
    }

    /// A header tap sorts by that column (again: the other way); its menu edits the property.
    private func headerTapped(_ key: String) {
        guard let snap else { return }
        var v = current
        v.sort = .init(key: key, descending: v.sort?.key == key ? !(v.sort!.descending) : false)
        CollectionSupport.save(v, in: snap)
    }

    func headerMenu(_ key: String) -> UIMenu? {
        guard let snap, let def = snap.schema.first(where: { $0.key == key }) else { return nil }
        return CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, snap: snap, view: current) { [weak self] t, v, d in self?.ask(t, value: v, done: d) }, title: def.name)
    }

    // MARK: - Table geometry

    var tableColumns: [PropDef] { columns }
    var rowCount: Int { rows.count }

    func set(_ value: PropValue?, row: String, key: String) { CollectionSupport.setValue(value, row: row, key: key) }

    func addOption(_ option: String, key: String) {
        guard let snap else { return }
        CollectionSupport.addOption(option, to: key, in: snap)
    }

    func pickDate(_ iso: String?, done: @escaping (String?) -> Void) {
        let picker = DateSheet(iso: iso, done: done)
        presentFitting(picker)
    }
}

/// Which screen a page opens in: collections in their own (iPhone, M4).
enum PageRouter {
    static func controller(for id: String) -> UIViewController {
        App.store.summary(id)?.kind == .collection ? CollectionViewController(collectionId: id) : EditorViewController(pageId: id)
    }
}

// MARK: - Table layout

/// The table on iPhone: rows as wide as their columns (wider than the screen
/// scrolls sideways), the page header pinned to the left edge, the column
/// header as a supplementary row. A plain `UICollectionViewLayout`, because
/// compositional layouts don't scroll in two directions.
final class TableGridLayout: UICollectionViewLayout {
    weak var owner: CollectionViewController?
    static let header = "columns"
    let rowHeight: CGFloat = 44
    /// The system's side margin, so the table lines up with the large title.
    var margin: CGFloat { collectionView?.layoutMargins.left ?? 16 }
    private(set) var widths: [CGFloat] = []
    private var headerHeight: CGFloat = 120
    private var cache: [UICollectionViewLayoutAttributes] = []
    private var columnHeader: UICollectionViewLayoutAttributes?

    override init() {
        super.init()
        register(TableHeaderRow.self, forDecorationViewOfKind: "unused")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    static func width(_ def: PropDef?) -> CGFloat {
        switch def?.type {
        case nil: 176
        case .checkbox: 76
        case .number: 76
        case .date: 116
        case .select: 112
        case .multiSelect: 140
        case .url: 160
        default: 140
        }
    }

    var tableWidth: CGFloat { widths.reduce(0, +) }
    /// Where the column header starts (the fades cover from here down).
    var rowsTop: CGFloat { headerHeight }

    override func prepare() {
        super.prepare()
        guard let cv = collectionView, let owner else { return }
        collectionView?.register(TableHeaderRow.self, forSupplementaryViewOfKind: Self.header, withReuseIdentifier: TableHeaderRow.id)
        widths = [Self.width(nil)] + owner.tableColumns.map { Self.width($0) }
        // Fill the screen when the columns are narrower than it.
        let available = cv.bounds.width - 2 * margin
        if tableWidth < available, tableWidth > 0 { widths = widths.map { $0 * available / tableWidth } }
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

    func configure(_ page: Page?, count n: Int, total: Int, kind: CollectionView.Kind) {
        count.text = n == total ? (n == 1 ? "1 page" : "\(n) pages") : "\(n) of \(total) pages"
    }
}

/// The column names (semibold, secondary), firm rule above, lighter below;
/// a tap sorts, a long press edits the property.
final class TableHeaderRow: UICollectionReusableView, UIContextMenuInteractionDelegate {
    static let id = "columns"
    private var labels: [UIButton] = []
    private var keys: [String] = []
    private var onTap: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(columns: [PropDef], widths: [CGFloat], sort: CollectionView.Sort?, onTap: @escaping (String) -> Void) {
        self.onTap = onTap
        keys = ["title"] + columns.map(\.key)
        let names = ["Name"] + columns.map(\.name)
        while labels.count > keys.count { labels.removeLast().removeFromSuperview() }
        while labels.count < keys.count {
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            b.addAction(UIAction { [weak self, weak b] _ in
                guard let self, let b, let i = self.labels.firstIndex(of: b) else { return }
                self.onTap?(self.keys[i])
            }, for: .primaryActionTriggered)
            addSubview(b)
            labels.append(b)
        }
        var x: CGFloat = 0
        for (i, b) in labels.enumerated() {
            let sorted = sort?.key == keys[i]
            var c = UIButton.Configuration.plain()
            c.attributedTitle = AttributedString(names[i], attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]))
            c.baseForegroundColor = .secondaryLabel
            c.image = sorted ? UIImage(systemName: sort!.descending ? "chevron.down" : "chevron.up",
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)) : nil
            c.imagePlacement = .trailing
            c.imagePadding = 4
            c.titleLineBreakMode = .byTruncatingTail
            c.contentInsets = .init(top: 0, leading: i == 0 ? 0 : 8, bottom: 0, trailing: 8)
            b.configuration = c
            b.accessibilityLabel = "Sort by \(names[i])"
            b.frame = CGRect(x: x, y: 0, width: i < widths.count ? widths[i] : 100, height: bounds.height)
            x += i < widths.count ? widths[i] : 100
        }
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for b in labels { b.frame.size.height = bounds.height }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        UIColor.label.withAlphaComponent(0.55).setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1))
        UIColor.label.withAlphaComponent(0.3).setFill()
        ctx.fill(CGRect(x: 0, y: bounds.height - 0.67, width: bounds.width, height: 0.67))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let i = labels.firstIndex(where: { $0.frame.contains(location) }), i > 0,
              let owner = (superview as? UICollectionView)?.delegate as? CollectionViewController,
              let menu = owner.headerMenu(keys[i]) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }
}

/// One table row: the title (a tap opens the page) and a stock control per value.
private final class TableRowCell: UICollectionViewCell, UITextFieldDelegate {
    static let id = "row"
    private var views: [UIView] = []
    private var kinds: [PropType?] = []
    private var row: CollectionRow?
    private var columns: [PropDef] = []
    private weak var owner: CollectionViewController?
    private var last = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ r: CollectionRow, columns: [PropDef], widths: [CGFloat], owner: CollectionViewController, last: Bool) {
        row = r
        self.columns = columns
        self.owner = owner
        self.last = last
        let types: [PropType?] = [nil] + columns.map(\.type)
        if types != kinds {
            views.forEach { $0.removeFromSuperview() }
            views = types.map(make)
            views.forEach(contentView.addSubview)
            kinds = types
        }
        var x: CGFloat = 0
        for (i, v) in views.enumerated() {
            let w = i < widths.count ? widths[i] : 100
            v.frame = CGRect(x: x + (i == 0 ? 0 : 8), y: 0, width: w - (i == 0 ? 8 : 16), height: bounds.height)
            x += w
            if i == 0 {
                var c = UIButton.Configuration.plain()
                c.attributedTitle = AttributedString(r.displayTitle, attributes: AttributeContainer([
                    .font: UIFont.systemFont(ofSize: 16, weight: .semibold)]))
                c.baseForegroundColor = r.title.isEmpty ? .tertiaryLabel : .label
                c.titleLineBreakMode = .byTruncatingTail
                c.contentInsets = .zero
                (v as? UIButton)?.configuration = c
                v.accessibilityLabel = "Open \(r.displayTitle)"
                continue
            }
            let def = columns[i - 1]
            fill(v, def: def, value: r.value(def))
        }
        setNeedsDisplay()
    }

    private func make(_ type: PropType?) -> UIView {
        switch type {
        case nil:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in
                guard let self, let id = self.row?.id else { return }
                self.owner?.open(id)
            }, for: .primaryActionTriggered)
            return b
        case .checkbox:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in self?.toggle() }, for: .primaryActionTriggered)
            return b
        case .select, .multiSelect:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.showsMenuAsPrimaryAction = true
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            return b
        case .date:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in self?.pickDate() }, for: .primaryActionTriggered)
            return b
        default:
            let f = UITextField()
            f.font = .systemFont(ofSize: 16)
            f.delegate = self
            f.returnKeyType = .done
            f.smartQuotesType = .no
            f.smartDashesType = .no
            f.inlinePredictionType = .no
            f.writingToolsBehavior = .none
            f.keyboardType = type == .number ? .decimalPad : type == .url ? .URL : .default
            f.autocapitalizationType = type == .url ? .none : .sentences
            return f
        }
    }

    private func fill(_ v: UIView, def: PropDef, value: PropValue?) {
        switch def.type {
        case .checkbox:
            let on = value?.bool == true
            (v as? UIButton)?.configuration = {
                var c = UIButton.Configuration.plain()
                c.image = UIImage(systemName: on ? "checkmark.square.fill" : "square")
                c.baseForegroundColor = on ? .tintColor : .tertiaryLabel
                c.contentInsets = .zero
                return c
            }()
            v.accessibilityLabel = "\(def.name), \(on ? "checked" : "not checked")"
        case .select, .multiSelect:
            let b = v as! UIButton
            let text = CollectionSupport.text(value)
            var c = UIButton.Configuration.plain()
            if def.type == .multiSelect, let pills = TagPills.image(value?.strings ?? [], maxWidth: max(20, b.bounds.width)) {
                c.image = pills          // tags as pills (your note)
            } else {
                c.title = text.isEmpty ? "—" : text
            }
            c.baseForegroundColor = text.isEmpty ? .tertiaryLabel : .label
            c.contentInsets = .zero
            c.titleLineBreakMode = .byTruncatingTail
            b.configuration = c
            b.menu = optionsMenu(def, value: value)
            b.accessibilityLabel = "\(def.name), \(text.isEmpty ? "empty" : text)"
        case .date:
            var c = UIButton.Configuration.plain()
            c.title = value?.display.isEmpty == false ? value!.display : "—"
            c.baseForegroundColor = value?.isEmpty == false ? .label : .tertiaryLabel
            c.titleLineBreakMode = .byTruncatingTail
            c.contentInsets = .zero
            (v as? UIButton)?.configuration = c
            v.accessibilityLabel = "\(def.name), \(value?.display ?? "empty")"
        default:
            let f = v as! UITextField
            if !f.isFirstResponder { f.text = value?.formatted ?? "" }
            f.textAlignment = def.type == .number ? .right : .natural
            f.textColor = def.type == .url ? .link : .label
            f.placeholder = ""
            f.accessibilityLabel = def.name
        }
    }

    private func optionsMenu(_ def: PropDef, value: PropValue?) -> UIMenu {
        let chosen = Set(value?.strings ?? [])
        var options = def.options
        for v in chosen where !options.contains(v) { options.append(v) }
        let multi = def.type == .multiSelect
        let items: [UIMenuElement] = options.map { o in
            UIAction(title: o, attributes: multi ? .keepsMenuPresented : [], state: chosen.contains(o) ? .on : .off) { [weak self] _ in
                guard let self, let id = self.row?.id else { return }
                if multi {
                    var set = chosen
                    if set.contains(o) { set.remove(o) } else { set.insert(o) }
                    let ordered = options.filter(set.contains)
                    self.owner?.set(ordered.isEmpty ? nil : .multi(ordered), row: id, key: def.key)
                } else {
                    self.owner?.set(chosen.contains(o) ? nil : .select(o), row: id, key: def.key)
                }
            }
        }
        let new = UIAction(title: "New Option…", image: UIImage(systemName: "plus")) { [weak self] _ in
            guard let self, let id = self.row?.id else { return }
            self.owner?.ask("New Option", value: "") { [weak self] name in
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                self?.owner?.addOption(n, key: def.key)
                self?.owner?.set(multi ? .multi(options.filter(chosen.contains) + [n]) : .select(n), row: id, key: def.key)
            }
        }
        return UIMenu(title: def.name, children: [UIMenu(options: .displayInline, children: items), new])
    }

    private func toggle() {
        guard let r = row, let i = kinds.firstIndex(of: .checkbox), i > 0 else { return }
        let def = columns[i - 1]
        owner?.set(r.value(def)?.bool == true ? nil : .checkbox(true), row: r.id, key: def.key)
    }

    private func pickDate() {
        guard let r = row, let i = kinds.firstIndex(of: .date), i > 0 else { return }
        let def = columns[i - 1]
        owner?.pickDate(r.value(def)?.string) { [weak self] iso in self?.owner?.set(iso.map { .date($0) }, row: r.id, key: def.key) }
    }

    // Text, number and URL cells: edited in place, saved on Return or when focus leaves.

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard let i = views.firstIndex(of: textField), i > 0, let r = row else { return }
        textField.text = r.value(columns[i - 1])?.display ?? ""      // raw while editing (no grouping)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        guard let i = views.firstIndex(of: textField), i > 0, let r = row else { return }
        let def = columns[i - 1]
        let text = PageText.nfc(textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var new: PropValue? = text.isEmpty ? nil : PropValue(type: def.type, value: .string(text))
        if def.type == .number, !text.isEmpty {
            guard let n = PropValue.text(text).number else { textField.text = r.value(def)?.formatted; return }
            new = .number(n)
        }
        if new != r.value(def) { owner?.set(new, row: r.id, key: def.key) }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        if last {
            UIColor.label.withAlphaComponent(0.55).setFill()
            ctx.fill(CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1))
        } else {
            UIColor.separator.setFill()
            let hair = 1 / max(1, traitCollection.displayScale)
            ctx.fill(CGRect(x: 0, y: bounds.height - hair, width: bounds.width, height: hair))
        }
    }
}

/// A gallery tile, like an album in Photos or a book in Books: a rounded
/// thumbnail (the first image, or the start of the text on a quiet page-like
/// fill), then the title and two properties under it.
final class CardCell: UICollectionViewCell {
    static let id = "card"
    private let tile = UIView()
    private let image = UIImageView()
    private let skeleton = SkeletonGlyphView()
    /// The photo whose skeleton is showing: it fades in once when it arrives (PLAN §20.6).
    private var waitingFor: String?
    private let preview = UILabel()
    private let icon = UIImageView()
    private let title = UILabel()
    private let meta = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        tile.backgroundColor = .secondarySystemBackground
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        tile.layer.borderWidth = 1 / 3
        tile.layer.borderColor = UIColor.separator.cgColor
        tile.clipsToBounds = true
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        preview.font = .preferredFont(forTextStyle: .caption1)
        preview.textColor = .secondaryLabel
        preview.numberOfLines = 0
        icon.preferredSymbolConfiguration = .init(textStyle: .caption1)
        icon.tintColor = .tertiaryLabel
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.lineBreakMode = .byTruncatingTail
        meta.font = .preferredFont(forTextStyle: .footnote)
        meta.textColor = .secondaryLabel
        meta.lineBreakMode = .byTruncatingTail
        contentView.addSubview(tile)
        for v in [preview, icon, skeleton, image] { tile.addSubview(v) }
        contentView.addSubview(title)
        contentView.addSubview(meta)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        tile.layer.borderColor = UIColor.separator.cgColor
    }

    func configure(_ r: CollectionRow, meta text: String) {
        title.text = r.displayTitle
        title.textColor = r.title.isEmpty ? .tertiaryLabel : .label
        meta.text = text
        preview.text = r.preview
        icon.image = UIImage(systemName: r.icon ?? "doc.text")
        image.image = nil
        image.alpha = 1
        skeleton.isHidden = true
        if let src = r.firstImage {
            let max: CGFloat = 600
            if let cg = Attachments.cachedImage(src, maxPixel: max) {
                image.image = UIImage(cgImage: cg)
                if waitingFor == src, !UIAccessibility.isReduceMotionEnabled {
                    skeleton.isHidden = false
                    image.alpha = 0
                    UIView.animate(withDuration: Attachments.fadeDuration, animations: { self.image.alpha = 1 }) { _ in
                        if self.waitingFor == nil { self.skeleton.isHidden = true }
                    }
                }
                waitingFor = nil
            } else {
                // Loading: the static skeleton over the tile (not the text preview).
                skeleton.isHidden = false
                waitingFor = src
                _ = Attachments.describe(src)          // a photo another device added starts downloading
                Attachments.request(src, maxPixel: max)
            }
        } else {
            waitingFor = nil
        }
        preview.isHidden = r.firstImage != nil
        icon.isHidden = r.firstImage != nil
        image.isHidden = r.firstImage == nil
        accessibilityLabel = [r.displayTitle, text].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The tile is 4:3; title and meta take 44 pt under it.
    static func height(width: CGFloat) -> CGFloat { (width * 0.75).rounded() + 48 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let th = (w * 0.75).rounded()
        tile.frame = CGRect(x: 0, y: 0, width: w, height: th)
        image.frame = tile.bounds
        skeleton.frame = tile.bounds
        icon.frame = CGRect(x: 10, y: 10, width: 14, height: 14)
        let size = preview.sizeThatFits(CGSize(width: w - 20, height: th - 40))
        preview.frame = CGRect(x: 10, y: 30, width: w - 20, height: min(size.height, th - 40))
        title.frame = CGRect(x: 2, y: th + 7, width: w - 4, height: 20)
        meta.frame = CGRect(x: 2, y: th + 27, width: w - 4, height: 17)
    }
}

/// A photo still loading: the static skeleton (`Skeleton`), no shimmer.
final class SkeletonGlyphView: UIView {
    var radius: CGFloat = 0 { didSet { setNeedsDisplay() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SkeletonGlyphView, _: UITraitCollection) in view.setNeedsDisplay() }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        Skeleton.draw(in: bounds, radius: radius, fill: UIColor.tertiarySystemFill.cgColor,
                      glyph: UIColor.tertiaryLabel.withAlphaComponent(0.35).cgColor, in: ctx)
    }
}

/// A date: the stock inline calendar, Clear and Done (ISO in, ISO out).
final class DateSheet: UIViewController, FittingSheet {
    private let iso: String?
    private let done: (String?) -> Void
    private let picker = UIDatePicker()
    private(set) var fittingHeight: CGFloat = 470

    init(iso: String?, done: @escaping (String?) -> Void) {
        self.iso = iso
        self.done = done
        super.init(nibName: nil, bundle: nil)
        title = "Date"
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

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.date = iso.flatMap(Self.formatter.date(from:)) ?? Date()
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            picker.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Clear", primaryAction: UIAction { [weak self] _ in
            self?.done(nil)
            self?.dismiss(animated: true)
        })
        let ok = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.done(Self.formatter.string(from: self.picker.date))
            self.dismiss(animated: true)
        })
        ok.style = .prominent
        navigationItem.rightBarButtonItem = ok
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let h = picker.frame.maxY + 16
        if abs(h - fittingHeight) > 1, picker.frame.height > 0 { fittingHeight = h; refit() }
    }
}

extension UIColor {
    /// A page icon color by name (Q-P).
    static func bitIcon(_ name: String) -> UIColor? {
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
