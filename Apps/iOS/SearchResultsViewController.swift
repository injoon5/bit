import UIKit
import BitKit
import BitTextKit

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
            content.secondaryText = r.snippet.isEmpty ? tree.locationLabel(of: r.summary) : r.snippet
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
        results = PageSearch.results(query: q, tree: tree) { [tree] in Array(RecentPages.ids.compactMap { tree.all[$0] }.prefix(15)) }
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(results.map(\.id))
        snap.reconfigureItems(results.map(\.id))
        dataSource.apply(snap, animatingDifferences: false)
        shownQuery = q
        setNeedsUpdateContentUnavailableConfiguration()
    }

    /// The query the list shows results for.
    private var shownQuery = ""

    /// Nothing found: the stock search empty state, naming the query.
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard results.isEmpty, !shownQuery.isEmpty else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.search()
        c.text = "No Results for “\(shownQuery)”"
        c.secondaryText = "Check the spelling or try a new search."
        contentUnavailableConfiguration = c
    }

    /// A tap, Return or a trackpad click opens the page.
    override func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        onOpen(id)
    }

    /// Touch and hold a result: the page's preview and the shared page menu.
    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip), let s = tree.all[id] ?? App.store.summary(id) else { return nil }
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
