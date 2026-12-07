import UIKit
import BitKit
import BitTextKit

/// Results for the toolbar search field (design 07): recents when empty, then
/// fuzzy title matches (with 초성) and full-text hits with a snippet. `#`
/// alone lists every tag with its page count (`#ta` the tags starting
/// so, above the pages); a tag row searches it. Save Search keeps the query
/// as a saved search: a small button at the end of the results'
/// header (D-32), while the query is new.
final class SearchResultsViewController: UICollectionViewController, UISearchResultsUpdating, UISearchControllerDelegate {
    private let onOpen: (String) -> Void
    private var results: [SearchResult] = []
    private var tags: [TagCount] = []
    private var canSave = false
    private weak var searchController: UISearchController?
    /// The saved searches' queries (the Library passes them on): Save Search hides for one of them.
    var savedQueries: Set<String> = [] {
        didSet { if savedQueries != oldValue, isViewLoaded { updateSaveHeader() } }
    }
    /// Whether the results' header (with Save Search) shows.
    private var showsSaveHeader = false
    private static let tagPrefix = "tag:"
    private var tree = PageTree([])
    private let runner = PageSearch.Runner()
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!

    init(onOpen: @escaping (String) -> Void) {
        self.onOpen = onOpen
        // The list layout is made in viewDidLoad (its sections ask this controller).
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.keyboardDismissMode = .onDrag
        // The results' section has a header only while Save Search shows in it.
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] section, env in
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.headerMode = section == 1 && self?.showsSaveHeader == true ? .supplementary : .none
            return .list(using: config, layoutEnvironment: env)
        }
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let r = results.first(where: { $0.id == id }) else { return }
            var content = UIListContentConfiguration.subtitleCell()
            content.text = r.summary.displayTitle
            content.image = UIImage(systemName: r.summary.symbol)
            content.imageProperties.tintColor = r.summary.tint
            content.secondaryText = r.snippet.isEmpty ? tree.locationLabel(of: r.summary) : r.snippet
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 2
            cell.contentConfiguration = content
        }
        let tagCell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let t = tags.first(where: { Self.tagPrefix + $0.id == id }) else { return }
            var content = UIListContentConfiguration.valueCell()
            content.text = "#" + t.tag
            content.secondaryText = t.count == 1 ? "1 page" : "\(t.count) pages"
            cell.contentConfiguration = content
        }
        let header = UICollectionView.SupplementaryRegistration<SaveSearchHeader>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, _ in
            view.onSave = { [weak self] in
                guard let self else { return }
                SavedSearches.save(shownQuery, from: self)
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, id in
            if id.hasPrefix(Self.tagPrefix) { return cv.dequeueConfiguredReusableCell(using: tagCell, for: ip, item: id) }
            return cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: id)
        }
        dataSource.supplementaryViewProvider = { cv, _, ip in
            cv.dequeueConfiguredReusableSupplementary(using: header, for: ip)
        }
    }

    /// Save Search shows for a query that isn't empty, `#` alone, or saved already.
    private func updateSaveHeader() {
        let show = canSave && !savedQueries.contains(shownQuery)
        guard show != showsSaveHeader else { return }
        showsSaveHeader = show
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private var debounce: Timer?
    private var lastQuery: String?

    /// The tree is the Library's (the app's shared one), read once per search
    /// session, not per keystroke.
    func willPresentSearchController(_ searchController: UISearchController) {
        tree = PageFeed.shared.tree
        lastQuery = nil
    }

    private var dismissing = false

    func willDismissSearchController(_ searchController: UISearchController) {
        // Closing clears the field; rebuilding the list now would run during
        // the dismiss animation (the hitch you saw). Do nothing until it's gone.
        dismissing = true
        debounce?.invalidate()
        runner.cancel()
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        dismissing = false
        lastQuery = nil
    }

    func updateSearchResults(for searchController: UISearchController) {
        self.searchController = searchController
        guard !dismissing, searchController.isActive else { return }
        let q = searchController.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        guard q != lastQuery else { return }
        lastQuery = q
        debounce?.invalidate()
        if q.isEmpty || tree.all.isEmpty {
            if tree.all.isEmpty { tree = PageFeed.shared.tree }
            run(q)
        } else {
            // Typing doesn't wait on full-text search: run it when the keys pause.
            debounce = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.run(q) }
            }
        }
    }

    /// Shows `q`'s results: the title matches at once, the full-text hits when
    /// the store's search (off the main thread) returns; `completed` then.
    func run(_ q: String, completed: (() -> Void)? = nil) {
        // Tags: `#` alone lists them all; `#ta` the ones starting so, above the pages.
        let tagQuery = q.hasPrefix("#") && !q.contains(" ") ? String(q.dropFirst()).lowercased() : nil
        tags = tagQuery.map { prefix in App.store.allTags().filter { prefix.isEmpty || $0.tag.lowercased().hasPrefix(prefix) && $0.tag.lowercased() != prefix } } ?? []
        canSave = !q.isEmpty && q != "#"
        guard q != "#" else {
            runner.cancel()
            show([], for: q, complete: true)
            completed?()
            return
        }
        runner.run(q, tree: tree, whenEmpty: { [tree] in Array(RecentPages.ids.compactMap { tree.all[$0] }.prefix(15)) }) { [weak self] results, complete in
            self?.show(results, for: q, complete: complete)
            if complete { completed?() }
        }
    }

    private func show(_ results: [SearchResult], for q: String, complete: Bool) {
        self.results = results
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0, 1])
        let tagItems = tags.map { Self.tagPrefix + $0.id }
        snap.appendItems(tagItems, toSection: 0)
        snap.appendItems(results.map(\.id), toSection: 1)
        snap.reconfigureItems(results.map(\.id) + tagItems)
        dataSource.apply(snap, animatingDifferences: false)
        shownQuery = q
        shownComplete = complete
        updateSaveHeader()
        setNeedsUpdateContentUnavailableConfiguration()
    }

    /// The query the list shows results for, and whether they're all in.
    private var shownQuery = ""
    private var shownComplete = true

    /// Nothing found: the stock search empty state, naming the query.
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard results.isEmpty, tags.isEmpty, !shownQuery.isEmpty, shownComplete else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.search()
        c.image = UIImage(named: "bit.search")
        c.text = shownQuery == "#" ? "No Tags" : "No Results for “\(shownQuery)”"
        c.secondaryText = shownQuery == "#" ? "Tags you write with # show here." : "Check the spelling or try a new search."
        contentUnavailableConfiguration = c
    }

    /// A tap, Return or a trackpad click opens the page.
    override func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        if id.hasPrefix(Self.tagPrefix), let t = tags.first(where: { Self.tagPrefix + $0.id == id }) {
            // A tag searches it.
            searchController?.searchBar.text = "#" + t.tag
            return
        }
        onOpen(id)
    }

    /// Touch and hold a result: the page's preview and the shared page menu.
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip), ip.section == 1,
              let s = tree.all[id] ?? App.store.summary(id) else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { [weak self] _ in
            guard let self else { return nil }
            return PageActions.menu(for: s, from: self, sourceView: collectionView.cellForItem(at: ip),
                                    open: { [weak self] in self?.onOpen(id) }, onDeleted: {})
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                 animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.onOpen(id) }
    }
}

/// The results' header: Save Search at its end, small, in the tint (D-32),
/// with a 44 pt target; nothing at its start.
private final class SaveSearchHeader: UICollectionReusableView {
    var onSave: (() -> Void)?
    private let button = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "plus.magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline))
        c.imagePadding = 5
        c.attributedTitle = AttributedString("Save Search", attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .subheadline)]))
        c.baseForegroundColor = .tintColor
        c.contentInsets = .init(top: 0, leading: 8, bottom: 0, trailing: 0)
        button.configuration = c
        button.contentHorizontalAlignment = .trailing
        button.accessibilityHint = "Keeps this search in the Library"
        button.addAction(UIAction { [weak self] _ in self?.onSave?() }, for: .primaryActionTriggered)
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
