import UIKit
import BitKit
import BitTextKit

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

    private var defaultSymbol: String { PageIcon.defaultSymbol(pageId) }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItem?.style = .prominent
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
            content.imageProperties.tintColor = IconColor.platformColor(c) ?? .tintColor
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
            content.imageProperties.tintColor = IconColor.platformColor(color) ?? .secondaryLabel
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
        PageIcon.save(pageId: pageId, symbol: symbol, color: color)
        var snap = dataSource.snapshot()
        snap.reconfigureItems(snap.itemIdentifiers)
        dataSource.apply(snap, animatingDifferences: false)
    }
}
