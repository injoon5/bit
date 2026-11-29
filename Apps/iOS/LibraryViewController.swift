import UIKit
import BitKit

/// The Library home (design D18 A), M0 stub: a stock inset-grouped list with
/// outline disclosure. Recent cards, search and the toolbar come in M1.
final class LibraryViewController: UICollectionViewController {

    nonisolated private enum Item: Hashable, Sendable {
        case today
        case header(String)
        case page(SidebarPage)
    }

    /// M0 stub. M1 counts these from the "Due today" mirror of dated tasks.
    private let todayTasks = (done: 2, total: 5)
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!

    init() {
        // The untitled first section is the Today card: no header row.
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
        // Design D18 A, "today2": two lines (Today + the date), then the
        // tasks-left ring and count, then the chevron. No icon.
        let todayCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [todayTasks] cell, _, _ in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = "Today"
            content.textProperties.font = .preferredFont(forTextStyle: .headline)
            content.secondaryText = Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
            content.secondaryTextProperties.color = .secondaryLabel
            content.textToSecondaryTextVerticalPadding = 1
            content.directionalLayoutMargins.top = 11
            content.directionalLayoutMargins.bottom = 11
            cell.contentConfiguration = content
            let left = todayTasks.total - todayTasks.done
            let tasks = TasksLeftView(done: todayTasks.done, total: todayTasks.total)
            cell.accessories = [
                .customView(configuration: .init(customView: tasks, placement: .trailing(), reservedLayoutWidth: .actual)),
                .disclosureIndicator(),
            ]
            cell.accessibilityValue = left == 1 ? "1 task left" : "\(left) tasks left"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .today: cv.dequeueConfiguredReusableCell(using: todayCell, for: indexPath, item: item)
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
                // Journal isn't a row on iPhone: the design opens daily notes
                // from the calendar button in the bottom bar (M1).
                snapshot.append([.today])
            }
            snapshot.expand(snapshot.items)
            dataSource.apply(snapshot, to: i, animatingDifferences: false)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .today:
            if let today = SidebarPage.all.first(where: { $0.id == "today" }) { open(today, animated: true) }
        case .page(let page):
            open(page, animated: true)
        default:
            break
        }
    }

    func open(_ page: SidebarPage, animated: Bool) {
        let editor = EditorViewController(page: page)
        navigationController?.pushViewController(editor, animated: animated)
    }
}

/// The tasks-left ring and count on the Today row. A ring is the one piece the
/// SDK has no stock control for (UIProgressView is a bar only).
private final class TasksLeftView: UIView {
    private let track = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let ring = UIView()
    private let count = UILabel()
    private let fraction: CGFloat

    init(done: Int, total: Int) {
        fraction = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        super.init(frame: .zero)
        isAccessibilityElement = false
        for layer in [track, progress] {
            layer.fillColor = nil
            layer.lineWidth = 3
            ring.layer.addSublayer(layer)
        }
        progress.lineCap = .round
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
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.updateColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = ring.bounds.insetBy(dx: 1.5, dy: 1.5)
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
