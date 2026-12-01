import UIKit
import SwiftUI
import BitKit

/// The Library home (D18 A, Q-A): Today, Searches, Recent cards, Pages (the
/// pinned pages first, then the tree).
/// Stock inset-grouped lists, an orthogonal card row, outline disclosure,
/// context menus and swipe actions; the toolbar search field is quick open.
final class LibraryViewController: UICollectionViewController {

    nonisolated private enum Section: Hashable, Sendable { case today, searches, recent, pages }
    nonisolated private enum Item: Hashable, Sendable {
        case today
        case tasks
        case journal
        /// A pinned page, at the top of Pages (its subpages under it as `.page`).
        case pinned(String)
        /// A saved search (M6-8).
        case search(String)
        case recent(String)
        case page(String)
    }

    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var tree = PageTree([])
    private var recent: [RecentPage] = []
    private var searches: [SavedSearch] = []
    private var todayTasks = (done: 0, total: 0)
    private var observations: [StoreObservation] = []
    private var treeFeed: PageFeed.Subscription?
    private var agendaObservation: StoreObservation?
    private var expanded = Set(UserDefaults.standard.stringArray(forKey: "BitLibraryExpanded") ?? [])
    private lazy var results = SearchResultsViewController { [weak self] id in self?.open(id, animated: true, keepSearch: true) }

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = "Library"
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.collectionViewLayout = makeLayout()
        // The card row isn't a list section, so it doesn't paint the grouped background itself.
        collectionView.backgroundColor = .systemGroupedBackground
        configureDataSource()
        configureBars()
        collectionView.dragInteractionEnabled = true
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        // The app's shared tree (search and completion read it too).
        treeFeed = PageFeed.shared.subscribe { [weak self] tree in
            self?.tree = tree
            self?.applySnapshot()
        }
        observations.append(App.store.observeSearches { [weak self] s in
            self?.searches = s
            self?.results.savedQueries = Set(s.map(\.query))
            self?.applySnapshot()
        })
        observations.append(App.store.observeRecent(limit: 10) { [weak self] r in
            self?.recent = r
            self?.applySnapshot()
        })
        startAgenda()
    }

    /// The Recent row scrolls sideways in its own scroll view, which clips to
    /// the row: a card's press lift then lost its shadow at the edges (your
    /// note). The row spans the full width, so letting it draw outside only
    /// frees the shadow.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for case let scroller as UIScrollView in collectionView.subviews where scroller.clipsToBounds {
            scroller.clipsToBounds = false
        }
    }

    /// A card's row scroller can appear after the view's own layout: free it here too.
    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if cell is RecentCardCell, let scroller = cell.superview as? UIScrollView, scroller !== collectionView {
            scroller.clipsToBounds = false
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(false, animated: animated)
        refreshRecentDates()
    }

    /// A Recent card's "5 minutes ago" is written when the card is configured:
    /// again on every return to the Library and once a minute while it shows (S-18).
    private var recentClock: Timer?

    private func refreshRecentDates() {
        var snap = dataSource.snapshot()
        guard snap.sectionIdentifiers.contains(.recent) else { return }
        snap.reconfigureItems(snap.itemIdentifiers(inSection: .recent))
        dataSource.apply(snap, animatingDifferences: false)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        recentClock?.invalidate()
        recentClock = nil
    }

    /// First responder once something here can be undone, so shake, the
    /// three-finger swipe and ⌘Z reach the undo manager (Undo Move to Trash,
    /// Undo Move Page). Not before: closing the search makes the screen first
    /// responder when it can be, which cost ~8 ms at the start of the dismiss
    /// animation (-BitBench searchdismiss).
    override var canBecomeFirstResponder: Bool { PageUndo.manager.canUndo || PageUndo.manager.canRedo }

    override var undoManager: UndoManager? { PageUndo.manager }

    /// Back from a page trashed with its ⋯ menu: Undo works here at once.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        recentClock?.invalidate()
        recentClock = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshRecentDates() }
        }
        recentClock?.tolerance = 5
        if canBecomeFirstResponder, navigationItem.searchController?.isActive != true { becomeFirstResponder() }
    }

    private func startAgenda() {
        agendaObservation = App.store.observeTodaysAgenda { [weak self] tasks in
            guard let self else { return }
            todayTasks = (tasks.filter(\.checked).count, tasks.count)
            var snap = dataSource.snapshot()
            if snap.itemIdentifiers.contains(.today) { snap.reconfigureItems([.today]); dataSource.apply(snap) }
        }
    }

    // MARK: - Bars

    private func configureBars() {
        // Build the results list now, not in the middle of the search bar's animation.
        results.loadViewIfNeeded()
        let search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = results
        search.delegate = results
        search.searchBar.placeholder = "Search Pages"
        search.searchBar.scopeButtonTitles = nil
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        // iOS 26+: the search field lives in the bottom toolbar and doubles as quick open.
        navigationItem.searchBarPlacementAllowsToolbarIntegration = true
        definesPresentationContext = true

        let compose = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { [weak self] _ in
            self?.newPage(parent: nil)
        })
        compose.accessibilityLabel = "New Page"
        // Touch and hold: New Collection (M4).
        compose.menu = UIMenu(children: [
            UIAction(title: "New Page", image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in self?.newPage(parent: nil) },
            UIAction(title: "New Collection", image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
                Task { @MainActor in
                    guard let page = try? await App.store.createCollection(title: "") else { return }
                    // The collection's screen is the page (M5-12): its title is typed there.
                    let vc = CollectionViewController(collectionId: page.id)
                    vc.startEditingTitle = true
                    self?.navigationController?.pushViewController(vc, animated: true)
                }
            },
        ])
        // Journal and Tasks are rows under Today (5-1, 5-3); the month grid is in the stream.
        toolbarItems = [.flexibleSpace(), navigationItem.searchBarPlacementBarButtonItem, .flexibleSpace(), compose]

        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: moreMenu())
    }

    /// Settings ▸ Journal, Sync and Devices (a SwiftUI form in a sheet).
    func showSettings() {
        let host = UIHostingController(rootView: NavigationStack {
            // Edit Daily Template: close Settings, open the template.
            SettingsView { [weak self] in
                self?.dismiss(animated: true)
                Task { @MainActor in
                    if let t = try? await App.store.dailyTemplate() { self?.open(t.id, animated: true) }
                }
            }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { [weak self] in self?.dismiss(animated: true) } } }
        })
        host.makeSheetOpaque(.systemGroupedBackground)
        // A short form: half height first (the Library stays in view), the grabber pulls it up.
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    /// ⋯: places first (Daily Template, Trash), then files in and out, then
    /// how the app opens and Settings, as three inline sections (HIG menus).
    private func moreMenu() -> UIMenu {
        let places = UIMenu(options: .displayInline, children: [
            UIAction(title: "Daily Template", image: UIImage(systemName: "doc.badge.gearshape")) { [weak self] _ in
                Task { @MainActor in
                    if let t = try? await App.store.dailyTemplate() { self?.open(t.id, animated: true) }
                }
            },
            UIAction(title: "Trash", image: UIImage(systemName: "trash")) { [weak self] _ in
                self?.navigationController?.pushViewController(TrashViewController(), animated: true)
            },
        ])
        let files = UIMenu(options: .displayInline, children: [
            UIAction(title: "Import Markdown…", image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                self?.importMarkdown()
            },
            UIAction(title: "Export All as Markdown", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let self else { return }
                ShareExport.markdown(rootId: nil, name: Export.allName, from: self, sourceItem: navigationItem.rightBarButtonItem)
            },
        ])
        let app = UIMenu(options: .displayInline, children: [
            UIDeferredMenuElement.uncached { completion in
                completion([
                    UIMenu(title: "Open to", image: UIImage(systemName: "house"), children: [
                        UIAction(title: "Library", state: Settings.openToToday ? .off : .on) { _ in Settings.openToToday = false },
                        UIAction(title: "Today", state: Settings.openToToday ? .on : .off) { _ in Settings.openToToday = true },
                    ]),
                ])
            },
            UIAction(title: "Settings", image: UIImage(systemName: "gear")) { [weak self] _ in
                self?.showSettings()
            },
        ])
        return UIMenu(children: [places, files, app])
    }

    /// Back to the Library with its search showing `text` (a tapped `#tag`, M6-6).
    func search(_ text: String) {
        guard let search = navigationItem.searchController else { return }
        let show = {
            search.isActive = true
            search.searchBar.text = text
        }
        navigationController?.popToRootViewController(animated: true)
        // After the pop: the search field lives in the Library's toolbar.
        if let pop = navigationController?.transitionCoordinator {
            pop.animate(alongsideTransition: nil) { _ in show() }
        } else {
            show()
        }
    }

    /// ⋯ ▸ Import Markdown… (M6-7): several `.md` files from Files become
    /// top-level pages; one file opens.
    private func importMarkdown() {
        MarkdownImportPicker.pick(from: self) { [weak self] pages in
            if pages.count == 1 { self?.open(pages[0].id, animated: true) }
        }
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, env in
            guard let self, let section = dataSource?.sectionIdentifier(for: index) else {
                return .list(using: .init(appearance: .insetGrouped), layoutEnvironment: env)
            }
            switch section {
            case .recent:
                let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
                let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .absolute(160), heightDimension: .absolute(150)),
                                                               subitems: [item])
                let s = NSCollectionLayoutSection(group: group)
                s.orthogonalScrollingBehavior = .continuous
                s.interGroupSpacing = 10
                // Line the cards up with the inset-grouped lists (their layout margin).
                let margin = self.collectionView.directionalLayoutMargins
                // No top inset: the cards start as far under "Recent" as the lists do under their headers (the owner's note).
                s.contentInsets = .init(top: 0, leading: margin.leading, bottom: 18, trailing: margin.trailing)
                let header = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44)),
                    elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
                s.boundarySupplementaryItems = [header]
                return s
            default:
                var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
                config.headerMode = section == .today ? .none : .supplementary
                config.leadingSwipeActionsConfigurationProvider = { [weak self] ip in self?.leadingSwipe(ip) }
                config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.trailingSwipe(ip) }
                return .list(using: config, layoutEnvironment: env)
            }
        }
    }

    // MARK: - Cells

    private func configureDataSource() {
        let todayCell = UICollectionView.CellRegistration<FadingListCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            // M0-16 ("today2"): Today + the date, the tasks-left ring and count, a chevron.
            var content = UIListContentConfiguration.subtitleCell()
            content.text = Place.todayTitle
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.secondaryText = Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
            content.secondaryTextProperties.color = .secondaryLabel
            content.textToSecondaryTextVerticalPadding = 1
            content.directionalLayoutMargins.top = 11
            content.directionalLayoutMargins.bottom = 11
            cell.contentConfiguration = content.oneFadingLine
            let left = todayTasks.total - todayTasks.done
            var accessories: [UICellAccessory] = []
            if todayTasks.total > 0 {
                let ring = TasksLeftView(done: todayTasks.done, total: todayTasks.total)
                accessories.append(.customView(configuration: .init(customView: ring, placement: .trailing(), reservedLayoutWidth: .actual)))
            }
            accessories.append(.disclosureIndicator())
            cell.accessories = accessories
            cell.accessibilityValue = todayTasks.total == 0 ? nil : (left == 1 ? "1 task left" : "\(left) tasks left")
        }
        // Tasks (5-3): every open task and dated row, grouped.
        let tasksCell = UICollectionView.CellRegistration<FadingListCell, Item> { cell, _, _ in
            var content = UIListContentConfiguration.cell()
            content.text = Place.tasks.title
            content.image = UIImage(systemName: Place.tasks.symbol!)
            cell.contentConfiguration = content.oneFadingLine
            cell.accessories = [.disclosureIndicator()]
        }
        // Journal (5-1): one row for the stream; its days aren't listed (your note).
        let journalCell = UICollectionView.CellRegistration<FadingListCell, Item> { cell, _, _ in
            var content = UIListContentConfiguration.cell()
            content.text = Place.journal.title
            content.image = UIImage(systemName: Place.journal.symbol!)
            cell.contentConfiguration = content.oneFadingLine
            cell.accessories = [.disclosureIndicator()]
        }
        let pageCell = UICollectionView.CellRegistration<FadingListCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            let id: String
            switch item { case .pinned(let i), .page(let i): id = i; default: return }
            guard let s = tree.all[id] else { return }
            var content = UIListContentConfiguration.cell()
            content.text = s.displayTitle
            content.image = UIImage(systemName: s.symbol)
            content.imageProperties.tintColor = s.tint
            cell.contentConfiguration = content.oneFadingLine
            let pinnedRow = if case .pinned = item { true } else { false }
            // A pinned row shows its subpages only (a collection's rows aren't nodes).
            let count = pinnedRow ? (tree.node(id)?.children.filter { !$0.summary.pinned }.count ?? 0) : tree.childCount(of: id)
            var accessories: [UICellAccessory] = []
            if count > 0 {
                accessories.append(.label(text: "\(count)", options: .init(isHidden: false, reservedLayoutWidth: .actual)))
            }
            // The pin at the row's trailing edge: a tap unpins (the owner's note).
            if pinnedRow {
                accessories.append(.customView(configuration: .init(customView: PinButton { [weak self] in self?.setPinned(id, false) },
                                                                    placement: .trailing(), reservedLayoutWidth: .actual)))
            }
            // Like folders in Notes (M0-15): a tap opens; only the chevron expands.
            if count > 0, s.kind != .collection {
                accessories.append(.outlineDisclosure(options: .init(style: .cell)))
            } else {
                accessories.append(.disclosureIndicator())
            }
            cell.accessories = accessories
        }
        // A saved search (M6-8): its name, the query beside it.
        let searchCell = UICollectionView.CellRegistration<FadingListCell, Item> { [weak self] cell, _, item in
            guard let self, case .search(let id) = item, let s = searches.first(where: { $0.id == id }) else { return }
            var content = UIListContentConfiguration.valueCell()
            content.text = s.name
            content.secondaryText = s.query
            content.image = UIImage(systemName: s.summary.icon ?? "magnifyingglass")
            content.imageProperties.tintColor = s.summary.tint
            cell.contentConfiguration = content.oneFadingLine
            cell.accessories = [.disclosureIndicator()]
        }
        let recentCell = UICollectionView.CellRegistration<RecentCardCell, Item> { [weak self] cell, _, item in
            guard let self, case .recent(let id) = item, let r = recent.first(where: { $0.id == id }) else { return }
            cell.configure(r)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, ip in
            guard let self, let section = dataSource.sectionIdentifier(for: ip.section) else { return }
            var content = UIListContentConfiguration.prominentInsetGroupedHeader()
            content.text = switch section { case .searches: "Searches"; case .recent: "Recent"; case .pages: "Pages"; case .today: "" }
            // The card row isn't a list section, so its header lacks the list's
            // own inset: give it the same leading as Searches and Pages (your note).
            if section == .recent {
                content.directionalLayoutMargins.leading = 20
                content.directionalLayoutMargins.trailing = 20
            }
            view.contentConfiguration = content
            // Headers draw over earlier sections: an opaque one cut off a
            // Recent card's lift shadow at the "Pages" header (your note).
            view.backgroundConfiguration = .clear()
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            switch item {
            case .today: cv.dequeueConfiguredReusableCell(using: todayCell, for: ip, item: item)
            case .tasks: cv.dequeueConfiguredReusableCell(using: tasksCell, for: ip, item: item)
            case .journal: cv.dequeueConfiguredReusableCell(using: journalCell, for: ip, item: item)
            case .recent: cv.dequeueConfiguredReusableCell(using: recentCell, for: ip, item: item)
            case .search: cv.dequeueConfiguredReusableCell(using: searchCell, for: ip, item: item)
            default: cv.dequeueConfiguredReusableCell(using: pageCell, for: ip, item: item)
            }
        }
        dataSource.supplementaryViewProvider = { cv, kind, ip in
            cv.dequeueConfiguredReusableSupplementary(using: header, for: ip)
        }
        // Drag a page to reorder or nest it, like the Mac sidebar (your note).
        // Touch and hold lifts it (the context menu turns into a drag once you move).
        dataSource.reorderingHandlers.canReorderItem = { item in
            if case .page = item { return true }
            return false
        }
        dataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.didReorder(transaction)
        }
        dataSource.sectionSnapshotHandlers.willExpandItem = { [weak self] item in
            if case .page(let id) = item { self?.setExpanded(id, true) }
            if case .pinned(let id) = item { self?.setExpanded(id, true) }
        }
        dataSource.sectionSnapshotHandlers.willCollapseItem = { [weak self] item in
            if case .page(let id) = item { self?.setExpanded(id, false) }
            if case .pinned(let id) = item { self?.setExpanded(id, false) }
        }
    }

    private func didReorder(_ transaction: NSDiffableDataSourceTransaction<Section, Item>) {
        // This runs inside the data source's own apply: re-applying here
        // aborts ("applying snapshots reentrantly"). Put the list back on the
        // next turn instead (crash found on your phone).
        guard let pages = transaction.sectionTransactions.first(where: { $0.sectionIdentifier == .pages }) else {
            DispatchQueue.main.async { [weak self] in self?.applySnapshot() }
            return
        }
        let final = pages.finalSnapshot
        for change in pages.difference.insertions {
            guard case .insert(_, let item, _) = change, case .page(let id) = item else { continue }
            let parent = final.parent(of: item)
            var parentId: String?
            if case .page(let p)? = parent { parentId = p }
            if case .pinned(let p)? = parent { parentId = p }
            // The rows shown are the tree's minus pinned pages (they lead Pages): the page goes
            // before the shown page it was dropped above, among all its real siblings.
            let shown = (parent.map { final.snapshot(of: $0, includingParent: false).rootItems } ?? final.rootItems)
                .compactMap { item -> String? in if case .page(let i) = item { return i }; return nil }
            guard let at = shown.firstIndex(of: id) else { continue }
            let real = ((parentId.flatMap { tree.node($0)?.children } ?? tree.roots).map(\.id)).filter { $0 != id }
            let index = at + 1 < shown.count ? (real.firstIndex(of: shown[at + 1]) ?? real.count) : real.count
            // Undoable ("Undo Move Page"); a refused move plays the error haptic.
            let move = PageUndo.move(id, toParent: parentId, index: index)
            becomeFirstResponder()
            Task { @MainActor [weak self] in
                if await move.value {
                    Haptics.tick()
                } else {
                    // An invalid move (into its own subpage): put the list back.
                    self?.applySnapshot()
                }
            }
        }
    }

    private func setExpanded(_ id: String, _ on: Bool) {
        if on { expanded.insert(id) } else { expanded.remove(id) }
        UserDefaults.standard.set(Array(expanded), forKey: "BitLibraryExpanded")
    }

    /// Set while a page is being dragged: a store change (a sync, a save)
    /// then waits until the drop is over instead of rebuilding under the drag.
    private var pendingSnapshot = false

    private func applySnapshot() {
        if collectionView.hasActiveDrag || collectionView.hasActiveDrop {
            pendingSnapshot = true
            return
        }
        pendingSnapshot = false
        let animate = animateNextChange
        animateNextChange = false
        var sections: [Section] = [.today]
        // Saved searches before the pages (M6-8).
        if !searches.isEmpty { sections.append(.searches) }
        if !recent.isEmpty { sections.append(.recent) }
        // An empty vault has no "Pages" header over nothing (S-17); New Page is in the toolbar.
        if !tree.roots.isEmpty || !tree.pinned.isEmpty { sections.append(.pages) }
        // Titles and icons change without identity changes: the rows there now, first.
        var all = dataSource.snapshot()
        all.reconfigureItems(all.itemIdentifiers)
        dataSource.apply(all, animatingDifferences: false)
        // The sections themselves only when they change (a reset would undo a row's slide).
        if dataSource.snapshot().sectionIdentifiers != sections {
            var snap = NSDiffableDataSourceSnapshot<Section, Item>()
            snap.appendSections(sections)
            dataSource.apply(snap, animatingDifferences: false)
        }

        func apply(_ items: [Item], to section: Section) {
            var s = NSDiffableDataSourceSectionSnapshot<Item>()
            s.append(items)
            dataSource.apply(s, to: section, animatingDifferences: false)
        }
        apply([.today, .tasks, .journal], to: .today)
        if sections.contains(.searches) { apply(searches.map { .search($0.id) }, to: .searches) }
        if sections.contains(.recent) { apply(recent.map { .recent($0.id) }, to: .recent) }
        if sections.contains(.pages) { applyPages(animated: animate) }
    }

    /// Pages: the pinned pages first, in pin order, each with its subpages (the owner's
    /// note: one list, as the Mac's sidebar), then the tree without them, so a pinned
    /// page shows once.
    private func applyPages(animated: Bool) {
        var pages = NSDiffableDataSourceSectionSnapshot<Item>()
        func add(_ nodes: [PageTree.Node], to parent: Item?) {
            let shown = nodes.filter { !$0.summary.pinned }
            pages.append(shown.map { .page($0.id) }, to: parent)
            for n in shown where !n.children.isEmpty { add(n.children, to: .page(n.id)) }
        }
        for s in tree.pinned {
            pages.append([.pinned(s.id)])
            // A saved search's pinned row has no subpages; a collection's rows aren't nodes.
            if s.kind != .search, let node = tree.node(s.id) { add(node.children, to: .pinned(s.id)) }
        }
        add(tree.roots, to: nil)
        pages.expand(pages.items.filter {
            switch $0 { case .page(let id), .pinned(let id): expanded.contains(id); default: false }
        })
        dataSource.apply(pages, to: .pages, animatingDifferences: animated)
    }

    /// The next tree change animates (a pin toggled here): the row slides to its new place.
    private var animateNextChange = false

    /// Pins or unpins from the Library (the pin on a row, a swipe).
    private func setPinned(_ id: String, _ on: Bool) {
        animateNextChange = true
        Haptics.tick()
        Task { try? await App.store.setPinned(id, on) }
        // If no change comes (it was already so), the next unrelated one doesn't animate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.animateNextChange = false }
    }

    // MARK: - Selection

    /// A tap, Return on a hardware keyboard, a trackpad click: open the row
    /// (rows aren't selected, so nothing needs deselecting on the way back).
    override func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .today: openToday()
        case .tasks: openTasks()
        case .journal: openJournal()
        case .pinned(let id), .search(let id), .recent(let id), .page(let id): open(id, animated: true)
        }
    }

    func open(_ place: Place, animated: Bool, line: Int? = nil) {
        switch place {
        case .page(let id): open(id, animated: animated, line: line)
        case .journal: openJournal(animated: animated)
        case .tasks: openTasks(animated: animated)
        }
    }

    /// `keepSearch`: a search result opens over the results, as in Notes and Mail. Ending the search
    /// first played its dismiss animation (the Library showing for a moment) before the push, and
    /// Back now returns to the results.
    func open(_ id: String, animated: Bool, line: Int? = nil, keepSearch: Bool = false) {
        guard let nav = navigationController else { return }
        let editor = PageRouter.controller(for: id)
        (editor as? EditorViewController)?.startRevealLine = line
        if !keepSearch, navigationItem.searchController?.isActive == true { navigationItem.searchController?.isActive = false }
        nav.pushViewController(editor, animated: animated)
    }

    func openToday() {
        Task { @MainActor in
            if let p = try? await App.store.dailyPage(DailyNotes.today()) { open(p.id, animated: true) }
        }
    }

    /// The journal stream (5-1), today on top, ready to write.
    func openJournal(animated: Bool = true) {
        if navigationItem.searchController?.isActive == true { navigationItem.searchController?.isActive = false }
        navigationController?.pushViewController(JournalViewController(), animated: animated)
    }

    /// Tasks (5-3).
    func openTasks(animated: Bool = true) {
        if navigationItem.searchController?.isActive == true { navigationItem.searchController?.isActive = false }
        navigationController?.pushViewController(TasksViewController(), animated: animated)
    }

    func newPage(parent: String?) {
        PageHost.newPage(parent: parent, from: self)
    }

    // MARK: - Context menus and swipe actions

    private func pageId(at ip: IndexPath) -> String? {
        switch dataSource.itemIdentifier(for: ip) {
        case .pinned(let id), .search(let id), .recent(let id), .page(let id): id
        default: nil
        }
    }

    /// A Recent card lifts in a container outside its row: UIKit's default
    /// clips the lift (and its shadow) to the row's scroller (your note).
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                                 highlightPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        cardPreview(at: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                                 dismissalPreviewForItemAt indexPath: IndexPath) -> UITargetedPreview? {
        cardPreview(at: indexPath)
    }

    private func cardPreview(at indexPath: IndexPath) -> UITargetedPreview? {
        guard let cell = collectionView.cellForItem(at: indexPath) as? RecentCardCell else { return nil }
        let params = UIPreviewParameters()
        params.visiblePath = UIBezierPath(roundedRect: cell.bounds, cornerRadius: RecentCardCell.cornerRadius)
        params.backgroundColor = .secondarySystemGroupedBackground
        let center = view.convert(CGPoint(x: cell.bounds.midX, y: cell.bounds.midY), from: cell)
        return UITargetedPreview(view: cell, parameters: params, target: UIPreviewTarget(container: view, center: center))
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let id = pageId(at: ip), let s = tree.all[id] else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: s.kind == .search ? nil : {
            PagePreviewController(pageId: id)
        }) { [weak self] _ in
            guard let self else { return nil }
            return PageActions.menu(for: s, from: self, sourceView: collectionView.cellForItem(at: ip), onDeleted: {})
        }
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                 animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.open(id, animated: true) }
    }

    private func leadingSwipe(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = pageId(at: ip), let s = tree.all[id] else { return nil }
        let pin = UIContextualAction(style: .normal, title: s.pinned ? "Unpin" : "Pin") { [weak self] _, _, done in
            self?.setPinned(id, !s.pinned)
            done(true)
        }
        pin.image = UIImage(systemName: s.pinned ? "pin.slash.fill" : "pin.fill")
        pin.backgroundColor = .systemOrange
        return UISwipeActionsConfiguration(actions: [pin])
    }

    private func trailingSwipe(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let id = pageId(at: ip), let s = tree.all[id] else { return nil }
        // Full swipe trashes; shake or a three-finger swipe undoes it (no sheet).
        let trash = UIContextualAction(style: .destructive, title: "Trash") { [weak self] _, _, done in
            PageUndo.trash(id)
            self?.becomeFirstResponder()
            done(true)
        }
        trash.image = UIImage(systemName: "trash.fill")
        let move = UIContextualAction(style: .normal, title: "Move") { [weak self] _, _, done in
            guard let self else { return done(false) }
            present(UINavigationController(rootViewController: MovePageSheet(pageId: id)), animated: true)
            done(true)
        }
        move.image = UIImage(systemName: "folder.fill")
        move.backgroundColor = .systemIndigo
        return UISwipeActionsConfiguration(actions: s.kind == .daily || s.kind == .search ? [trash] : [trash, move])
    }

}

