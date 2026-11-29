import UIKit
import BitKit
import BitTextKit

// MARK: - Search (quick open)

/// Results for the toolbar search field (design 07): recents when empty, then
/// fuzzy title matches (with 초성) and full-text hits with a snippet.
final class SearchResultsViewController: UICollectionViewController, UISearchResultsUpdating, UISearchControllerDelegate {
    private let onOpen: (String) -> Void
    private var results: [SearchResult] = []
    private var tree = PageTree([])
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!

    init(onOpen: @escaping (String) -> Void) {
        self.onOpen = onOpen
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .none
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.keyboardDismissMode = .onDrag
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let r = results.first(where: { $0.id == id }) else { return }
            var content = UIListContentConfiguration.subtitleCell()
            content.text = r.summary.displayTitle
            content.image = UIImage(systemName: r.summary.symbol)
            content.imageProperties.tintColor = r.summary.tint
            let path = r.summary.kind == .daily ? "Journal" : tree.path(of: r.id)
            content.secondaryText = r.snippet.isEmpty ? path : r.snippet
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 2
            cell.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, id in
            cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: id)
        }
    }

    private var debounce: Timer?
    private var lastQuery: String?

    /// The tree is read once per search session, not per keystroke.
    func willPresentSearchController(_ searchController: UISearchController) {
        tree = PageTree(App.store.summaries())
        lastQuery = nil
    }

    private var dismissing = false

    func willDismissSearchController(_ searchController: UISearchController) {
        // Closing clears the field; rebuilding the list now would run during
        // the dismiss animation (the hitch you saw). Do nothing until it's gone.
        dismissing = true
        debounce?.invalidate()
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        dismissing = false
        lastQuery = nil
    }

    func updateSearchResults(for searchController: UISearchController) {
        guard !dismissing, searchController.isActive else { return }
        let q = searchController.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        guard q != lastQuery else { return }
        lastQuery = q
        debounce?.invalidate()
        if q.isEmpty || tree.all.isEmpty {
            if tree.all.isEmpty { tree = PageTree(App.store.summaries()) }
            run(q)
        } else {
            // Typing doesn't wait on full-text search: run it when the keys pause.
            debounce = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.run(q) }
            }
        }
    }

    private func run(_ q: String) {
        if q.isEmpty {
            results = RecentPages.ids.compactMap { tree.all[$0] }.prefix(15).map { SearchResult(summary: $0, snippet: "", titleMatch: true) }
        } else {
            let fuzzy = tree.all.values.compactMap { s in FuzzyMatch.score(q, s.displayTitle).map { (s, $0) } }
                .sorted { $0.1 > $1.1 }.prefix(10).map { SearchResult(summary: $0.0, snippet: "", titleMatch: true) }
            var seen = Set(fuzzy.map(\.id))
            results = fuzzy + App.store.search(q).filter { seen.insert($0.id).inserted }
        }
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(results.map(\.id))
        snap.reconfigureItems(results.map(\.id))
        dataSource.apply(snap, animatingDifferences: false)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        onOpen(id)
    }
}

// MARK: - Page actions (context menu, editor ⋯ menu)

enum PageActions {
    static func menu(for s: PageSummary, from vc: UIViewController, sourceView: UIView?,
                     onNewSubpage: @escaping () -> Void, onDeleted: @escaping () -> Void,
                     extra: [UIMenuElement] = []) -> UIMenu {
        var top: [UIMenuElement] = [
            UIAction(title: s.pinned ? "Unpin" : "Pin", image: UIImage(systemName: s.pinned ? "pin.slash" : "pin")) { _ in
                Task { try? await App.store.setPinned(s.id, !s.pinned) }
            },
        ]
        if s.kind != .daily && s.kind != .template {
            top.append(UIAction(title: "New Subpage", image: UIImage(systemName: "plus")) { _ in onNewSubpage() })
            top.append(UIAction(title: "Move…", image: UIImage(systemName: "folder")) { _ in
                vc.present(UINavigationController(rootViewController: MovePageSheet(pageId: s.id)), animated: true)
            })
        }
        top.append(UIAction(title: "Icon & Color…", image: UIImage(systemName: "paintpalette")) { _ in
            let nav = UINavigationController(rootViewController: IconPickerSheet(pageId: s.id))
            nav.sheetPresentationController?.detents = [.medium(), .large()]
            vc.present(nav, animated: true)
        })
        let share = UIMenu(options: .displayInline, children: extra + [
            UIAction(title: "Export as Markdown", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                ShareExport.markdown(rootId: s.id, name: s.displayTitle, from: vc, sourceView: sourceView)
            },
        ])
        let trash = UIAction(title: "Move to Trash", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            Task { @MainActor in
                try? await App.store.trash(s.id)
                onDeleted()
            }
        }
        return UIMenu(children: [UIMenu(options: .displayInline, children: top), share,
                                 UIMenu(options: .displayInline, children: s.kind == .template ? [] : [trash])])
    }
}

