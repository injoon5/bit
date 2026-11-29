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
    private var observation: StoreObservation?
    private let linger = TaskLinger()
    private var items: [String: TaskItem] = [:]
    private var today = DailyNotes.today()
    /// Each shown task's box (for the tick).
    private var boxes: [String: UIButton] = [:]

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = Place.tasks.title
        navigationItem.largeTitleDisplayMode = .always
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        // Swipes mirror the context menu (no gesture is the only path).
        config.leadingSwipeActionsConfigurationProvider = { [weak self] ip in self?.leadingSwipe(ip) }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.trailingSwipe(ip) }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout.list(using: config)
        // New Task: a task line at the end of today's note, ready to type.
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.newTask() })
        add.accessibilityLabel = "New Task"
        navigationItem.rightBarButtonItem = add
        configureDataSource()
        linger.onChange = { [weak self] in self?.applySnapshot() }
        observation = App.store.observeTasks { [weak self] g in
            self?.today = DailyNotes.today()
            self?.linger.update(g)
            self?.applySnapshot()
        }
    }

    /// First responder while shown, so shake and ⌘Z reach the undo manager.
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    // MARK: - Cells

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self, let task = items[item.id] else { return }
            self.configure(cell, task: task)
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

    private func configure(_ cell: UICollectionViewListCell, task: TaskItem) {
        let checked = task.checked
        var c = UIListContentConfiguration.subtitleCell()
        c.text = task.text.isEmpty ? PageText.untitled : task.text
        c.textProperties.color = checked ? .secondaryLabel : .label
        c.textProperties.numberOfLines = 3
        // The source page (a row's collection), then the date. A task in a
        // daily note says Journal (its day's long title next to the date read
        // twice: "Monday, November 16, Nov 16"), or nothing when due that day.
        let source: String
        if task.isRow {
            source = task.collection ?? ""
        } else if task.page.kind == .daily, task.due != nil {
            source = task.page.dailyDate == task.due ? "" : Place.journal.title ?? "Journal"
        } else {
            source = task.page.displayTitle
        }
        let detail = NSMutableAttributedString(string: source, attributes: [.foregroundColor: UIColor.secondaryLabel])
        if let due = task.due {
            if !source.isEmpty { detail.append(NSAttributedString(string: ", ", attributes: [.foregroundColor: UIColor.secondaryLabel])) }
            detail.append(NSAttributedString(string: DailyNotes.dueWords(due, today: today),
                                             attributes: [.foregroundColor: task.isOverdue(today: today) ? UIColor.systemRed : .secondaryLabel]))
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
        box.addAction(UIAction { _ in Haptics.prepare() }, for: .touchDown)
        box.frame = CGRect(x: 0, y: 0, width: 30, height: 44)
        boxes[task.id] = box
        box.accessibilityLabel = checked ? "Done" : "Mark as done"
        var accessories: [UICellAccessory] = [
            .customView(configuration: .init(customView: box, placement: .leading(), reservedLayoutWidth: .custom(30))),
        ]
        if let repeatSymbol = UIImageView.repeatSymbol(for: task) {
            accessories.append(.customView(configuration: .init(customView: repeatSymbol, placement: .trailing(), reservedLayoutWidth: .actual)))
        }
        cell.accessories = accessories
    }

    // MARK: - Data

    private func applySnapshot() {
        items = [:]
        boxes = [:]
        var snap = NSDiffableDataSourceSnapshot<TaskGroups.Group, Item>()
        for (group, list) in linger.shown {
            snap.appendSections([group])
            snap.appendItems(list.map { t in
                items[t.id] = t
                return Item(group: group, id: t.id)
            }, toSection: group)
        }
        snap.reconfigureItems(snap.itemIdentifiers)
        dataSource.apply(snap, animatingDifferences: view.window != nil)
        setNeedsUpdateContentUnavailableConfiguration()
    }

    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard linger.shown.isEmpty else { contentUnavailableConfiguration = nil; return }
        var c = UIContentUnavailableConfiguration.empty()
        c.image = UIImage(systemName: "checklist")
        c.text = "No Open Tasks"
        c.secondaryText = "Tasks you write in any page (- [ ]) and dated rows of your collections show up here."
        contentUnavailableConfiguration = c
    }

    /// The box: a task line toggles through the editor's path (a repeating one
    /// moves to its next date, M5-1); a row is marked done.
    private func check(_ task: TaskItem) {
        guard !linger.contains(task.id) else { return }
        Haptics.tick()
        linger.check(task)
        // Only its box changes, in place.
        var snap = dataSource.snapshot()
        for (group, list) in linger.shown {
            guard let t = list.first(where: { $0.id == task.id }) else { continue }
            items[t.id] = t
            snap.reconfigureItems([Item(group: group, id: t.id)].filter { snap.indexOfItem($0) != nil })
        }
        dataSource.apply(snap, animatingDifferences: false)
        // The new box presses in and springs back (wave.md candidate 1).
        if let box = boxes[task.id] { BitMotion.tick(box) }
    }

    /// Today's note, a new task line at its end, the keyboard up.
    private func newTask() {
        Task { @MainActor in
            guard let today = try? await App.store.dailyPage(DailyNotes.today()) else { return }
            let editor = EditorViewController(pageId: today.id)
            editor.startNewTask = true
            navigationController?.pushViewController(editor, animated: true)
        }
    }

    // MARK: - Swipes (Reschedule) and the menu

    private func task(at ip: IndexPath) -> TaskItem? {
        dataSource.itemIdentifier(for: ip).flatMap { items[$0.id] }
    }

    /// Leading: Tomorrow (a full swipe) and Next Week.
    private func leadingSwipe(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let task = task(at: ip), !task.checked else { return nil }
        let actions = TaskReschedule.choices().dropFirst().filter { $0.iso != task.due }.map { c in
            let a = UIContextualAction(style: .normal, title: c.title) { _, _, done in
                Task { await TaskReschedule.reschedule(task, to: c.iso) }
                done(true)
            }
            a.image = UIImage(systemName: c.symbol)
            a.backgroundColor = c.title == "Tomorrow" ? .systemOrange : .systemIndigo
            return a
        }
        return actions.isEmpty ? nil : UISwipeActionsConfiguration(actions: actions)
    }

    /// Trailing: Reschedule… (a date).
    private func trailingSwipe(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let task = task(at: ip), !task.checked else { return nil }
        let pick = UIContextualAction(style: .normal, title: "Reschedule") { [weak self] _, _, done in
            TaskReschedule.pickDate(for: task, from: self)
            done(true)
        }
        pick.image = UIImage(systemName: "calendar")
        pick.backgroundColor = .systemBlue
        return UISwipeActionsConfiguration(actions: [pick])
    }

    // MARK: - Selection

    /// A tap, Return or a trackpad click opens the task where it's written.
    override func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        guard let task = task(at: indexPath) else { return }
        open(task)
    }

    private func open(_ task: TaskItem) {
        let vc = PageRouter.controller(for: task.page.id)
        if !task.isRow, let editor = vc as? EditorViewController { editor.startLine = task.line }
        navigationController?.pushViewController(vc, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let task = task(at: ip) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            var top: [UIMenuElement] = [UIAction(title: "Open", image: UIImage(systemName: "doc.text")) { [weak self] _ in self?.open(task) }]
            if !task.checked {
                top.append(UIAction(title: "Mark as Done", image: UIImage(systemName: "checkmark.square")) { [weak self] _ in self?.check(task) })
            }
            var sections = [UIMenu(options: .displayInline, children: top)]
            if !task.checked { sections.append(UIMenu(options: .displayInline, children: [TaskReschedule.menu(for: task, from: self)])) }
            return UIMenu(children: sections)
        }
    }
}
