import UIKit
import BitKit

/// Tasks: every open task line and dated collection row, by section:
/// Overdue, Today, each of the next six days, Later, No Date (`TaskSection`).
///
/// A plain list on the page's own background, one line a task: the editor's
/// checkbox, the title, the date at the right; the page a task is written in
/// shows as a small second line only when it says something. A New Task row
/// leads the list: type, Return, and the task is in today's note, due today.
/// A checked item stays, checked and struck, for a moment before it leaves.
/// Hold a task and drag it (tap others to take them along) onto a day to move
/// it there; the empty days of the coming week show while one is dragged.
/// Overdue's header moves all of them to today. Every reschedule undoes.
final class TasksViewController: UICollectionViewController, UITextFieldDelegate, UICollectionViewDragDelegate, UICollectionViewDropDelegate {

    nonisolated private enum Section: Hashable, Sendable {
        case add
        case group(TaskSection)
        case empty
    }

    nonisolated private enum Item: Hashable, Sendable {
        case add
        case task(TaskSection, String)
        /// An empty day while a task is dragged: room to drop it.
        case slot(TaskSection)
        case empty
    }

    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var observation: StoreObservation?
    private let linger = TaskLinger()
    private var items: [String: TaskItem] = [:]
    private var counts: [TaskSection: Int] = [:]
    private var today = DailyNotes.today()
    /// The task ticked a moment ago: its row animates the tick when it is next configured.
    private var justChecked: String?
    private weak var addField: UITextField?

