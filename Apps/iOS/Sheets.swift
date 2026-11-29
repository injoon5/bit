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

    func updateSearchResults(for searchController: UISearchController) {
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
final class JournalSheet: UIViewController, UICalendarSelectionSingleDateDelegate, UICalendarViewDelegate {
    private let days: Set<String>
    private let onPick: (String) -> Void

    init(days: Set<String>, onPick: @escaping (String) -> Void) {
        self.days = days
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
        title = "Journal"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Today", primaryAction: UIAction { [weak self] _ in
            self?.pick(DailyNotes.today())
        })
        let calendar = UICalendarView()
        calendar.calendar = .current
        calendar.delegate = self
        calendar.selectionBehavior = UICalendarSelectionSingleDate(delegate: self)
        calendar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(calendar)
        NSLayoutConstraint.activate([
            calendar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: -8),
            calendar.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            calendar.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
        guard let y = dateComponents.year, let m = dateComponents.month, let d = dateComponents.day else { return nil }
        return days.contains(String(format: "%04d-%02d-%02d", y, m, d)) ? .default() : nil
    }

    func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
        guard let c = dateComponents, let y = c.year, let m = c.month, let d = c.day else { return }
        pick(String(format: "%04d-%02d-%02d", y, m, d))
    }

    private func pick(_ iso: String) {
        dismiss(animated: true) { [onPick] in onPick(iso) }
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
final class PageSettingsSheet: UITableViewController {
    private let pageId: String
    private let text: String

    init(pageId: String, text: String) {
        self.pageId = pageId
        self.text = text
        super.init(style: .insetGrouped)
        title = "Page"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 1 }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 0 ? "Font" : "Width"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 1 else { return nil }
        let words = PageText.wordCount(text)
        let minutes = max(1, Int((Double(words) / 230).rounded()))
        return "\(words.formatted()) words · \(text.count.formatted()) characters · \(minutes) min read"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        cell.selectionStyle = .none
        let page = App.store.page(pageId)
        let control: UISegmentedControl
        if indexPath.section == 0 {
            control = UISegmentedControl(items: ["SF Pro", "New York"])
            control.selectedSegmentIndex = page?.font == PageFont.newYork.rawValue ? 1 : 0
            control.addAction(UIAction { [pageId] action in
                let c = action.sender as! UISegmentedControl
                let width = App.store.page(pageId)?.width
                Task { try? await App.store.setSettings(pageId, font: c.selectedSegmentIndex == 1 ? PageFont.newYork.rawValue : PageFont.sfPro.rawValue, width: width) }
            }, for: .valueChanged)
        } else {
            control = UISegmentedControl(items: ["Narrow", "Standard", "Wide"])
            control.selectedSegmentIndex = PageWidth.allCases.firstIndex { $0.rawValue == (page?.width ?? PageWidth.standard.rawValue) } ?? 1
            control.addAction(UIAction { [pageId] action in
                let c = action.sender as! UISegmentedControl
                let font = App.store.page(pageId)?.font
                Task { try? await App.store.setSettings(pageId, font: font, width: PageWidth.allCases[c.selectedSegmentIndex].rawValue) }
            }, for: .valueChanged)
        }
        control.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            control.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            control.topAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.topAnchor),
            control.bottomAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.bottomAnchor),
        ])
        return cell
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