/// The context menu preview: the real page, small and read-only (design 05).
final class PagePreviewController: UIViewController {
    private let pageId: String
    init(pageId: String) {
        self.pageId = pageId
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 360, height: 420)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let tv = BitTextView(theme: .iPhone)
        tv.automaticFullLayout = false
        tv.isEditable = false
        tv.isSelectable = false
        tv.load(App.store.page(pageId)?.body ?? "")
        if let font = App.store.page(pageId)?.font.flatMap(PageFont.init(rawValue:)) {
            var theme = tv.engine.theme
            theme.font = font
            tv.engine.theme = theme
        }
        view = tv
    }
}

// MARK: - Move

/// Move… (design 11): the page tree as a list; pick the new parent.
final class MovePageSheet: UITableViewController {
    private let pageId: String
    private var rows: [(summary: PageSummary?, depth: Int)] = []

    init(pageId: String) {
        self.pageId = pageId
        super.init(style: .insetGrouped)
        title = "Move"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let tree = PageTree(App.store.summaries())
        rows = [(nil, 0)]
        func add(_ nodes: [PageTree.Node], depth: Int) {
            for n in nodes where n.id != pageId {   // a page can't move into itself or its children
                rows.append((n.summary, depth))
                add(n.children, depth: depth + 1)
            }
        }
        add(tree.roots, depth: 0)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let n = PageTree(App.store.summaries()).childCount(of: pageId)
        return n == 0 ? nil : "Its \(n == 1 ? "subpage moves" : "\(n) subpages move") with it."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "c", for: indexPath)
        var content = UIListContentConfiguration.cell()
        let row = rows[indexPath.row]
        content.text = row.summary?.displayTitle ?? "Top Level"
        content.image = UIImage(systemName: row.summary?.symbol ?? "square.stack")
        content.imageProperties.tintColor = row.summary?.tint
        content.directionalLayoutMargins.leading += CGFloat(row.depth) * 20
        cell.contentConfiguration = content
        let current = App.store.summary(pageId)?.parentId
        cell.accessoryType = row.summary?.id == current ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let parent = rows[indexPath.row].summary?.id
        let id = pageId
        Task { @MainActor in
            try? await App.store.move(id, toParent: parent, index: Int.max)
            dismiss(animated: true)
        }
    }
}

// MARK: - Journal

/// The calendar button (M0-16): a stock `UICalendarView`; days with a note are marked.
final class JournalSheet: UIViewController, FittingSheet {
    private let onPick: (String) -> Void
    private let month: MonthGridView
    /// The sheet is exactly as tall as the month it shows.
    private(set) var fittingHeight: CGFloat = 380

    init(days: Set<String>, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        month = MonthGridView(days: days)
        super.init(nibName: nil, bundle: nil)
        title = "Journal"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Today", primaryAction: UIAction { [weak self] _ in
            self?.pick(DailyNotes.today())
        })
        month.onPick = { [weak self] iso in self?.pick(iso) }
        month.onResize = { [weak self] in self?.view.setNeedsLayout() }
        month.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(month)
        NSLayoutConstraint.activate([
            month.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            month.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            month.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = month.frame.maxY + 8
        if abs(height - fittingHeight) > 1 {
            fittingHeight = height
            refit()
        }
    }

    private func pick(_ iso: String) {
        dismiss(animated: true) { [onPick] in onPick(iso) }
    }
}

