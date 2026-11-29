#if os(iOS)
import UIKit
import BitKit

/// A pipe table on iPhone (D8): a read-only grid over the space its first
/// line reserves, in the same quiet style as the Mac and print (rules above
/// and below, hairlines between rows, a semibold header). Wide tables scroll
/// sideways. Tap to edit in a sheet; long-press for quick actions.
final class BitTableGrid: UIView, UIContextMenuInteractionDelegate {

    var onEdit: (() -> Void)?
    var onChange: ((PipeTable) -> Void)?
    var onDelete: (() -> Void)?

    private(set) var table: PipeTable
    private var theme: EditorTheme
    /// The text's side margins: the grid runs edge to edge, so a wide table
    /// scrolls under the screen edge, and starts at the text column.
    var margins: (left: CGFloat, right: CGFloat) = (0, 0) { didSet { setNeedsLayout() } }
    private let scroll = UIScrollView()
    private let content = GridContent()

    init(table: PipeTable, theme: EditorTheme) {
        self.table = table
        self.theme = theme
        super.init(frame: .zero)
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = true
        scroll.alwaysBounceVertical = false
        scroll.isDirectionalLockEnabled = true
        scroll.clipsToBounds = true
        scroll.addSubview(content)
        addSubview(scroll)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        addInteraction(UIContextMenuInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
        update(table: table, theme: theme, force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(table new: PipeTable, theme newTheme: EditorTheme, force: Bool = false) {
        guard force || new != table || newTheme != theme else { return }
        table = new
        theme = newTheme
        accessibilityLabel = "Table, \(table.columnCount) columns, \(table.rows.count) rows: " + table.header.joined(separator: ", ")
        accessibilityHint = "Opens the table editor"
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let m = theme.tableMargin
        let h = theme.tableRowHeight
        let padding = (theme.bodySize * 0.5).rounded()
        let column = bounds.width - margins.left - margins.right
        let widths = TableCellText.columnWidths(table, theme: theme, available: column, padding: padding)
        let contentWidth = widths.reduce(0, +)
        let wasAtStart = scroll.contentOffset.x <= -scroll.contentInset.left + 0.5
        scroll.frame = CGRect(x: 0, y: m, width: bounds.width, height: h * CGFloat(table.rows.count + 1) + 1)
        scroll.contentInset = UIEdgeInsets(top: 0, left: margins.left, bottom: 0, right: margins.right)
        content.frame = CGRect(x: 0, y: 0, width: contentWidth, height: scroll.frame.height)
        scroll.contentSize = content.frame.size
        if wasAtStart { scroll.contentOffset.x = -margins.left }
        content.configure(table: table, theme: theme, widths: widths, rowHeight: h, padding: padding)
    }

    @objc private func tapped() { onEdit?() }

    // MARK: - Quick actions

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            let t = self.table
            let sortActions = t.header.enumerated().map { i, name in
                UIAction(title: name.isEmpty ? "Column \(i + 1)" : name, state: t.sort?.column == i ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    var n = self.table
                    // The same column again flips the direction.
                    n.sort = .init(column: i, descending: n.sort?.column == i ? !(n.sort!.descending) : false)
                    self.onChange?(n)
                }
            }
            var sortMenu = sortActions as [UIMenuElement]
            if t.sort != nil {
                sortMenu.append(UIMenu(options: .displayInline, children: [UIAction(title: "Don’t Sort") { [weak self] _ in
                    guard let self else { return }
                    var n = self.table; n.sort = nil; self.onChange?(n)
                }]))
            }
            return UIMenu(children: [
                UIAction(title: "Edit Table", image: UIImage(systemName: "tablecells")) { [weak self] _ in self?.onEdit?() },
                UIAction(title: "Add Row", image: UIImage(systemName: "plus")) { [weak self] _ in
                    guard let self else { return }
                    var n = self.table; n.rows.append(Array(repeating: "", count: n.columnCount)); self.onChange?(n)
                },
                UIMenu(title: "Sort By", image: UIImage(systemName: "arrow.up.arrow.down"), children: sortMenu),
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Copy as Markdown", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
                        UIPasteboard.general.string = self?.table.markdown()
                    },
                    UIAction(title: "Delete Table", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                        self?.onDelete?()
                    },
                ]),
            ])
        })
    }
}

/// Draws the grid: text per cell, rules and hairlines. One view, no per-cell
/// subviews, so a long table costs one draw.
private final class GridContent: UIView {
    private var table = PipeTable(header: [""], rows: [])
    private var theme = EditorTheme.iPhone
    private var widths: [CGFloat] = []
    private var rowHeight: CGFloat = 30
    private var padding: CGFloat = 8
    private var cache: [[NSAttributedString]] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(table: PipeTable, theme: EditorTheme, widths: [CGFloat], rowHeight: CGFloat, padding: CGFloat) {
        guard table != self.table || theme != self.theme || widths != self.widths || rowHeight != self.rowHeight else { return }
        self.table = table
        self.theme = theme
        self.widths = widths
        self.rowHeight = rowHeight
        self.padding = padding
        let order = table.displayOrder()
        cache = [table.header.enumerated().map { TableCellText.attributed($1, theme: theme, header: true, align: table.align[$0]) }]
            + order.map { r in table.rows[r].enumerated().map { TableCellText.attributed($1, theme: theme, header: false, align: table.align[$0]) } }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width
        let hair = 1 / max(1, traitCollection.displayScale)
        for (r, row) in cache.enumerated() {
            let y = CGFloat(r) * rowHeight
            guard y + rowHeight >= rect.minY, y <= rect.maxY else { continue }
            var x: CGFloat = 0
            for (c, cell) in row.enumerated() where c < widths.count {
                let size = cell.size()
                var cellRect = CGRect(x: x + padding, y: y + (rowHeight - size.height) / 2, width: widths[c] - 2 * padding, height: size.height)
                if r == 0, table.sort?.column == c, let arrow = UIImage(systemName: table.sort!.descending ? "chevron.down" : "chevron.up",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))?.withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal) {
                    let a = arrow.size
                    let ax = table.align[c] == .right ? cellRect.minX : cellRect.maxX - a.width
                    arrow.draw(in: CGRect(x: ax, y: y + (rowHeight - a.height) / 2, width: a.width, height: a.height))
                    cellRect.size.width -= a.width + 4
                    if table.align[c] == .right { cellRect.origin.x += a.width + 4 }
                }
                cell.draw(with: cellRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                x += widths[c]
            }
        }
        // Rules: firm above and below, lighter under the header, hairlines between rows.
        UIColor.label.withAlphaComponent(0.55).setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: 1))
        ctx.fill(CGRect(x: 0, y: rowHeight * CGFloat(cache.count), width: w, height: 1))
        UIColor.label.withAlphaComponent(0.3).setFill()
        ctx.fill(CGRect(x: 0, y: rowHeight - hair, width: w, height: max(hair, 0.67)))
        UIColor.separator.setFill()
        for r in 1..<max(1, cache.count - 1) {
            ctx.fill(CGRect(x: 0, y: rowHeight * CGFloat(r + 1) - hair, width: w, height: hair))
        }
    }
}
#endif
