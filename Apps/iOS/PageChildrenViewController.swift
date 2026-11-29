import UIKit
import BitKit

/// A page's subpages (12-1, your call): the Library's drill-in. The page
/// itself is the first row (it opens the page), its subpages under it, in
/// bit's own look: the editor's dotted list (its bullet, body type and
/// indent), not a UIKit inset list. Rows are 44 pt targets; a row with
/// subpages drills in again, and its chevron expands it in place.
final class PageChildrenViewController: UICollectionViewController {

    let pageId: String
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var tree = PageTree([])
    private var observation: StoreObservation?
    private var expanded = Set<String>()

    init(pageId: String) {
        self.pageId = pageId
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .systemBackground
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout.list(using: config))
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = .systemBackground
        collectionView.contentInset.top = 8
        let cell = UICollectionView.CellRegistration<OutlineRowCell, String> { [weak self] cell, ip, id in
            guard let self, let s = tree.all[id] else { return }
            let snap = dataSource.snapshot(for: 0)
            let isRoot = id == pageId
            let count = isRoot ? 0 : tree.childCount(of: id)
            let canExpand = !isRoot && s.kind != .collection && !(tree.node(id)?.children.isEmpty ?? true)
            cell.configure(title: s.displayTitle, untitled: s.title.isEmpty, depth: snap.level(of: id), emphasized: isRoot,
                           count: count, expandable: canExpand, expanded: snap.isExpanded(id))
            cell.onToggle = { [weak self] in self?.toggle(id) }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, id in
            cv.dequeueConfiguredReusableCell(using: cell, for: ip, item: id)
        }
        observation = App.store.observeSummaries { [weak self] s in
            guard let self else { return }
            self.tree = PageTree(s)
            guard let page = self.tree.all[self.pageId], page.kind != .daily else {
                self.navigationController?.popViewController(animated: true)
                return
            }
            self.title = page.displayTitle
            self.applySnapshot()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    private func applySnapshot() {
        var snap = NSDiffableDataSourceSectionSnapshot<String>()
        snap.append([pageId])
        func add(_ nodes: [PageTree.Node], to parent: String) {
            snap.append(nodes.map(\.id), to: parent)
            for n in nodes where !n.children.isEmpty { add(n.children, to: n.id) }
        }
        add(tree.node(pageId)?.children ?? [], to: pageId)
        snap.expand([pageId] + snap.items.filter(expanded.contains))
        var all = NSDiffableDataSourceSnapshot<Int, String>()
        all.appendSections([0])
        dataSource.apply(all, animatingDifferences: false)
        dataSource.apply(snap, to: 0, animatingDifferences: false)
        var s = dataSource.snapshot()
        s.reconfigureItems(s.itemIdentifiers)
        dataSource.apply(s, animatingDifferences: false)
    }

    private func toggle(_ id: String) {
        var snap = dataSource.snapshot(for: 0)
        if snap.isExpanded(id) { snap.collapse([id]); expanded.remove(id) } else { snap.expand([id]); expanded.insert(id) }
        UISelectionFeedbackGenerator().selectionChanged()
        dataSource.apply(snap, to: 0, animatingDifferences: true)
        var s = dataSource.snapshot()
        s.reconfigureItems([id])
        dataSource.apply(s, animatingDifferences: false)
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let id = dataSource.itemIdentifier(for: indexPath) else { return }
        open(id)
    }

    /// The page itself opens; a subpage with subpages drills in; any other opens.
    private func open(_ id: String) {
        guard let nav = navigationController, let s = tree.all[id] else { return }
        if id != pageId, s.kind == .note, !(tree.node(id)?.children.isEmpty ?? true) {
            nav.pushViewController(PageChildrenViewController(pageId: id), animated: true)
        } else {
            nav.pushViewController(PageRouter.controller(for: id), animated: true)
        }
    }

    // MARK: - Context menus (the Library's)

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                                 point: CGPoint) -> UIContextMenuConfiguration? {
        guard let ip = indexPaths.first, let id = dataSource.itemIdentifier(for: ip), let s = tree.all[id] else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { [weak self] _ in
            guard let self else { return nil }
            return PageActions.menu(for: s, from: self, sourceView: collectionView.cellForItem(at: ip), onNewSubpage: { [weak self] in
                Task { @MainActor in
                    guard let page = try? await App.store.createPage(parentId: id) else { return }
                    let editor = EditorViewController(pageId: page.id)
                    editor.startEditingTitle = true
                    self?.navigationController?.pushViewController(editor, animated: true)
                }
            }, onDeleted: {})
        }
    }

    override func collectionView(_ collectionView: UICollectionView,
                                 willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                 animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in
            self?.navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
        }
    }
}

extension PageTree {
    func node(_ id: String) -> Node? {
        func find(_ nodes: [Node]) -> Node? {
            for n in nodes { if n.id == id { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        return find(roots)
    }
}

/// A row of the dotted list: the editor's bullet, the title in the body
/// type, a count of subpages and a chevron that expands in place.
final class OutlineRowCell: UICollectionViewListCell {
    private let dot = BulletDotView()
    private let label = UILabel()
    private let count = UILabel()
    private let chevron = UIButton(type: .system)
    private var depth = 0
    var onToggle: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: BitLook.bodySize)
        label.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        count.textColor = .tertiaryLabel
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        c.baseForegroundColor = .tertiaryLabel
        chevron.configuration = c
        chevron.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        for v in [dot, label, count, chevron] as [UIView] { contentView.addSubview(v) }
        indentationLevel = 0
        var bg = UIBackgroundConfiguration.listCell()
        bg.backgroundColor = .clear
        backgroundConfiguration = bg
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(title: String, untitled: Bool, depth: Int, emphasized: Bool, count n: Int, expandable: Bool, expanded: Bool) {
        self.depth = depth
        label.text = title
        label.font = .systemFont(ofSize: BitLook.bodySize, weight: emphasized ? .semibold : .regular)
        label.textColor = untitled ? .tertiaryLabel : .label
        count.text = n > 0 ? "\(n)" : nil
        chevron.isHidden = !expandable
        chevron.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        chevron.accessibilityLabel = expanded ? "Collapse" : "Expand"
        accessibilityLabel = title
        setNeedsLayout()
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority h: UILayoutPriority,
                                          verticalFittingPriority v: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: 44)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        let x = BitLook.textMargin + CGFloat(depth) * BitLook.bulletSlot
        dot.frame = CGRect(x: x, y: 0, width: BitLook.bulletSlot, height: b.height)
        var right = b.width - 6
        if !chevron.isHidden {
            chevron.frame = CGRect(x: right - 44, y: 0, width: 44, height: b.height)
            right -= 44
        } else {
            right -= BitLook.textMargin - 6
        }
        let cw = count.text == nil ? 0 : ceil(count.intrinsicContentSize.width)
        count.frame = CGRect(x: right - cw, y: 0, width: cw, height: b.height)
        if cw > 0 { right -= cw + 8 }
        let lx = x + BitLook.bulletSlot
        label.frame = CGRect(x: lx, y: 0, width: max(0, right - lx), height: b.height)
    }
}