/// A compact month calendar for the Journal sheet (M2-23). UIKit has no
/// stock calendar with shorter rows: `UICalendarView`'s ~67 pt rows can't be
/// squeezed, and the inline date picker can't mark days. This copies
/// `UICalendarView`'s look (month title with chevrons, weekday symbols, today
/// in the accent color, a dot under days that have a note) with 44 pt rows:
/// a 34 pt day circle and the dot in its own space below it.
/// Swipe left or right for the next or previous month.
final class MonthGridView: UIView {
    var onPick: ((String) -> Void)?
    var onResize: (() -> Void)?
    private let days: Set<String>
    private var calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = JournalSettings.firstWeekday       // Settings ▸ Journal (Monday by default)
        return c
    }()
    private var shown: Date
    private let title = UILabel()
    private let grid = UIStackView()
    private static let row: CGFloat = 44

    init(days: Set<String>) {
        self.days = days
        let c = Calendar.current
        shown = c.date(from: c.dateComponents([.year, .month], from: Date())) ?? Date()
        super.init(frame: .zero)

        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.accessibilityTraits = .header
        func chevron(_ name: String, _ label: String, _ delta: Int) -> UIButton {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: name)
            config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .semibold)
            let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.move(delta) })
            b.accessibilityLabel = label
            return b
        }
        let header = UIStackView(arrangedSubviews: [title, UIView(), chevron("chevron.left", "Previous month", -1),
                                                    chevron("chevron.right", "Next month", 1)])
        header.alignment = .center
        header.spacing = 4

        let symbols = UIStackView()
        symbols.distribution = .fillEqually
        let short = calendar.shortStandaloneWeekdaySymbols
        for i in 0..<7 {
            let l = UILabel()
            l.text = short[(i + calendar.firstWeekday - 1) % 7].uppercased()
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.textColor = .tertiaryLabel
            l.textAlignment = .center
            l.isAccessibilityElement = false
            symbols.addArrangedSubview(l)
        }

        grid.axis = .vertical
        grid.distribution = .fillEqually

        let stack = UIStackView(arrangedSubviews: [header, symbols, grid])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(6, after: symbols)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for (direction, delta) in [(UISwipeGestureRecognizer.Direction.left, 1), (.right, -1)] {
            let swipe = UISwipeGestureRecognizer(target: self, action: delta > 0 ? #selector(nextMonth) : #selector(previousMonth))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func nextMonth() { move(1) }
    @objc private func previousMonth() { move(-1) }

    private func move(_ delta: Int) {
        guard let d = calendar.date(byAdding: .month, value: delta, to: shown) else { return }
        shown = d
        UIView.transition(with: grid, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2, options: .transitionCrossDissolve) {
            self.reload()
        }
        onResize?()
    }

    private func reload() {
        title.text = shown.formatted(.dateTime.month(.wide).year())
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let count = calendar.range(of: .day, in: .month, for: shown)?.count ?? 30
        let weekday = calendar.component(.weekday, from: shown)
        let lead = (weekday - calendar.firstWeekday + 7) % 7
        let weeks = Int(ceil(Double(lead + count) / 7))
        let today = DailyNotes.today()
        let ym = calendar.dateComponents([.year, .month], from: shown)
        for w in 0..<weeks {
            let row = UIStackView()
            row.distribution = .fillEqually
            row.heightAnchor.constraint(equalToConstant: Self.row).isActive = true
            for d in 0..<7 {
                let day = w * 7 + d - lead + 1
                guard day >= 1, day <= count else { row.addArrangedSubview(UIView()); continue }
                let iso = String(format: "%04d-%02d-%02d", ym.year ?? 0, ym.month ?? 0, day)
                row.addArrangedSubview(dayButton(day, iso: iso, isToday: iso == today, hasNote: days.contains(iso)))
            }
            grid.addArrangedSubview(row)
        }
    }

    private func dayButton(_ day: Int, iso: String, isToday: Bool, hasNote: Bool) -> UIView {
        var config = UIButton.Configuration.plain()
        config.attributedTitle = AttributedString("\(day)", attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 20, weight: isToday ? .semibold : .regular)]))
        config.baseForegroundColor = isToday ? .tintColor : .label
        config.contentInsets = .zero
        if isToday {
            config.background.backgroundColor = .tintColor.withAlphaComponent(0.15)
            config.background.cornerRadius = 17
        }
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onPick?(iso) })
        b.translatesAutoresizingMaskIntoConstraints = false
        let cell = UIView()
        cell.addSubview(b)
        NSLayoutConstraint.activate([
            b.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            b.topAnchor.constraint(equalTo: cell.topAnchor, constant: 1),
            b.widthAnchor.constraint(equalToConstant: 34),
            b.heightAnchor.constraint(equalToConstant: 34),
        ])
        if hasNote {
            let dot = UIView()
            dot.backgroundColor = .tertiaryLabel
            dot.layer.cornerRadius = 2
            dot.isUserInteractionEnabled = false
            dot.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(dot)
            NSLayoutConstraint.activate([
                dot.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                dot.topAnchor.constraint(equalTo: b.bottomAnchor, constant: 3),
                dot.widthAnchor.constraint(equalToConstant: 4),
                dot.heightAnchor.constraint(equalToConstant: 4),
            ])
        }
        let date = DailyNotes.date(fromISO: iso).map { $0.formatted(date: .complete, time: .omitted) } ?? iso
        b.accessibilityLabel = isToday ? "Today, \(date)" : date
        b.accessibilityValue = hasNote ? "Has a note" : nil
        return cell
    }
}

