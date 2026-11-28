import UIKit
import BitKit

/// The Library home (design D18 A), M0 stub: a stock inset-grouped list with
/// outline disclosure. Recent cards, search and the toolbar come in M1.
final class LibraryViewController: UICollectionViewController {

    nonisolated private enum Item: Hashable, Sendable {
        case header(String)
        case page(SidebarPage)
    }
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .firstItemInSection
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        title = "Library"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let header = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, _, title in
            var content = UIListContentConfiguration.header()
            content.text = title
            cell.contentConfiguration = content
        }
        let pageCell = UICollectionView.CellRegistration<UICollectionViewListCell, SidebarPage> { cell, _, page in
            var content = UIListContentConfiguration.cell()
            content.text = page.title
            content.image = UIImage(systemName: page.symbol)
            cell.contentConfiguration = content
            cell.accessories = page.children.isEmpty
                ? [.disclosureIndicator()]
                : [.outlineDisclosure(options: .init(style: .header))]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .header(let t): cv.dequeueConfiguredReusableCell(using: header, for: indexPath, item: t)
            case .page(let p): cv.dequeueConfiguredReusableCell(using: pageCell, for: indexPath, item: p)
            }
        }
        for (i, section) in SidebarPage.sections.enumerated() {
            var snapshot = NSDiffableDataSourceSectionSnapshot<Item>()
            let header = Item.header(section.title ?? "Today")
            snapshot.append([header])
            func add(_ pages: [SidebarPage], to parent: Item) {
                snapshot.append(pages.map(Item.page), to: parent)
                for p in pages where !p.children.isEmpty { add(p.children, to: .page(p)) }
            }
            add(section.pages, to: header)
            snapshot.expand(snapshot.items)
            dataSource.apply(snapshot, to: i, animatingDifferences: false)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .page(let page) = dataSource.itemIdentifier(for: indexPath), page.children.isEmpty else { return }
        open(page, animated: true)
    }

    func open(_ page: SidebarPage, animated: Bool) {
        let editor = EditorViewController(page: page)
        navigationController?.pushViewController(editor, animated: animated)
    }
}
