import UIKit
import BitKit

/// Tasks (5-3, M5-2): every open task line and dated collection row, grouped
/// Overdue / Today / Upcoming / No Date. A stock list under a large title; each
/// row has the editor's square checkbox. A checked item stays, checked, for a
/// moment before it leaves, so a tap isn't jarring.
final class TasksViewController: UICollectionViewController {

    nonisolated private struct Item: Hashable, Sendable {
        var group: TaskGroups.Group
        var id: String
    }

    private var dataSource: UICollectionViewDiffableDataSource<TaskGroups.Group, Item>!
    private var groups = TaskGroups()
    private var observation: StoreObservation?
    /// What each row shows, by id (the observed items plus the ones leaving).
    private var items: [String: TaskItem] = [:]
    /// Checked here and still on screen: where they were, until they leave.
    private var leaving: [String: (item: TaskItem, group: TaskGroups.Group, index: Int)] = [:]
    private var shown: [TaskGroups.Group: [Item]] = [:]
    private var today = DailyNotes.today()

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = "Tasks"
        navigationItem.largeTitleDisplayMode = .always
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: config)
        configureDataSource()
        observation = App.store.observeTasks { [weak self] g in
            self?.today = DailyNotes.today()
            self?.groups = g
            self?.applySnapshot()
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.observation = App.store.observeTasks { [weak self] g in
                    self?.today = DailyNotes.today()
                    self?.groups = g
                    self?.applySnapshot()
                }
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    // MARK: - Cells

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self, let task = items[item.id] else { return }
            self.configure(cell, task: task, checked: leaving[item.id] != nil)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, ip in
            guard let self, let group = dataSource.sectionIdentifier(for: ip.section) else { return }
            var c = UIListContentConfiguration.prominentInsetGroupedHeader()
            c.text = group.title
            if group == .overdue { c.textProperties.color = .systemRed }
            view.contentConfiguration = c
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: item)
        }
        dataSource.supplementaryViewProvider = { cv, _, ip in cv.dequeueConfiguredReusableSupplementary(using: header, for: ip) }
    }

    private func configure(_ cell: UICollectionViewListCell, task: TaskItem, checked: Bool) {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = task.text.isEmpty ? "Untitled" : task.text
        c.textProperties.color = checked ? .secondaryLabel : .label
        c.textProperties.numberOfLines = 3
        // The source page (a row's collection), then the date.
        let source = task.isRow ? (task.collection ?? "") : task.page.displayTitle
        let detail = NSMutableAttributedString(string: source, attributes: [.foregroundColor: UIColor.secondaryLabel])
        if let due = task.due {
            if !source.isEmpty { detail.append(NSAttributedString(string: ", ", attributes: [.foregroundColor: UIColor.secondaryLabel])) }
            let late = due < today && !checked
            detail.append(NSAttributedString(string: DailyNotes.dueWords(due, today: today),
                                             attributes: [.foregroundColor: late ? UIColor.systemRed : .secondaryLabel]))
        }
        c.secondaryAttributedText = detail
        c.secondaryTextProperties.font = .preferredFont(forTextStyle: .subheadline)
        c.textToSecondaryTextVerticalPadding = 2
        cell.contentConfiguration = c

        // The editor's box, its own 44 pt target.
        var b = UIButton.Configuration.plain()
        b.image = BitLook.taskBox(checked: checked)
        b.contentInsets = .init(top: 0, leading: 0, bottom: 0, trailing: 0)
        let box = UIButton(configuration: b, primaryAction: UIAction { [weak self] _ in self?.check(task) })
        box.frame = CGRect(x: 0, y: 0, width: 30, height: 44)
        box.accessibilityLabel = checked ? "Done" : "Mark as done"
        var accessories: [UICellAccessory] = [
            .customView(configuration: .init(customView: box, placement: .leading(), reservedLayoutWidth: .custom(30))),
        ]
        if task.repeats != nil {
            let repeatSymbol = UIImageView(image: UIImage(systemName: "arrow.clockwise",
                                                          withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)))
            repeatSymbol.tintColor = .tertiaryLabel
            repeatSymbol.accessibilityLabel = "Repeats \(task.repeats ?? "")"
            accessories.append(.customView(configuration: .init(customView: repeatSymbol, placement: .trailing(), reservedLayoutWidth: .actual)))
        }
        cell.accessories = accessories
    }

    // MARK: - Data

    private func applySnapshot() {
        items = [:]
        var shown: [TaskGroups.Group: [Item]] = [:]
        for group in TaskGroups.Group.allCases {
            var list = groups[group].map { t -> Item in
                items[t.id] = t
                return Item(group: group, id: t.id)
            }
            // A checked item stays where it was until it leaves (a repeating
            // task already shows under its next date: it doesn't stay twice).
            for (id, l) in leaving.sorted(by: { $0.value.index < $1.value.index }) where l.group == group {
                guard !groups[group].contains(where: { $0.id == id }), !list.contains(where: { $0.id == id }) else { continue }
                items[id] = l.item
                list.insert(Item(group: group, id: id), at: min(l.index, list.count))
            }
            shown[group] = list
        }
        // A repeating task that moved: drop its checked copy from where it left.
        for (id, l) in leaving where items[id] == nil { items[id] = l.item }
        self.shown = shown
        var snap = NSDiffableDataSourceSnapshot<TaskGroups.Group, Item>()
        for group in TaskGroups.Group.allCases where !(shown[group] ?? []).isEmpty {
            snap.appendSections([group])
            snap.appendItems(shown[group]!, toSection: group)
        }
        snap.reconfigureItems(snap.itemIdentifiers)
        dataSource.apply(snap, animatingDifferences: view.window != nil)
        setNeedsUpdateContentUnavailableConfiguration()
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard shown.values.allSatisfy(\.isEmpty) else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "checklist")
        c.text = "No Open Tasks"
        c.secondaryText = "Tasks you write in any page (- [ ]) and dated rows of your collections show up here."
        contentUnavailableConfiguration = c
    }

    /// The box: a task line toggles through the editor's path (a repeating one
    /// moves to its next date, M5-1); a row is marked done.
    private func check(_ task: TaskItem) {
        guard leaving[task.id] == nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let group = TaskGroups.Group.allCases.first { shown[$0]?.contains { $0.id == task.id } == true } ?? .noDate
        let index = shown[group]?.firstIndex { $0.id == task.id } ?? 0
        leaving[task.id] = (task, group, index)
        var snap = dataSource.snapshot()
        snap.reconfigureItems([Item(group: group, id: task.id)].filter { snap.indexOfItem($0) != nil })
        dataSource.apply(snap, animatingDifferences: false)
        if task.isRow {
            Task { try? await App.store.setRowDone(task.page.id, true) }
        } else {
            Task { try? await App.store.toggleTask(task.page.id, line: task.line) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.leaving[task.id] = nil
            self?.applySnapshot()
        }
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath), let task = items[item.id] else { return }
        open(task)
    }

    private func open(_ task: TaskItem) {
        let vc = PageRouter.controller(for: task.page.id)
        if !task.isRow, let editor = vc as? EditorViewController { editor.startLine = task.line }
        navigationController?.pushViewController(vc, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let item = dataSource.itemIdentifier(for: ip), let task = items[item.id] else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(children: [UIAction(title: "Open", image: UIImage(systemName: "doc.text")) { _ in self?.open(task) }])
        }
    }
}