// MARK: - Trash

final class TrashViewController: UITableViewController {
    private var items: [TrashedPage] = []
    private var observation: StoreObservation?

    init() {
        super.init(style: .insetGrouped)
        title = "Trash"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
        observation = App.store.observeTrash { [weak self] items in
            self?.items = items
            self?.tableView.reloadData()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        items.isEmpty ? "The Trash is empty." : "Pages are deleted after 30 days."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "c", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = items[indexPath.row].summary.displayTitle
        content.secondaryText = items[indexPath.row].trashedAt.formatted(.relative(presentation: .named))
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: items[indexPath.row].summary.symbol)
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = items[indexPath.row].id
        let delete = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
            Task { try? await App.store.deleteForever(id) }
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    override func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = items[indexPath.row].id
        let restore = UIContextualAction(style: .normal, title: "Restore") { _, _, done in
            Task { try? await App.store.restore(id) }
            done(true)
        }
        restore.backgroundColor = .systemBlue
        return UISwipeActionsConfiguration(actions: [restore])
    }
}

// MARK: - "Aa"

/// The page's "Aa" sheet (design 03): font, width, counts. Stock inset-grouped
/// list with segmented controls.
/// A sheet whose medium-ish detent is exactly its content's height.
protocol FittingSheet: UIViewController {
    var fittingHeight: CGFloat { get }
}

extension FittingSheet {
    /// Re-reads `fittingHeight` (the detent resolver asks the sheet for it).
    func refit() {
        guard let sheet = navigationController?.sheetPresentationController ?? sheetPresentationController else { return }
        sheet.animateChanges { sheet.invalidateDetents() }
    }
}

extension UIViewController {
    /// Presents `root` in a sheet that fits its content (and can grow to large).
    func presentFitting(_ root: some FittingSheet) {
        let nav = UINavigationController(rootViewController: root)
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.custom(identifier: .init("fit")) { [weak root] ctx in
                min(ctx.maximumDetentValue, root?.fittingHeight ?? 400)
            }, .large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }
}

/// The page's "Aa" sheet (PLAN §1), redesigned in M2 (your note): two font
/// tiles that preview themselves (like Books' themes), the width as a
/// segmented control, the counts as a footnote, and a sheet exactly that tall.
final class PageSettingsSheet: UIViewController, FittingSheet {
    private let pageId: String
    private let text: String
    private var fontTiles: [UIButton] = []
    private let content = UIStackView()
    private(set) var fittingHeight: CGFloat = 300

