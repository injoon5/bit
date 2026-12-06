import UIKit
import BitKit

/// A page's subpages under its text (the drill-in is
/// the page itself), as page rows: each page's icon, its title in the body
/// type, the editor's list indent. They are not a list in the text (no bullet:
/// nothing here can be typed in). A row with subpages has a count and a chevron that
/// expands it in place; a title opens its page; touch and hold for the
/// Library's menu. A quiet last row adds a subpage. Nothing shows for a page
/// without subpages.
final class PageChildrenListView: UIView, UIContextMenuInteractionDelegate {
    let pageId: String
    weak var host: UIViewController?
    var onOpen: ((String) -> Void)?
    var onNewPage: (() -> Void)?
    var onHeightChange: (() -> Void)?
    private var pages: [PageSummary] = []
    private var expanded = Set<String>()
    private var rows: [OutlineRowView] = []
    private var shown: [PageTree.SubpageRow] = []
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

    func update(_ pages: [PageSummary]) {
        self.pages = pages
        rebuild()
    }

    private func rebuild() {
        let before = fittingHeight
        let list = PageTree.subpages(of: pageId, in: pages, expanded: expanded)
        guard list != shown else { return }
        shown = list
        while rows.count < shown.count {
            let r = OutlineRowView()
            r.addAction(UIAction { [weak self, unowned r] _ in if let id = r.pageId { self?.onOpen?(id) } }, for: .primaryActionTriggered)
            r.onToggle = { [weak self, unowned r] in if let id = r.pageId { self?.toggle(id) } }
            r.addInteraction(UIContextMenuInteraction(delegate: self))
            rows.append(r)
            addSubview(r)
        }
        for (i, r) in rows.enumerated() {
            guard i < shown.count else { r.isHidden = true; continue }
            let row = shown[i]
            r.isHidden = false
            r.configure(row.summary, depth: row.depth, count: row.count, expandable: row.expandable, expanded: expanded.contains(row.summary.id))
        }
        newRow.isHidden = shown.isEmpty
        setNeedsLayout()
        if fittingHeight != before { onHeightChange?() }
    }

    private func toggle(_ id: String) {
        let wasExpanded = expanded.contains(id)
        if wasExpanded { expanded.remove(id) } else { expanded.insert(id) }
        UISelectionFeedbackGenerator().selectionChanged()
        rebuild()
        // The chevron turns (critically damped, wave.md candidate 3); the rows
        // and the text's room for them change at once, so nothing under the
        // caret moves while it animates.
        rows.first { $0.pageId == id && !$0.isHidden }?.turnChevron(from: wasExpanded)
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
        guard let row = interaction.view as? OutlineRowView, let id = row.pageId,
              let s = shown.first(where: { $0.summary.id == id })?.summary, let host else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { _ in
            PageActions.menu(for: s, from: host, sourceView: row, onDeleted: {})
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.onOpen?(id) }
    }
}

/// A page row: the page's icon in its color, the title in the body
/// type, a count of subpages and a chevron that expands in place (its own
/// 44 pt target). The whole row highlights on touch, like a list row.
///
/// A button, not a bare `UIControl`: the rows sit in the text view, whose tap
/// recognizers (the caret's, and the one that opens a link from anywhere on
/// its lines) take a tap on a bare control and cancel its touches. UIKit gives
/// a single tap on a button to the button, as it does the footer's, and a
/// button sends `.primaryActionTriggered` for it.
final class OutlineRowView: UIButton {
    private(set) var pageId: String?
    var onToggle: (() -> Void)?
    private let icon = UIImageView()
    private static let iconSymbols = UIImage.SymbolConfiguration(pointSize: 15, weight: .regular)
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
        icon.contentMode = .center
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        c.baseForegroundColor = .tertiaryLabel
        chevron.configuration = c
        chevron.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        for v in [highlight, icon, plus, label, count] as [UIView] { v.isUserInteractionEnabled = false; addSubview(v) }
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
        icon.image = UIImage(systemName: s.symbol, withConfiguration: Self.iconSymbols)
        icon.tintColor = s.tint ?? .secondaryLabel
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

    /// From its old angle to the one `configure` set.
    func turnChevron(from wasExpanded: Bool) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let end = chevron.transform
        chevron.transform = wasExpanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity
        UIView.animate(springDuration: 0.35, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            self.chevron.transform = end
        }
    }

    /// The last row: New Page, a plus where the icon goes.
    func configureNew() {
        pageId = nil
        label.text = "New Page"
        label.textColor = .tertiaryLabel
        icon.isHidden = true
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
        // The icon starts at the text's left edge; the title stands where a list item's text does.
        let iconWidth = min(BitLook.bulletSlot - 4, 24)
        icon.frame = CGRect(x: x, y: 0, width: iconWidth, height: b.height)
        // The plus stands where a row's icon does.
        let plusWidth = BitLook.bodySize * 0.6 + 2
        plus.frame = CGRect(x: (x + iconWidth / 2 - plusWidth / 2).rounded(), y: 0, width: plusWidth, height: b.height)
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