/// A Recent card: icon, title, a few lines of the page, when it was edited.
final class RecentCardCell: UICollectionViewCell {
    private let icon = UIImageView()
    private let title = UILabel()
    private let preview = UILabel()
    private let date = UILabel()
    /// The inset-grouped lists' rounding in iOS 27, which the cards match. No
    /// public API reads it (S-19): a list cell's background configuration says
    /// 0, the section's corners are drawn by the list itself.
    static let cornerRadius: CGFloat = 26

    override init(frame: CGRect) {
        super.init(frame: frame)
        var bg = UIBackgroundConfiguration.listCell()
        bg.backgroundColor = .secondarySystemGroupedBackground
        bg.cornerRadius = Self.cornerRadius
        backgroundConfiguration = bg
        icon.preferredSymbolConfiguration = .init(textStyle: .title3)
        icon.contentMode = .left
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.adjustsFontForContentSizeCategory = true
        preview.font = .preferredFont(forTextStyle: .caption1)
        preview.textColor = .secondaryLabel
        preview.numberOfLines = 3
        date.font = .preferredFont(forTextStyle: .caption2)
        date.textColor = .tertiaryLabel
        let stack = UIStackView(arrangedSubviews: [icon, title, preview, UIView(), date])
        stack.axis = .vertical
        stack.spacing = 4
        stack.setCustomSpacing(8, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ r: RecentPage) {
        icon.image = UIImage(systemName: r.summary.symbol)
        icon.tintColor = r.summary.tint ?? .tintColor
        title.text = r.summary.displayTitle
        preview.text = r.preview
        date.text = r.updatedAt.formatted(.relative(presentation: .named))
        accessibilityLabel = "\(r.summary.displayTitle), edited \(date.text ?? "")"
        isAccessibilityElement = true
    }
}

/// A Library row whose title, when too long for the row, fades out at its
/// end instead of ending in an ellipsis (the owner's note), so what follows it
/// (a count, the pin) stays clear.
final class FadingListCell: UICollectionViewListCell {
    private let fade = CAGradientLayer()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let text = (contentConfiguration as? UIListContentConfiguration)?.text,
              let label = Self.label(in: contentView, text: text) else { return }
        // The list's content view places its label in its own layout pass: run it first,
        // so the label has its real width (measured before it, every title was masked away).
        contentView.layoutIfNeeded()
        let clipped = label.bounds.width > 0 && label.intrinsicContentSize.width > label.bounds.width + 0.5
        guard clipped else { if label.layer.mask != nil { label.layer.mask = nil }; return }
        let width = min(28, label.bounds.width / 3)
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        if rtl { fade.startPoint = CGPoint(x: 1, y: 0.5); fade.endPoint = CGPoint(x: 0, y: 0.5) }
        fade.locations = [0, NSNumber(value: Double(1 - width / max(1, label.bounds.width))), 1]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = label.bounds
        CATransaction.commit()
        if label.layer.mask !== fade { label.layer.mask = fade }
    }