    init(pageId: String, text: String) {
        self.pageId = pageId
        self.text = text
        super.init(nibName: nil, bundle: nil)
        title = "Page"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let page = App.store.page(pageId)
        let current = page?.font == PageFont.newYork.rawValue ? PageFont.newYork : .sfPro

        let tiles = UIStackView()
        tiles.axis = .horizontal
        tiles.spacing = 12
        tiles.distribution = .fillEqually
        for font in [PageFont.sfPro, .newYork] {
            let base = UIFont.systemFont(ofSize: 34, weight: .regular)
            let face = font == .newYork ? (base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 34) } ?? base) : base
            var config = UIButton.Configuration.gray()
            config.attributedTitle = AttributedString("Aa", attributes: AttributeContainer([.font: face]))
            config.attributedSubtitle = AttributedString(font == .newYork ? "New York" : "SF Pro",
                                                         attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .footnote)]))
            config.titleAlignment = .center
            config.titlePadding = 2
            config.cornerStyle = .large
            config.contentInsets = .init(top: 12, leading: 8, bottom: 10, trailing: 8)
            let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.pick(font) })
            b.configurationUpdateHandler = { [weak self] button in
                guard let self else { return }
                let selected = button.tag == 1
                var c = button.configuration
                c?.background.strokeColor = selected ? .tintColor : .clear
                c?.background.strokeWidth = selected ? 2 : 0
                c?.baseForegroundColor = .label
                button.configuration = c
                _ = self
            }
            b.tag = font == current ? 1 : 0
            b.accessibilityLabel = font == .newYork ? "New York" : "SF Pro"
            b.accessibilityTraits = font == current ? [.button, .selected] : .button
            fontTiles.append(b)
            tiles.addArrangedSubview(b)
        }

        let width = UISegmentedControl(items: PageWidth.allCases.map { w in
            switch w { case .narrow: "Narrow"; case .standard: "Standard"; case .wide: "Wide" }
        })
        width.selectedSegmentIndex = PageWidth.allCases.firstIndex { $0.rawValue == (page?.width ?? PageWidth.standard.rawValue) } ?? 1
        width.addAction(UIAction { [pageId] action in
            let c = action.sender as! UISegmentedControl
            let font = App.store.page(pageId)?.font
            Task { try? await App.store.setSettings(pageId, font: font, width: PageWidth.allCases[c.selectedSegmentIndex].rawValue) }
        }, for: .valueChanged)

        // Share (D12, M4), as one inset card: the mode (a stock pop-up), the
        // link with Copy, then Share / Edit Link / Update. A caption says what
        // the mode means.
        let setting = ShareSetting(page?.share)
        let signedIn = SyncController.shared.isSignedIn
        let shareIndex = setting == nil ? 0 : setting!.mode == .snapshot ? 1 : 2
        let share = UIButton(configuration: .plain())
        share.showsMenuAsPrimaryAction = true
        share.changesSelectionAsPrimaryAction = true
        share.menu = UIMenu(children: ["Off", "Snapshot", "Live"].enumerated().map { i, title in
            UIAction(title: title, state: i == shareIndex ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.showLink(ShareService.shared.setMode(i == 0 ? nil : i == 1 ? .snapshot : .live, for: self.pageId))
            }
        })
        share.isEnabled = signedIn
        share.configuration?.contentInsets = .init(top: 6, leading: 8, bottom: 6, trailing: 0)
        share.accessibilityLabel = "Share link"
        share.setContentHuggingPriority(.required, for: .horizontal)
        let shareLabel = UILabel()
        shareLabel.text = "Share Link"
        shareLabel.font = .preferredFont(forTextStyle: .body)
        let modeRow = row([shareLabel, UIView(), share])

        linkLabel.font = .preferredFont(forTextStyle: .callout)
        linkLabel.textColor = .secondaryLabel
        linkLabel.lineBreakMode = .byTruncatingMiddle
        // The link gives way (truncates in the middle); the copy button never leaves the card.
        linkLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let copy = UIButton(configuration: .plain(), primaryAction: UIAction { [weak self] _ in
            guard let self, let slug = ShareSetting(App.store.page(self.pageId)?.share)?.slug else { return }
            UIPasteboard.general.url = ShareService.shared.url(slug)
            self.copied()
        })
        copy.configuration?.image = UIImage(systemName: "square.on.square")   // doc.on.doc's folded corner read as a dent
        // Same size as the pop-up's chevron column, on the card's 16 pt edge.
        copy.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .regular)
        copy.configuration?.baseForegroundColor = .tintColor
        copy.configuration?.contentInsets = .zero
        copy.widthAnchor.constraint(equalToConstant: 22).isActive = true
        copy.setContentCompressionResistancePriority(.required, for: .horizontal)
        copy.accessibilityLabel = "Copy Link"
        copy.setContentHuggingPriority(.required, for: .horizontal)
        copyButton = copy
        let linkLine = row([linkLabel, copy])
        linkLine.spacing = 12

        func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> UIButton {
            var c = UIButton.Configuration.plain()
            c.title = title
            c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))
            c.imagePadding = 6
            c.contentInsets = .zero
            c.titleTextAttributesTransformer = .init { var a = $0; a.font = .preferredFont(forTextStyle: .subheadline); return a }
            return UIButton(configuration: c, primaryAction: UIAction { _ in run() })
        }
        let send = action("Share", "square.and.arrow.up") { [weak self] in
            guard let self, let slug = ShareSetting(App.store.page(self.pageId)?.share)?.slug else { return }
            let vc = UIActivityViewController(activityItems: [ShareService.shared.url(slug)], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = self.linkSection
            self.present(vc, animated: true)
        }
        let edit = action("Edit Link", "pencil") { [weak self] in self?.editLink() }
        let update = action("Update", "arrow.clockwise") { [weak self] in
            guard let self else { return }
            let id = self.pageId
            Task { try? await ShareService.shared.publish(id) }
        }
        updateButton = update
        let actions = UIStackView(arrangedSubviews: [send, edit, update])
        actions.distribution = .fillEqually
        let actionLine = row([actions])

        linkSection.axis = .vertical
        linkSection.addArrangedSubview(separator())
        linkSection.addArrangedSubview(linkLine)
        linkSection.addArrangedSubview(separator())
        linkSection.addArrangedSubview(actionLine)
        let card = UIStackView(arrangedSubviews: [modeRow, linkSection])
        card.axis = .vertical
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        caption.font = .preferredFont(forTextStyle: .footnote)
        caption.textColor = .secondaryLabel
        caption.numberOfLines = 0
        let shareGroup = UIStackView(arrangedSubviews: [card, captionWrap])
        shareGroup.axis = .vertical
        shareGroup.spacing = 6
        captionWrap.addSubview(caption)
        caption.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            caption.topAnchor.constraint(equalTo: captionWrap.topAnchor),
            caption.bottomAnchor.constraint(equalTo: captionWrap.bottomAnchor),
            caption.leadingAnchor.constraint(equalTo: captionWrap.leadingAnchor, constant: 16),
            caption.trailingAnchor.constraint(equalTo: captionWrap.trailingAnchor, constant: -16),
        ])
        showLink(setting)

        // Counts: characters and words (your note), as two figures.
        let counts = PageText.stats(text)
        func figure(_ n: Int, _ noun: String) -> UIView {
            let number = UILabel()
            number.text = n.formatted()
            number.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .title3).pointSize, weight: .semibold)
            let label = UILabel()
            label.text = n == 1 ? noun : noun + "s"
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            let v = UIStackView(arrangedSubviews: [number, label])
            v.axis = .vertical
            v.alignment = .center
            v.spacing = 1
            return v
        }
        let stats = UIStackView(arrangedSubviews: [figure(counts.characters, "character"), figure(counts.words, "word")])
        stats.spacing = 44
        let statsLine = UIStackView(arrangedSubviews: [UIView(), stats, UIView()])
        statsLine.distribution = .equalCentering

        content.axis = .vertical
        content.spacing = 20
        content.addArrangedSubview(tiles)
        content.addArrangedSubview(width)
        content.addArrangedSubview(shareGroup)
        content.addArrangedSubview(statsLine)
        content.setCustomSpacing(12, after: tiles)
        content.setCustomSpacing(24, after: shareGroup)
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            content.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    /// A 44 pt row inside the share card (16 pt insets).
    private func row(_ views: [UIView]) -> UIStackView {
        let r = UIStackView(arrangedSubviews: views)
        r.alignment = .center
        r.spacing = 8
        r.isLayoutMarginsRelativeArrangement = true
        r.directionalLayoutMargins = .init(top: 0, leading: 16, bottom: 0, trailing: 16)
        r.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return r
    }

    /// A hairline inset like a list's.
    private func separator() -> UIView {
        let wrap = UIView()
        let line = UIView()
        line.backgroundColor = .separator
        line.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(line)
        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 1 / 3),
            line.topAnchor.constraint(equalTo: wrap.topAnchor),
            line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 16),
            line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor),
        ])
        return wrap
    }

    /// Copy: the icon turns into a check for a moment.
    private func copied() {
        copyButton?.configuration?.image = UIImage(systemName: "checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyButton?.configuration?.image = UIImage(systemName: "square.on.square")
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = content.frame.maxY + 12
        if abs(height - fittingHeight) > 1 {
            fittingHeight = height
            refit()
        }
    }

    // MARK: - Share

    private let linkLabel = UILabel()
    private let linkSection = UIStackView()
    private let caption = UILabel()
    private let captionWrap = UIView()
    private var updateButton: UIButton?
    private var copyButton: UIButton?

    private func showLink(_ setting: ShareSetting?) {
        linkSection.isHidden = setting == nil
        updateButton?.isHidden = setting?.mode != .snapshot
        if let setting {
            let url = ShareService.shared.url(setting.slug)
            linkLabel.text = (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "") + url.path()
        }
        let meaning: String = switch setting?.mode {
        case nil: "Only you can see this page."
        case .snapshot: "Anyone with the link sees the page as it was when you shared it. Update publishes your changes."
        case .live: "Anyone with the link sees the page as it is now. It follows your edits within a few seconds."
        }
        caption.text = SyncController.shared.isSignedIn ? meaning : "Sign in to sync in Settings to share pages."
        view.setNeedsLayout()
    }

    /// Your own link instead of the random one; checked on the server first.
    private func editLink() {
        guard let current = ShareSetting(App.store.page(pageId)?.share) else { return }
        let alert = UIAlertController(title: "Edit Link", message: "3 to 64 letters, digits or hyphens. A short word is easy to guess.", preferredStyle: .alert)
        alert.addTextField { $0.text = current.slug; $0.autocapitalizationType = .none; $0.autocorrectionType = .no; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Save", style: .default) { [weak self] _ in
            guard let self else { return }
            let slug = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespaces)
            let id = self.pageId
            Task { @MainActor in
                do {
                    guard ShareSetting.isValid(slug) else { throw SyncError.server(400) }
                    try await ShareService.shared.setSlug(slug, for: id)
                    self.showLink(ShareSetting(mode: current.mode, slug: slug))
                } catch {
                    let a = UIAlertController(title: "Couldn’t use that link", message: ShareSetting.isValid(slug) ? error.localizedDescription
                                              : "Use 3 to 64 letters, digits or hyphens.", preferredStyle: .alert)
                    a.addAction(UIAlertAction(title: "OK", style: .default))
                    self.present(a, animated: true)
                }
            }
        })
        present(alert, animated: true)
    }

    private func pick(_ font: PageFont) {
        for b in fontTiles {
            b.tag = b.accessibilityLabel == (font == .newYork ? "New York" : "SF Pro") ? 1 : 0
            b.accessibilityTraits = b.tag == 1 ? [.button, .selected] : .button
            b.setNeedsUpdateConfiguration()
        }
        let width = App.store.page(pageId)?.width
        Task { try? await App.store.setSettings(pageId, font: font.rawValue, width: width) }
    }
}

