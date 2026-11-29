import UIKit
import BitKit

extension PageTree {
    func node(_ id: String) -> Node? {
        func find(_ nodes: [Node]) -> Node? {
            for n in nodes { if n.id == id { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        return find(roots)
    }
}

/// A page's subpages under its text (12-1, M5-11, your call: the drill-in is
/// the page itself), in bit's own look: the editor's dotted list (its bullet,
/// body type and indent). A row with subpages has a count and a chevron that
/// expands it in place; a title opens its page; touch and hold for the
/// Library's menu. A quiet last row adds a subpage. Nothing shows for a page
/// without subpages.
final class PageChildrenListView: UIView, UIContextMenuInteractionDelegate {
    let pageId: String
    weak var host: UIViewController?
    var onOpen: ((String) -> Void)?
    var onNewPage: (() -> Void)?
    var onHeightChange: (() -> Void)?
    private var tree = PageTree([])
    private var expanded = Set<String>()
    private var rows: [OutlineRowView] = []
    private var shown: [(id: String, depth: Int)] = []
    private let newRow = OutlineRowView()
    static let rowHeight: CGFloat = 44
    static let topPadding: CGFloat = 8

    init(pageId: String) {
        self.pageId = pageId
        super.init(frame: .zero)
        newRow.configureNew()
        newRow.addAction(UIAction { [weak self] _ in self?.onNewPage?() }, for: .primaryActionTriggered)
        addSubview(newRow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var isEmpty: Bool { shown.isEmpty }
    var fittingHeight: CGFloat { isEmpty ? 0 : Self.topPadding + CGFloat(shown.count + 1) * Self.rowHeight }

    func update(_ tree: PageTree) {
        self.tree = tree
        rebuild()
    }

    private func rebuild() {
        let before = fittingHeight
        var list: [(String, Int)] = []
        func add(_ nodes: [PageTree.Node], depth: Int) {
            for n in nodes {
                list.append((n.id, depth))
                if expanded.contains(n.id) { add(n.children, depth: depth + 1) }
            }
        }
        if tree.all[pageId]?.kind == .note { add(tree.node(pageId)?.children ?? [], depth: 0) }
        shown = list.map { (id: $0.0, depth: $0.1) }
        while rows.count < shown.count {
            let r = OutlineRowView()
            r.addAction(UIAction { [weak self, unowned r] _ in if let id = r.pageId { self?.onOpen?(id) } }, for: .primaryActionTriggered)
            r.onToggle = { [weak self, unowned r] in if let id = r.pageId { self?.toggle(id) } }
            r.addInteraction(UIContextMenuInteraction(delegate: self))
            rows.append(r)
            addSubview(r)
        }
        for (i, r) in rows.enumerated() {
            guard i < shown.count, let s = tree.all[shown[i].id] else { r.isHidden = true; continue }
            let node = tree.node(s.id)
            let kids = s.kind == .collection ? tree.childCount(of: s.id) : node?.children.count ?? 0
            r.isHidden = false
            r.configure(s, depth: shown[i].depth, count: kids,
                        expandable: s.kind == .note && !(node?.children.isEmpty ?? true), expanded: expanded.contains(s.id))
        }
        newRow.isHidden = shown.isEmpty
        setNeedsLayout()
        if fittingHeight != before { onHeightChange?() }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        UISelectionFeedbackGenerator().selectionChanged()
        rebuild()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y = Self.topPadding
        for (i, r) in rows.enumerated() where i < shown.count {
            r.frame = CGRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
            y += Self.rowHeight
        }
        newRow.frame = CGRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
    }

    // MARK: - Context menus (the Library's)

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let row = interaction.view as? OutlineRowView, let id = row.pageId, let s = tree.all[id], let host else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { _ in
            PageActions.menu(for: s, from: host, sourceView: row, onNewSubpage: { [weak host] in
                Task { @MainActor in
                    guard let page = try? await App.store.createPage(parentId: id) else { return }
                    let editor = EditorViewController(pageId: page.id)
                    editor.startEditingTitle = true
                    host?.navigationController?.pushViewController(editor, animated: true)
                }
            }, onDeleted: {})
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.onOpen?(id) }
    }
}

/// A row of the dotted list: the editor's bullet, the title in the body
/// type, a count of subpages and a chevron that expands in place (its own
/// 44 pt target). The whole row highlights on touch, like a list row.
final class OutlineRowView: UIControl {
    private(set) var pageId: String?
    var onToggle: (() -> Void)?
    private let dot = BulletDotView()
    private let plus = UIImageView(image: UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
    private let label = UILabel()
    private let count = UILabel()
    private let chevron = UIButton(type: .system)
    private let highlight = UIView()
    private var depth = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        highlight.backgroundColor = .systemFill
        highlight.layer.cornerRadius = 10
        highlight.layer.cornerCurve = .continuous
        highlight.alpha = 0
        label.font = .systemFont(ofSize: BitLook.bodySize)
        label.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        count.textColor = .tertiaryLabel
        plus.tintColor = .tertiaryLabel
        plus.contentMode = .center
        plus.isHidden = true
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        c.baseForegroundColor = .tertiaryLabel
        chevron.configuration = c
        chevron.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        for v in [highlight, dot, plus, label, count] as [UIView] { v.isUserInteractionEnabled = false; addSubview(v) }
        addSubview(chevron)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: isHighlighted ? 0 : 0.25) { self.highlight.alpha = self.isHighlighted ? 1 : 0 }
        }
    }

    func configure(_ s: PageSummary, depth: Int, count n: Int, expandable: Bool, expanded: Bool) {
        pageId = s.id
        self.depth = depth
        label.text = s.displayTitle
        label.textColor = s.title.isEmpty ? .tertiaryLabel : .label
        count.text = n > 0 ? "\(n)" : nil
        chevron.isHidden = !expandable
        chevron.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        chevron.accessibilityLabel = expanded ? "Collapse" : "Expand"
        accessibilityLabel = s.displayTitle
        accessibilityValue = n > 0 ? (n == 1 ? "1 subpage" : "\(n) subpages") : nil
        accessibilityCustomActions = expandable ? [UIAccessibilityCustomAction(name: expanded ? "Collapse" : "Expand") { [weak self] _ in
            self?.onToggle?(); return true
        }] : nil
        setNeedsLayout()
    }

    /// The last row: New Page, a plus where the dot goes.
    func configureNew() {
        pageId = nil
        label.text = "New Page"
        label.textColor = .tertiaryLabel
        dot.isHidden = true
        plus.isHidden = false
        chevron.isHidden = true
        count.text = nil
        accessibilityLabel = "New Subpage"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        highlight.frame = b.insetBy(dx: -8, dy: 2)
        let x = CGFloat(depth) * BitLook.bulletSlot
        dot.frame = CGRect(x: x, y: 0, width: BitLook.bulletSlot, height: b.height)
        plus.frame = CGRect(x: x - 1, y: 0, width: BitLook.bodySize * 0.6 + 2, height: b.height)
        var right = b.width
        if !chevron.isHidden {
            chevron.frame = CGRect(x: right - 36, y: 0, width: 44, height: b.height)
            right -= 36
        }
        let cw = count.text == nil ? 0 : ceil(count.intrinsicContentSize.width)
        count.frame = CGRect(x: right - cw, y: 0, width: cw, height: b.height)
        if cw > 0 { right -= cw + 8 }
        let lx = x + BitLook.bulletSlot
        label.frame = CGRect(x: lx, y: 0, width: max(0, right - lx), height: b.height)
    }
}