    /// The configuration's title label (the list content view's own subview).
    private static func label(in view: UIView, text: String) -> UILabel? {
        for v in view.subviews {
            if let l = v as? UILabel, l.text == text { return l }
            if let l = label(in: v, text: text) { return l }
        }
        return nil
    }
}

extension UIListContentConfiguration {
    /// A Library row's title: one line, clipped, which `FadingListCell` fades out.
    var oneFadingLine: Self {
        var c = self
        c.textProperties.numberOfLines = 1
        c.textProperties.lineBreakMode = .byClipping
        return c
    }
}

/// The pin on a pinned row's trailing edge: `pin.fill` in `secondaryLabel`,
/// a 44 pt target; a tap unpins.
final class PinButton: UIButton {
    init(unpin: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 28, height: 44))
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "pin.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        c.baseForegroundColor = .secondaryLabel
        c.contentInsets = .zero
        configuration = c
        accessibilityLabel = "Unpin"
        addAction(UIAction { _ in unpin() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: 28, height: 44) }

    /// 44 pt wide for the finger, though it takes 28 in the row.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: 0).contains(point)
    }
}

/// The tasks-left ring and count on the Today row. A ring is the one piece the
/// SDK has no stock control for (UIProgressView is a bar only).
final class TasksLeftView: UIView {
    private let ring: RingView
    private let count = UILabel()