    init() {
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = Place.tasks.title
        navigationItem.largeTitleDisplayMode = .always
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.headerMode = .supplementary
        config.headerTopPadding = 14
        // Swipes mirror the context menu (no gesture is the only path).
        config.leadingSwipeActionsConfigurationProvider = { [weak self] ip in self?.leadingSwipe(ip) }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] ip in self?.trailingSwipe(ip) }
        config.itemSeparatorHandler = { [weak self] ip, separator in
            var separator = separator
            // The New Task row and the empty note stand alone.
            if case .task? = self?.dataSource.itemIdentifier(for: ip) {} else { separator.bottomSeparatorVisibility = .hidden }
            return separator
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] section, environment in
            var config = config
            // No header over the New Task row or the empty note.
            if case .group? = self?.dataSource.sectionIdentifier(for: section) {} else { config.headerMode = .none }
            return NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        }
        collectionView.collectionViewLayout = layout
        collectionView.backgroundColor = .systemBackground
        collectionView.keyboardDismissMode = .interactive
        // Drag a task onto a day (off by default on iPhone).
        collectionView.dragDelegate = self
        collectionView.dropDelegate = self
        collectionView.dragInteractionEnabled = true
        // New Task: the caret in the row at the top.
        let add = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in self?.beginNewTask() })
        add.accessibilityLabel = "New Task"
        navigationItem.rightBarButtonItem = add
        configureDataSource()
        linger.onChange = { [weak self] in self?.applySnapshot() }
        linger.undoManager = { PageUndo.manager }
        observation = App.store.observeTasks { [weak self] g in
            self?.today = DailyNotes.today()
            self?.linger.update(g)
            self?.applySnapshot()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    /// Shake, the three-finger swipe and ⌘Z reach "Undo Complete Task" and "Undo Reschedule" (`PageUndo.manager`, as the Library).
    override var canBecomeFirstResponder: Bool { PageUndo.manager.canUndo || PageUndo.manager.canRedo }
    override var undoManager: UndoManager? { PageUndo.manager }

    /// Leaving Tasks: ticked tasks leave now, not after the pause.
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        linger.flush()
    }

    // MARK: - Cells

    private func configureDataSource() {
        let taskCell = UICollectionView.CellRegistration<TaskListCell, Item> { [weak self] cell, _, item in
            guard let self, case .task(let section, let id) = item, let task = items[id] else { return }
            let animate = justChecked == id && task.checked
            if animate { justChecked = nil }
            cell.configure(task, section: section, today: today, animateCheck: animate)
            cell.onToggle = { [weak self] in self?.check(task) }
        }
        let addCell = UICollectionView.CellRegistration<TaskAddListCell, Item> { [weak self] cell, _, _ in
            cell.field.delegate = self
            self?.addField = cell.field
        }
        let emptyCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            var c = UIContentUnavailableConfiguration.empty()
            c.image = UIImage(named: "bit.checkmark")
            c.text = "No Open Tasks"
            c.secondaryText = TaskWording.emptyDetail
            c.directionalLayoutMargins = .init(top: 72, leading: 32, bottom: 24, trailing: 32)
            cell.contentConfiguration = c
            cell.backgroundConfiguration = .clear()
            cell.isUserInteractionEnabled = false
        }
        let slotCell = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { cell, _, _ in
            var c = UIListContentConfiguration.cell()
            c.text = "No Tasks"
            c.textProperties.font = .preferredFont(forTextStyle: .subheadline)
            c.textProperties.color = .tertiaryLabel
            c.directionalLayoutMargins.leading = TaskListCell.textLeading
            cell.contentConfiguration = c
            cell.backgroundConfiguration = .clear()
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, ip in
            guard let self, case .group(let section)? = dataSource.sectionIdentifier(for: ip.section) else { return }
            // The section's name, a day's date and how many are open, side by side.
            var c = UIListContentConfiguration.plainHeader()
            c.text = TaskWording.title(section, today: today)
            c.textProperties.font = .preferredFont(forTextStyle: .headline)
            c.textProperties.color = section == .overdue ? .systemRed : .label
            c.textProperties.transform = .none
            c.secondaryAttributedText = headerDetail(section)
            c.prefersSideBySideTextAndSecondaryText = true
            c.textToSecondaryTextHorizontalPadding = 6
            c.directionalLayoutMargins.leading = TaskListCell.boxLeading
            view.contentConfiguration = c
            // Overdue's Move to Today (Todoist): every overdue task, today, in one undoable step.
            if section == .overdue {
                var b = UIButton.Configuration.plain()
                b.contentInsets = .zero
                b.titleTextAttributesTransformer = .init { a in
                    var a = a
                    a.font = .preferredFont(forTextStyle: .subheadline)
                    return a
                }
                let move = UIButton(configuration: b, primaryAction: UIAction(title: "Move to Today") { [weak self] _ in self?.moveOverdueToToday() })
                view.accessories = [.customView(configuration: .init(customView: move, placement: .trailing(), reservedLayoutWidth: .actual))]
            } else {
                view.accessories = []
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            switch item {
            case .add: cv.dequeueConfiguredReusableCell(using: addCell, for: ip, item: item)
            case .task: cv.dequeueConfiguredReusableCell(using: taskCell, for: ip, item: item)
            case .slot: cv.dequeueConfiguredReusableCell(using: slotCell, for: ip, item: item)
            case .empty: cv.dequeueConfiguredReusableCell(using: emptyCell, for: ip, item: item)
            }
        }
        dataSource.supplementaryViewProvider = { cv, _, ip in cv.dequeueConfiguredReusableSupplementary(using: header, for: ip) }
    }

    /// After a header's name: a day's date ("Dec 12"), then how many are open, quieter.
    private func headerDetail(_ section: TaskSection) -> NSAttributedString? {
        let out = NSMutableAttributedString()
        if let day = TaskWording.detail(section, today: today) {
            out.append(NSAttributedString(string: day, attributes: [.font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.secondaryLabel]))
        }
        if let n = counts[section], n > 0 {
            if out.length > 0 { out.append(NSAttributedString(string: "  ")) }
            out.append(NSAttributedString(string: "\(n)", attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular),
                .foregroundColor: UIColor.tertiaryLabel,
            ]))
        }
        return out.length > 0 ? out : nil
    }

    // MARK: - Data

    private func applySnapshot() {
        // The day can turn while Tasks stays open with nothing written (the sections, a drop on Today).
        today = DailyNotes.today()
        items = [:]
        counts = [:]
        var snap = NSDiffableDataSourceSnapshot<Section, Item>()
        snap.appendSections([.add])
        snap.appendItems([.add], toSection: .add)
        for (section, list) in linger.shown {
            snap.appendSections([.group(section)])
            counts[section] = list.filter { !$0.checked }.count
            if list.isEmpty { snap.appendItems([.slot(section)], toSection: .group(section)) }
            snap.appendItems(list.map { t in
                items[t.id] = t
                return Item.task(section, t.id)
            }, toSection: .group(section))
        }
        if linger.shown.isEmpty {
            snap.appendSections([.empty])
            snap.appendItems([.empty], toSection: .empty)
        }
        // The rows that stay take their new values in place (the New Task row keeps its field and the keyboard).
        let before = Set(dataSource.snapshot().itemIdentifiers)
        snap.reconfigureItems(snap.itemIdentifiers.filter { before.contains($0) && $0 != .add })
        dataSource.apply(snap, animatingDifferences: view.window != nil)
        // A header's count follows its rows.
        for case let ip in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: UICollectionView.elementKindSectionHeader) {
            guard case .group(let section)? = dataSource.sectionIdentifier(for: ip.section),
                  let view = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: ip) as? UICollectionViewListCell,
                  var c = view.contentConfiguration as? UIListContentConfiguration else { continue }
            c.secondaryAttributedText = headerDetail(section)
            view.contentConfiguration = c
        }
    }

    /// The box: a task line toggles through the editor's path (a repeating one
    /// moves to its next date); a row is marked done.
    private func check(_ task: TaskItem) {
        let unticking = linger.contains(task.id)
        guard unticking || !task.checked else { return }
        Haptics.tick()
        if !unticking { justChecked = task.id }
        linger.toggle(task)
        if !unticking, canBecomeFirstResponder { becomeFirstResponder() }
        // Only its row changes, in place: the box fills, the check draws, the title is struck.
        var snap = dataSource.snapshot()
        for (section, list) in linger.shown {
            guard let t = list.first(where: { $0.id == task.id }) else { continue }
            items[t.id] = t
            snap.reconfigureItems([Item.task(section, t.id)].filter { snap.indexOfItem($0) != nil })
        }
        dataSource.apply(snap, animatingDifferences: false)
    }

    /// Moves tasks (a drop, a swipe, Move to Today); shake or ⌘Z undoes it.
    private func move(_ tasks: [TaskItem], to due: TaskDue) {
        guard TaskMoves.canMove(tasks, to: due) else { return }
        TaskMoves.move(tasks, to: due, undoManager: PageUndo.manager)
        if canBecomeFirstResponder { becomeFirstResponder() }
    }

    /// Overdue's Move to Today.
    private func moveOverdueToToday() {
        Haptics.tick()
        move(linger.shown.first { $0.section == .overdue }?.items.filter { !$0.checked } ?? [], to: .on(DailyNotes.today()))
    }

    // MARK: - Checks (`-BitShow tasks:tick`)

    /// The rows as text, section by section.
    func checkRowTitles() -> [String] {
        linger.shown.flatMap { section, list in
            ["\(TaskWording.title(section, today: today)) \(list.filter { !$0.checked }.count)"]
                + list.map { "[\($0.checked ? "x" : " ")] \($0.text) | \(TaskWording.source(of: $0, today: today))" }
        }
    }

    /// The first open task that doesn't repeat (a repeating one moves on instead of staying), ticked as by a tap on its box.
    func checkTickFirst() {
        for (_, list) in linger.shown { if let task = list.first(where: { !$0.checked && $0.repeats == nil }) { return check(task) } }
    }

    /// `-BitShow tasks:drag`: the list as a drag shows it (the empty days in), or not.
    func checkDragState(_ dragging: Bool) {
        linger.showsEmptyDays = dragging
        applySnapshot()
    }

    /// The first open task line outside `section` that can go there, moved as a drop there moves it. Its title.
    func checkDropFirst(on section: TaskSection) -> String? {
        guard let due = section.dropDue(today: today) else { return nil }
        for (s, list) in linger.shown where s != section {
            if let task = list.first(where: { !$0.checked && !$0.isRow && due.changes($0) }) {
                move([task], to: due)
                return task.text
            }
        }
        return nil
    }

    /// Scrolls `section`'s header into sight (for the capture).
    func checkScroll(to section: TaskSection) {
        guard let s = dataSource.snapshot().indexOfSection(.group(section)) else { return }
        collectionView.scrollToItem(at: IndexPath(item: 0, section: s), at: .centeredVertically, animated: false)
    }

    // MARK: - New Task

    /// The caret in the New Task row, the keyboard up.
    func beginNewTask() {
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        collectionView.layoutIfNeeded()
        addField?.becomeFirstResponder()
    }

    /// Return adds the task to today's note, due today (it shows right under the field), and the
    /// field is ready for the next. Return on an empty field puts the keyboard away.
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let text = (textField.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { textField.resignFirstResponder(); return false }
        textField.text = ""
        Haptics.tick()
        Task { _ = try? await App.store.addTask(text) }
        return false
    }

    // MARK: - Swipes (Reschedule) and the menu

    private func task(at ip: IndexPath) -> TaskItem? {
        guard case .task(_, let id)? = dataSource.itemIdentifier(for: ip) else { return nil }
        return items[id]
    }

    /// Leading: Tomorrow (a full swipe) and Next Week.
    private func leadingSwipe(_ ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard let task = task(at: ip), !task.checked else { return nil }
        let actions = Reschedule.choices().dropFirst().filter { $0.iso != task.due }.map { c in
            let a = UIContextualAction(style: .normal, title: c.title) { [weak self] _, _, done in
                self?.move([task], to: .on(c.iso))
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

    // MARK: - Drag and drop: onto a day

    private func dragItem(for ip: IndexPath) -> [UIDragItem] {
        guard let task = task(at: ip), !task.checked else { return [] }
        let item = UIDragItem(itemProvider: NSItemProvider(object: task.text as NSString))
        item.localObject = task.id
        return [item]
    }

    func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: any UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
        dragItem(for: indexPath)
    }

    /// A tap on another task while dragging takes it along.
    func collectionView(_ collectionView: UICollectionView, itemsForAddingTo session: any UIDragSession, at indexPath: IndexPath,
                        point: CGPoint) -> [UIDragItem] {
        guard let task = task(at: indexPath), !session.items.contains(where: { $0.localObject as? String == task.id }) else { return [] }
        return dragItem(for: indexPath)
    }

    /// The lifted row as it looks in the list: rounded, without the separator.
    func collectionView(_ collectionView: UICollectionView, dragPreviewParametersForItemAt indexPath: IndexPath) -> UIDragPreviewParameters? {
        guard let cell = collectionView.cellForItem(at: indexPath) else { return nil }
        let p = UIDragPreviewParameters()
        p.visiblePath = UIBezierPath(roundedRect: cell.bounds, cornerRadius: 12)
        return p
    }

    /// A drag starts: the empty days of the coming week show, to drop on.
    func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: any UIDragSession) {
        linger.showsEmptyDays = true
        applySnapshot()
    }

    func collectionView(_ collectionView: UICollectionView, dragSessionDidEnd session: any UIDragSession) {
        linger.showsEmptyDays = false
        applySnapshot()
    }

    func collectionView(_ collectionView: UICollectionView, canHandle session: any UIDropSession) -> Bool {
        session.localDragSession != nil
    }

    func collectionView(_ collectionView: UICollectionView, dropSessionDidUpdate session: any UIDropSession,
                        withDestinationIndexPath destinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        guard let ip = destinationIndexPath, let due = dropDue(at: ip, dragging: session),
              TaskMoves.canMove(dragged(session), to: due) else { return UICollectionViewDropProposal(operation: .forbidden) }
        // The rows part where it lands: in that day (the day keeps no order of its own).
        return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
    }

    func collectionView(_ collectionView: UICollectionView, performDropWith coordinator: any UICollectionViewDropCoordinator) {
        guard let ip = coordinator.destinationIndexPath, let due = dropDue(at: ip, dragging: coordinator.session) else { return }
        let tasks = dragged(coordinator.session)
        guard TaskMoves.canMove(tasks, to: due) else { return }
        Haptics.tick()
        move(tasks, to: due)
        // The lifted rows settle where they were let go; the list has them there a moment later.
        let point = coordinator.session.location(in: collectionView)
        for item in coordinator.items {
            coordinator.drop(item.dragItem, to: UIDragPreviewTarget(container: collectionView, center: point, transform: CGAffineTransform(scaleX: 0.92, y: 0.92)))
        }
    }

    /// The open tasks being dragged, as Tasks shows them now.
    private func dragged(_ session: any UIDropSession) -> [TaskItem] {
        session.localDragSession?.items.compactMap { ($0.localObject as? String).flatMap { items[$0] } }.filter { !$0.checked } ?? []
    }

    /// The date a drop at `ip` gives: its section's day, none in No Date; in Later the date
    /// of the task it lands next to (above it, else below); nothing in Overdue or above the list.
    private func dropDue(at ip: IndexPath, dragging session: any UIDropSession) -> TaskDue? {
        guard case .group(let section)? = dataSource.sectionIdentifier(for: ip.section) else { return nil }
        guard section == .later else { return section.dropDue(today: today) }
        let draggedIds = Set(dragged(session).map(\.id))
        let list = dataSource.snapshot().itemIdentifiers(inSection: .group(section)).compactMap { item -> TaskItem? in
            guard case .task(_, let id) = item, !draggedIds.contains(id) else { return nil }
            return items[id]
        }
        let near = list.indices.contains(ip.item - 1) ? list[ip.item - 1] : list.indices.contains(ip.item) ? list[ip.item] : list.last
        return section.dropDue(today: today, near: near)
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        task(at: indexPath) != nil
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        task(at: indexPath) != nil
    }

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

// MARK: - The checkbox

/// The editor's task box as a control, made of layers so a tick can be seen:
/// the box fills with the tint and settles on a spring, and its check draws
/// itself. The same shapes `ListMarks.drawTaskBox` draws in the text.
///
/// A button, not a bare `UIControl`: UIKit gives a single tap on a button to
/// the button, ahead of the tap recognizers around it (the list's own, which
/// opens the task's page), and a button sends `.primaryActionTriggered` for it.
/// A bare control gets neither, and its tap never ticked the box.
final class TaskBoxControl: UIButton {
    static let side: CGFloat = 18
    private(set) var isChecked = false
    private let box = CAShapeLayer()
    private let check = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        box.lineWidth = 1.5
        check.fillColor = nil
        check.lineCap = .round
        check.lineJoin = .round
        check.lineWidth = max(1.6, Self.side * 0.13)
        layer.addSublayer(box)
        box.addSublayer(check)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in self.applyLook() }
        addAction(UIAction { _ in Haptics.prepare() }, for: .touchDown)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyLook()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Self.side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        box.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        box.position = CGPoint(x: bounds.midX, y: bounds.midY)
        check.frame = box.bounds
        let mark = CGMutablePath()
        mark.move(to: CGPoint(x: s * 0.27, y: s * 0.52))
        mark.addLine(to: CGPoint(x: s * 0.44, y: s * 0.70))
        mark.addLine(to: CGPoint(x: s * 0.75, y: s * 0.31))
        check.path = mark
        CATransaction.commit()
        applyLook()
    }

    private func applyLook() {
        let s = Self.side
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isChecked {
            box.path = CGPath(roundedRect: box.bounds, cornerWidth: s * 0.3, cornerHeight: s * 0.3, transform: nil)
            box.fillColor = tintColor.resolvedColor(with: traitCollection).cgColor
            box.strokeColor = nil
            check.strokeColor = UIColor.white.cgColor
            check.strokeEnd = 1
        } else {
            box.path = CGPath(roundedRect: box.bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: s * 0.28, cornerHeight: s * 0.28, transform: nil)
            box.fillColor = nil
            box.strokeColor = UIColor.tertiaryLabel.resolvedColor(with: traitCollection).cgColor
            check.strokeEnd = 0
        }
        CATransaction.commit()
    }

    func setChecked(_ on: Bool, animated: Bool) {
        let was = isChecked
        isChecked = on
        applyLook()
        guard animated, on, !was, !UIAccessibility.isReduceMotionEnabled else { return }
        // The fill arrives and settles; the check draws a beat later.
        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.72
        pop.toValue = 1
        pop.mass = 1
        pop.stiffness = 420
        pop.damping = 18
        pop.duration = pop.settlingDuration
        box.add(pop, forKey: "pop")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.2
        fade.toValue = 1
        fade.duration = 0.1
        box.add(fade, forKey: "fade")
        let draw = CABasicAnimation(keyPath: "strokeEnd")
        draw.fromValue = 0
        draw.toValue = 1
        draw.beginTime = CACurrentMediaTime() + 0.07
        draw.duration = 0.2
        draw.timingFunction = CAMediaTimingFunction(name: .easeOut)
        draw.fillMode = .backwards
        check.add(draw, forKey: "draw")
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue, !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(springDuration: 0.25, bounce: 0.2, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.86, y: 0.86) : .identity
            }
        }
    }
}