// MARK: - Icon & color (Q-P)

/// A stock color row and a stock symbol grid in one sheet.
final class IconPickerSheet: UICollectionViewController {
    nonisolated private enum Item: Hashable, Sendable { case color(String?), symbol(String) }
    private let pageId: String
    private var symbol: String?
    private var color: String?
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init(pageId: String) {
        self.pageId = pageId
        let page = App.store.page(pageId)
        symbol = page?.icon
        color = page?.iconColor
        let layout = UICollectionViewCompositionalLayout { section, _ in
            let side: CGFloat = section == 0 ? 36 : 48
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(side), heightDimension: .absolute(side)))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side)),
                                                           subitems: [item])
            group.interItemSpacing = .flexible(6)
            let s = NSCollectionLayoutSection(group: group)
            s.interGroupSpacing = 8
            s.contentInsets = .init(top: 12, leading: 20, bottom: 12, trailing: 20)
            if section == 0 { s.orthogonalScrollingBehavior = .continuous; s.interGroupSpacing = 10 }
            return s
        }
        super.init(collectionViewLayout: layout)
        title = "Icon"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var defaultSymbol: String { App.store.page(pageId)?.kind.defaultSymbol ?? "doc.text" }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Reset", primaryAction: UIAction { [weak self] _ in
            self?.symbol = nil
            self?.color = nil
            self?.save()
        })
        let colorCell = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .color(let c) = item else { return }
            var content = UIListContentConfiguration.cell()
            let selected = c == color
            content.image = UIImage(systemName: selected ? "checkmark.circle.fill" : "circle.fill")
            content.imageProperties.tintColor = c.flatMap(IconColor.init(rawValue:))?.platformColor ?? .tintColor
            content.imageProperties.preferredSymbolConfiguration = .init(pointSize: 28)
            content.directionalLayoutMargins = .zero
            cell.contentConfiguration = content
            cell.accessibilityLabel = c.flatMap(IconColor.init(rawValue:))?.name ?? "Default color"
            cell.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        let symbolCell = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .symbol(let name) = item else { return }
            var content = UIListContentConfiguration.cell()
            content.image = UIImage(systemName: name)
            content.imageProperties.tintColor = color.flatMap(IconColor.init(rawValue:))?.platformColor ?? .secondaryLabel
            content.imageProperties.preferredSymbolConfiguration = .init(textStyle: .title3)
            content.directionalLayoutMargins = .init(top: 8, leading: 8, bottom: 8, trailing: 8)
            cell.contentConfiguration = content
            var bg = UIBackgroundConfiguration.clear()
            bg.cornerRadius = 10
            bg.backgroundColor = (symbol ?? defaultSymbol) == name ? .tertiarySystemFill : .clear
            cell.backgroundConfiguration = bg
            cell.accessibilityLabel = name
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            switch item {
            case .color: cv.dequeueConfiguredReusableCell(using: colorCell, for: ip, item: item)
            case .symbol: cv.dequeueConfiguredReusableCell(using: symbolCell, for: ip, item: item)
            }
        }
        var snap = NSDiffableDataSourceSnapshot<Int, Item>()
        snap.appendSections([0, 1])
        snap.appendItems([.color(nil)] + IconColor.allCases.map { .color($0.rawValue) }, toSection: 0)
        snap.appendItems(PageSymbols.curated.map(Item.symbol), toSection: 1)
        dataSource.apply(snap, animatingDifferences: false)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .color(let c): color = c
        case .symbol(let s): symbol = s
        default: return
        }
        UISelectionFeedbackGenerator().selectionChanged()
        save()
    }

    private func save() {
        let s = symbol == defaultSymbol ? nil : symbol
        let c = color
        let id = pageId
        Task { try? await App.store.setIcon(id, symbol: s, color: c) }
        var snap = dataSource.snapshot()
        snap.reconfigureItems(snap.itemIdentifiers)
        dataSource.apply(snap, animatingDifferences: false)
    }
}

// MARK: - Export

enum ShareExport {
    static func markdown(rootId: String?, name: String, from vc: UIViewController, sourceView: UIView? = nil,
                         sourceItem: UIBarButtonItem? = nil) {
        Task { @MainActor in
            do {
                let zip = try await Export.zip(pages: App.store.pagesForExport(), rootId: rootId, name: MarkdownExporter.fileName(name))
                let share = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
                if let sourceItem { share.popoverPresentationController?.sourceItem = sourceItem }
                else { share.popoverPresentationController?.sourceView = sourceView ?? vc.view }
                vc.present(share, animated: true)
            } catch {
                let alert = UIAlertController(title: "Couldn't export", message: "\(error)", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                vc.present(alert, animated: true)
            }
        }
    }
}
