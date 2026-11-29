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
        // The untitled first section (Today, Journal) has no header row.
        let layout = UICollectionViewCompositionalLayout { section, environment in
            var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            config.headerMode = SidebarPage.sections[section].title == nil ? .none : .firstItemInSection
            return .list(using: config, layoutEnvironment: environment)
        }
        super.init(collectionViewLayout: layout)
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
            // Like folders in Notes: a page with children shows only the
            // outline chevron. Tapping the row opens the page; only the
            // chevron expands it (style .cell, not .header).
            cell.accessories = page.children.isEmpty
                ? [.disclosureIndicator()]
                : [.outlineDisclosure(options: .init(style: .cell))]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .header(let t): cv.dequeueConfiguredReusableCell(using: header, for: indexPath, item: t)
            case .page(let p): cv.dequeueConfiguredReusableCell(using: pageCell, for: indexPath, item: p)
            }
        }
        for (i, section) in SidebarPage.sections.enumerated() {
            var snapshot = NSDiffableDataSourceSectionSnapshot<Item>()
            func add(_ pages: [SidebarPage], to parent: Item?) {
                snapshot.append(pages.map(Item.page), to: parent)
                for p in pages where !p.children.isEmpty { add(p.children, to: .page(p)) }
            }
            if let title = section.title {
                let header = Item.header(title)
                snapshot.append([header])
                add(section.pages, to: header)
            } else {
                add(section.pages, to: nil)
            }
            snapshot.expand(snapshot.items)
            dataSource.apply(snapshot, to: i, animatingDifferences: false)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .page(let page) = dataSource.itemIdentifier(for: indexPath) else { return }
        open(page, animated: true)
    }

    func open(_ page: SidebarPage, animated: Bool) {
        let editor = EditorViewController(page: page)
        navigationController?.pushViewController(editor, animated: animated)
    }
}