    init(done: Int, total: Int) {
        ring = RingView(fraction: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
        super.init(frame: .zero)
        isAccessibilityElement = false
        count.text = String(total - done)
        count.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [ring, count])
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            ring.widthAnchor.constraint(equalToConstant: 16),
            ring.heightAnchor.constraint(equalToConstant: 16),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The ring itself: a track and the done fraction in the tint color.
final class RingView: UIView {
    private let track = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let fraction: CGFloat

    init(fraction: CGFloat) {
        self.fraction = fraction
        super.init(frame: .zero)
        for l in [track, progress] {
            l.fillColor = nil
            l.lineWidth = 3
            layer.addSublayer(l)
        }
        progress.lineCap = .round
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.updateColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        track.path = path
        progress.path = path
        progress.strokeEnd = fraction
        updateColors()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
    }

    private func updateColors() {
        track.strokeColor = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection).cgColor
        progress.strokeColor = tintColor.resolvedColor(with: traitCollection).cgColor
    }
}

// MARK: - Drag to move (pages only)

extension LibraryViewController: UICollectionViewDragDelegate, UICollectionViewDropDelegate {
    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        guard case .page(let id)? = dataSource.itemIdentifier(for: indexPath) else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider())
        item.localObject = id
        return [item]
    }

    /// A lifted row keeps a rounded shape on the row's own background (B2).
    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) else { return nil }
        let p = UIDragPreviewParameters()
        p.visiblePath = UIBezierPath(roundedRect: cell.bounds, cornerRadius: 16)
        p.backgroundColor = .secondarySystemGroupedBackground
        return p
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        guard session.localDragSession != nil, let ip = destinationIndexPath,
              dataSource.sectionIdentifier(for: ip.section) == .pages else {
            return UICollectionViewDropProposal(operation: .forbidden)
        }
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        // Reordering is done by the diffable data source (reorderingHandlers → didReorder).
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidEnd session: UIDropSession) {
        flushPendingSnapshot()
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: UIDragSession) {
        flushPendingSnapshot()
    }

    private func flushPendingSnapshot() {
        guard pendingSnapshot else { return }
        DispatchQueue.main.async { [weak self] in self?.applySnapshot() }
    }
}