// MARK: - Cells

/// A task's row: the box, the title (two lines at most), the page it is
/// written in as a small second line when that says something, and at the
/// right its date, with the repeat mark before it.
final class TaskListCell: UICollectionViewListCell {
    /// Where the box's left edge and the text stand: the editor's own list geometry
    /// (its 20 pt margin, then the list indent), so Tasks and a page's tasks line up.
    static let boxLeading: CGFloat = 24
    static let textLeading: CGFloat = 50

    var onToggle: (() -> Void)?
    private let box = TaskBoxControl()
    private let title = UILabel()
    private let source = UILabel()
    private let date = UILabel()
    private let repeats = UIImageView(image: UIImage(systemName: "arrow.clockwise"))
    private var shownId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        box.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        title.font = .preferredFont(forTextStyle: .body)
        title.numberOfLines = 2
        source.font = .preferredFont(forTextStyle: .footnote)
        source.textColor = .secondaryLabel
        date.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        repeats.preferredSymbolConfiguration = .init(textStyle: .footnote, scale: .small)
        repeats.tintColor = .tertiaryLabel
        let text = UIStackView(arrangedSubviews: [title, source])
        text.axis = .vertical
        text.spacing = 1
        let meta = UIStackView(arrangedSubviews: [repeats, date])
        meta.spacing = 6
        meta.alignment = .center
        for v in [box, text, meta] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        source.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        date.setContentCompressionResistancePriority(.required, for: .horizontal)
        date.setContentHuggingPriority(.required, for: .horizontal)
        repeats.setContentCompressionResistancePriority(.required, for: .horizontal)
        repeats.setContentHuggingPriority(.required, for: .horizontal)
        let height = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        height.priority = .init(999)
        let bottom = text.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -11)
        bottom.priority = .init(999)
        NSLayoutConstraint.activate([
            // A 44 pt target around the box, the box where the editor draws it.
            box.widthAnchor.constraint(equalToConstant: 44),
            box.heightAnchor.constraint(equalToConstant: 44),
            box.centerXAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.boxLeading + TaskBoxControl.side / 2),
            box.centerYAnchor.constraint(equalTo: title.firstBaselineAnchor, constant: -BitLook.bodySize * 0.37),
            text.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.textLeading),
            text.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            bottom,
            // The text takes all the room up to the date (left to hug, a title with no second line under it collapsed to nothing).
            text.trailingAnchor.constraint(equalTo: meta.leadingAnchor, constant: -12),
            meta.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            meta.centerYAnchor.constraint(equalTo: title.firstBaselineAnchor, constant: -BitLook.bodySize * 0.33),
            height,
            separatorLayoutGuide.leadingAnchor.constraint(equalTo: text.leadingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ task: TaskItem, section: TaskSection, today: String, animateCheck: Bool) {
        // A checked box still takes its tap: a lingering task unticks and stays (a repeating
        // one has moved on and stays done); a tap there never falls through and opens the page.
        box.setChecked(task.checked, animated: animateCheck)
        box.accessibilityLabel = task.checked ? "Done" : "Mark as done"
        let text = task.text.isEmpty ? PageText.untitled : task.text
        let attributes: [NSAttributedString.Key: Any] = task.checked
            ? [.foregroundColor: UIColor.secondaryLabel, .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: UIColor.tertiaryLabel]
            : [.foregroundColor: task.text.isEmpty ? UIColor.tertiaryLabel : UIColor.label]
        let styled = NSAttributedString(string: text, attributes: attributes)
        if animateCheck, shownId == task.id, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: title, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.title.attributedText = styled }
        } else {
            title.attributedText = styled
        }
        shownId = task.id
        let label = TaskWording.source(of: task, today: today)
        // On the iPhone "Journal" says nothing the date doesn't: only a page or a collection gets the second line.
        let says = label.isEmpty || (task.page.kind == .daily && !task.isRow && task.due != nil) ? "" : label
        source.text = says
        source.isHidden = says.isEmpty
        // A day's header says the day already.
        let due = TaskWording.rowsShowDate(section) ? task.due : nil
        date.text = due.map { DailyNotes.dueWords($0, today: today) }
        date.textColor = task.isOverdue(today: today) ? .systemRed : .secondaryLabel
        date.isHidden = due == nil
        repeats.isHidden = task.repeats == nil
        accessibilityLabel = text
    }
}

/// The New Task row: a plus where a task's box stands, and a field.
final class TaskAddListCell: UICollectionViewListCell {
    let field = UITextField()
    private let plus = UIImageView(image: UIImage(systemName: "plus"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        plus.preferredSymbolConfiguration = .init(pointSize: 15, weight: .medium)
        plus.tintColor = .tertiaryLabel
        field.font = .preferredFont(forTextStyle: .body)
        field.placeholder = "New Task"
        field.returnKeyType = .next
        field.enablesReturnKeyAutomatically = false
        field.autocapitalizationType = .sentences
        field.accessibilityLabel = "New Task"
        for v in [plus, field] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
        let height = contentView.heightAnchor.constraint(equalToConstant: 48)
        height.priority = .init(999)
        NSLayoutConstraint.activate([
            plus.centerXAnchor.constraint(equalTo: contentView.leadingAnchor, constant: TaskListCell.boxLeading + TaskBoxControl.side / 2),
            plus.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: TaskListCell.textLeading),
            field.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            field.topAnchor.constraint(equalTo: contentView.topAnchor),
            field.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            height,
        ])
        var background = UIBackgroundConfiguration.listCell()
        background.backgroundColor = .clear
        backgroundConfiguration = background
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}
