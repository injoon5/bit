#if os(iOS)
import UIKit
import BitKit

/// A pipe table on iPhone (D8): a read-only grid over the space its first
/// line reserves, in the same quiet style as the Mac and print (rules above
/// and below, hairlines between rows, a semibold header). Wide tables scroll
/// sideways. A tap on a cell edits it in place (M4-1): a field over the cell,
/// Return / Tab move on like the Mac, each committed cell is one undoable
/// text edit of one line. A tap on the header row opens the sheet for the
/// table's structure; long-press for quick actions.
final class BitTableGrid: UIView, UIContextMenuInteractionDelegate, UITextFieldDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate {

    var onEdit: (() -> Void)?
    var onChange: ((PipeTable) -> Void)?
    var onDelete: (() -> Void)?
    /// Asks the text view to scroll a rect (in this view's coordinates) into view.
    var onReveal: ((CGRect) -> Void)?
    /// Around the field's resign: UIKit's focus system (with a hardware
    /// keyboard) hands focus to the text view, which would reveal the title's `#`.
    var onFieldResigning: ((Bool) -> Void)?

    /// The cell being edited: a storage row (not a display row) and a column.
    private var editing: (row: Int, column: Int)?
    private let field = GridCellField()
    private var widths: [CGFloat] = []
    private var keyboardObserver: NSObjectProtocol?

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
        scroll.delegate = self
        scroll.addSubview(content)
        addSubview(scroll)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        addInteraction(UIContextMenuInteraction(delegate: self))
        field.delegate = self
        field.isHidden = true
        field.onTab = { [weak self] step in self?.move(by: step, addingRows: true) }
        content.addSubview(field)
        isAccessibilityElement = true
        accessibilityTraits = .button
        update(table: table, theme: theme, force: true)
        keyboardObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revealEditingCell() }
        }
    }

    isolated deinit {
        if let keyboardObserver { NotificationCenter.default.removeObserver(keyboardObserver) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(table new: PipeTable, theme newTheme: EditorTheme, force: Bool = false) {
        guard force || new != table || newTheme != theme else { return }
        table = new
        theme = newTheme
        accessibilityLabel = "Table, \(table.columnCount) columns, \(table.rows.count) rows: " + table.header.joined(separator: ", ")
        accessibilityHint = "Tap a cell to edit it, or the header row to edit columns"
        if let e = editing, e.row >= table.rows.count || e.column >= table.columnCount { endEditing(commit: false) }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let m = theme.tableMargin
        let h = theme.tableRowHeight
        let padding = (theme.bodySize * 0.5).rounded()
        let column = bounds.width - margins.left - margins.right
        let widths = TableCellText.columnWidths(table, theme: theme, available: column, padding: padding)
        self.widths = widths
        let contentWidth = widths.reduce(0, +)
        let wasAtStart = scroll.contentOffset.x <= -scroll.contentInset.left + 0.5
        // The sideways indicator runs under the bottom rule, in the margin (not over the last row).
        scroll.frame = CGRect(x: 0, y: m, width: bounds.width, height: h * CGFloat(table.rows.count + 1) + 1 + m)
        scroll.horizontalScrollIndicatorInsets = UIEdgeInsets(top: 0, left: margins.left + 2, bottom: 2, right: margins.right + 2)
        scroll.contentInset = UIEdgeInsets(top: 0, left: margins.left, bottom: 0, right: margins.right)
        content.frame = CGRect(x: 0, y: 0, width: contentWidth, height: scroll.frame.height - m)
        scroll.contentSize = CGSize(width: contentWidth, height: scroll.frame.height)
        if wasAtStart { scroll.contentOffset.x = -margins.left }
        content.configure(table: table, theme: theme, widths: widths, rowHeight: h, padding: padding)
        if let e = editing, let r = cellRect(row: e.row, column: e.column) { field.frame = r.insetBy(dx: 2, dy: 2) }
        EdgeFade.update(scroll)
    }

    /// The clipped edge fades while columns are hidden past it.
    func scrollViewDidScroll(_ scrollView: UIScrollView) { EdgeFade.update(scrollView) }

    // MARK: - Editing in place (M4-1)

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let p = g.location(in: content)
        let h = theme.tableRowHeight
        let displayRow = Int(floor(p.y / h)) - 1
        guard p.y >= 0 else { return }
        if displayRow < 0 {
            // The header row: structure lives in the sheet. The cell commits
            // first and the keyboard goes; the sheet comes up on the next turn.
            let wasEditing = editing != nil
            endEditing(commit: true)
            if wasEditing { DispatchQueue.main.async { [weak self] in self?.onEdit?() } } else { onEdit?() }
            return
        }
        let order = table.displayOrder()
        guard displayRow < order.count, let c = column(at: p.x) else { return }
        begin(row: order[displayRow], column: c)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view !== field        // taps inside the field place its caret
    }

    private func column(at x: CGFloat) -> Int? {
        var left: CGFloat = 0
        for (c, w) in widths.enumerated() {
            if x < left + w { return c }
            left += w
        }
        return widths.isEmpty ? nil : widths.count - 1
    }

    /// A cell's frame in `content`, by its storage row.
    private func cellRect(row: Int, column c: Int) -> CGRect? {
        guard let displayRow = table.displayOrder().firstIndex(of: row), c < widths.count else { return nil }
        let h = theme.tableRowHeight
        let x = widths.prefix(c).reduce(0, +)
        return CGRect(x: x, y: h * CGFloat(displayRow + 1), width: widths[c], height: h)
    }

    private func begin(row: Int, column c: Int) {
        if let e = editing, e.row == row, e.column == c { return }
        endEditing(commit: true, resign: false)
        guard row < table.rows.count, c < table.columnCount else { return }
        editing = (row, c)
        let padding = (theme.bodySize * 0.5).rounded()
        field.font = BitFonts.font(theme.font, size: theme.tableFontSize)
        field.textAlignment = table.align[c] == .center ? .center : table.align[c] == .right ? .right : .natural
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: padding - 2, height: 1))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: padding - 2, height: 1))
        field.rightViewMode = .always
        field.text = table.rows[row][c]         // raw markdown while editing, like the Mac
        field.returnKeyType = isLastCell(row: row, column: c) ? .done : .next
        field.accessibilityLabel = table.header[c].isEmpty ? "Column \(c + 1)" : table.header[c]
        setNeedsLayout()
        layoutIfNeeded()
        field.isHidden = false
        field.becomeFirstResponder()
        // The value is selected, like a Mac cell: typing replaces it, a tap places the caret.
        field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
        revealEditingCell()
    }

    private func isLastCell(row: Int, column c: Int) -> Bool {
        table.displayOrder().last == row && c == table.columnCount - 1
    }

    /// Writes the cell back (one line of text changes) and hides the field.
    private func endEditing(commit: Bool, resign: Bool = true) {
        guard let e = editing else { return }
        editing = nil
        let value = PageText.nfc(field.text ?? "")
        if resign {
            field.isHidden = true
            if field.isFirstResponder {
                onFieldResigning?(true)
                field.resignFirstResponder()
                DispatchQueue.main.async { [weak self] in self?.onFieldResigning?(false) }
            }
        }
        guard commit, e.row < table.rows.count, e.column < table.columnCount, value != table.rows[e.row][e.column] else { return }
        var t = table
        t.rows[e.row][e.column] = value
        table = t              // shown at once; the text edit comes back as the same table
        onChange?(t)
        setNeedsLayout()
    }

    /// Return and Tab: the next cell, wrapping to the next row. Tab past the
    /// last cell adds a row (like the Mac); Return there ends editing.
    private func move(by step: Int, addingRows: Bool) {
        guard let e = editing else { return }
        let order = table.displayOrder()
        let n = table.columnCount
        guard let displayRow = order.firstIndex(of: e.row) else { return endEditing(commit: true) }
        let last = displayRow * n + e.column + step >= table.rows.count * n
        endEditing(commit: true, resign: last && !addingRows)
        var index = displayRow * n + e.column + step
        if index >= table.rows.count * n {
            guard addingRows else { return }
            var t = table
            t.rows.append(Array(repeating: "", count: n))
            table = t
            onChange?(t)
            begin(row: t.rows.count - 1, column: 0)     // empty cells sort last: the new row is the last one shown
            return
        }
        index = max(0, index)
        let newOrder = table.displayOrder()
        let r = index / n
        guard r < newOrder.count else {
            field.isHidden = true
            onFieldResigning?(true)
            field.resignFirstResponder()
            DispatchQueue.main.async { [weak self] in self?.onFieldResigning?(false) }
            return
        }
        begin(row: newOrder[r], column: index % n)
    }

    private func revealEditingCell() {
        guard let e = editing, let r = cellRect(row: e.row, column: e.column) else { return }
        scroll.scrollRectToVisible(r.insetBy(dx: -max(margins.left, margins.right), dy: 0), animated: true)
        onReveal?(content.convert(r, to: self).insetBy(dx: 0, dy: -theme.tableRowHeight))
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        move(by: 1, addingRows: false)
        return false
    }

    func textFieldDidEndEditing(_ textField: UITextField, reason: UITextField.DidEndEditingReason) {
        // Focus went elsewhere (the text, another app): keep what was typed.
        if editing != nil { endEditing(commit: true) }
    }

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

