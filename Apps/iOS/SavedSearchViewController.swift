import UIKit
import BitKit
import BitTextKit

/// A saved search: its live results in a stock inset-grouped list
/// (title, then where the page is or the matching text), kept current as
/// pages change. The ⋯ menu is the page menu for a search: Rename, Edit
/// Query, Pin, Icon & Color, Move to Trash. Restored like any page (by id).
final class SavedSearchViewController: UICollectionViewController {
    let searchId: String
    private var query = ""
    private var results: [SearchResult] = []
    private var tree = PageTree([])
    private var pageObservation: StoreObservation?
    private var resultsObservation: StoreObservation?
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!

    init(searchId: String) {
        self.searchId = searchId
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        navigationItem.largeTitleDisplayMode = .always
        // Made once; the page menu is read when it opens.
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let s = App.store.summary(self.searchId) else { return completion([]) }
                completion(PageActions.menu(for: s, from: self, sourceView: nil, onDeleted: {}).children)
            },
        ]))
        more.accessibilityLabel = "More"
        more.identifier = BarItemID.more
        navigationItem.rightBarButtonItem = more
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let r = results.first(where: { $0.id == id }) else { return }
            var content = UIListContentConfiguration.subtitleCell()
            content.text = r.summary.displayTitle
            content.image = UIImage(systemName: r.summary.symbol)
            content.imageProperties.tintColor = r.summary.tint
            let path = tree.locationLabel(of: r.summary)
            content.secondaryText = r.snippet.isEmpty ? path : r.snippet
            content.secondaryTextProperties.color = .secondaryLabel
            content.secondaryTextProperties.numberOfLines = 2
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, _ in
            guard let self else { return }
            var content = UIListContentConfiguration.groupedHeader()
            content.text = query.isEmpty ? nil : "\(results.count == 1 ? "1 page" : "\(results.count) pages") for “\(query)”"
            view.contentConfiguration = content
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, id in
            cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: id)
        }
        dataSource.supplementaryViewProvider = { cv, _, ip in cv.dequeueConfiguredReusableSupplementary(using: header, for: ip) }
        pageObservation = App.store.observePage(searchId) { [weak self] page in self?.pageChanged(page) }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showToolbar(false, animated: animated)
    }

    private func pageChanged(_ page: Page?) {
        guard let page, page.trashedAt == nil else {
            navigationController?.popViewController(animated: true)
            return
        }
        let title = page.title.isEmpty ? PageText.untitled : page.title
        if self.title != title {
            self.title = title
            navigationItem.backButtonTitle = title
        }
        let q = page.query ?? ""
        guard q != query || resultsObservation == nil else { return }
        query = q
        // The search runs again when what it read changes.
        resultsObservation = App.store.observeSearchResults(q) { [weak self] r in self?.show(r) }
    }

    private func show(_ r: [SearchResult]) {
        results = r
        tree = PageTree(App.store.summaries())
        var snap = NSDiffableDataSourceSnapshot<Int, String>()
        snap.appendSections([0])
        snap.appendItems(r.map(\.id))
        snap.reconfigureItems(r.map(\.id))
        dataSource.apply(snap, animatingDifferences: false)
        // The header's count.
        snap.reloadSections([0])
        dataSource.apply(snap, animatingDifferences: false)
        setNeedsUpdateContentUnavailableConfiguration()
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard results.isEmpty, dataSource != nil else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.search()
        c.image = UIImage(named: "bit.search")
        c.text = query.isEmpty ? "No Query" : "No Results for “\(query)”"
        c.secondaryText = query.isEmpty ? "Edit the query to search your pages." : "Pages that match will show here."
        contentUnavailableConfiguration = c
    }

    private func open(_ id: String) {
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        if let id = dataSource.itemIdentifier(for: indexPath) { open(id) }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip), let s = App.store.summary(id) else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { [weak self] _ in
            guard let self else { return nil }
            return PageActions.menu(for: s, from: self, sourceView: collectionView.cellForItem(at: ip), open: { [weak self] in self?.open(id) }, onDeleted: {})
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                 animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.open(id) }
    }

    override var canBecomeFirstResponder: Bool { PageUndo.manager.canUndo || PageUndo.manager.canRedo }
    override var undoManager: UndoManager? { PageUndo.manager }
}

/// Save Search and Edit Query: the name or the query in a prompt.
enum SavedSearches {
    static func save(_ query: String, from host: UIViewController?) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        CollectionSupport.ask(.init("Save Search", value: q), from: host) { name in
            let n = name.trimmingCharacters(in: .whitespaces)
            Task {
                do {
                    _ = try await App.store.createSearch(name: n.isEmpty ? q : n, query: q)
                    Haptics.success()
                } catch { CollectionSupport.failed(error) }
            }
        }
    }

    static func editQuery(_ id: String, from host: UIViewController?) {
        CollectionSupport.ask(.init("Edit Query", value: App.store.page(id)?.query ?? ""), from: host) { q in
            Task { try? await App.store.setQuery(id, q) }
        }
    }

    static func rename(_ id: String, from host: UIViewController?) {
        CollectionSupport.ask(.init("Rename Search", value: App.store.page(id)?.title ?? ""), from: host) { name in
            let n = name.trimmingCharacters(in: .whitespaces)
            guard !n.isEmpty else { return }
            Task { try? await App.store.rename(id, to: n) }
        }
    }
}