/// The field over a cell being edited. Tab / ⇧Tab on a hardware keyboard
/// move between cells instead of leaving the field.
private final class GridCellField: UITextField {
    var onTab: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        borderStyle = .none
        backgroundColor = .systemBackground
        layer.cornerRadius = 6
        layer.borderWidth = 1.5
        layer.borderColor = UIColor.tintColor.cgColor
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        inlinePredictionType = .no
        writingToolsBehavior = .none
        mathExpressionCompletionType = .no
        autocapitalizationType = .sentences
        clearButtonMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        layer.borderColor = tintColor.cgColor
    }

    override var keyCommands: [UIKeyCommand]? {
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(nextCell))
        let back = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(previousCell))
        tab.wantsPriorityOverSystemBehavior = true
        back.wantsPriorityOverSystemBehavior = true
        return [tab, back]
    }

    @objc private func nextCell() { onTab?(1) }
    @objc private func previousCell() { onTab?(-1) }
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

#if os(iOS)
/// A soft edge where a horizontally scrolling view is clipped (your note):
/// a fade on each side that has hidden content, only while it does. The
/// system's left/right scroll edge effects don't show without an inset there.
/// Call from layout and on every scroll (the mask follows the bounds).
public enum EdgeFade {
    public static func update(_ scroll: UIScrollView, width: CGFloat = 18) {
        let b = scroll.bounds
        let left = b.minX > -scroll.adjustedContentInset.left + 0.5
        let right = scroll.contentSize.width + scroll.adjustedContentInset.right - b.maxX > 0.5
        guard left || right, b.width > 2 * width else { scroll.layer.mask = nil; return }
        let mask = (scroll.layer.mask as? CAGradientLayer) ?? CAGradientLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = b
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        let f = Double(width / b.width)
        let clear = UIColor.clear.cgColor, solid = UIColor.black.cgColor
        mask.colors = [left ? clear : solid, solid, solid, right ? clear : solid]
        mask.locations = [0, NSNumber(value: f), NSNumber(value: 1 - f), 1]
        scroll.layer.mask = mask
        CATransaction.commit()
    }
}
#endif
