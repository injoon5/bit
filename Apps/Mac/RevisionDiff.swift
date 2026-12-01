import AppKit
import BitKit

/// Revert To ▸ <version> (M7-6): a sheet with what reverting would change,
/// as a unified diff in GitHub's look (owner feedback, M8): `UnifiedDiff`
/// rows in a stock table, line numbers for now and for the version, lines
/// reverting takes out tinted red, lines it brings back green, the changed
/// words marked; unchanged stretches folded into bars that open on a click.
/// Cancel, or Revert through the existing path (M2-9: the text it replaces is
/// kept as "Before reverting"). The direction stays M7-14's: now → version.
final class RevisionDiffController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let revision: Revision
    private let onRevert: () -> Void
    private let model: DiffRowModel
    private let table = NSTableView()

    static let size = NSSize(width: 760, height: 520)
    static let gapHeight: CGFloat = 26

    init(revision: Revision, current: String, onRevert: @escaping () -> Void) {
        self.revision = revision
        self.onRevert = onRevert
        model = DiffRowModel(UnifiedDiff.make(from: current, to: revision.body), fontSize: 12)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: Self.size))
        let diff = model.diff

        let title = NSTextField(labelWithString: "Revert to the version from \(RevisionLabels.title(revision))?")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingTail
        let counts = NSTextField(labelWithAttributedString: Self.counts(added: diff.added, removed: diff.removed))
        let detail = NSTextField(wrappingLabelWithString: diff.hasChanges
            ? "\(RevisionLabels.detail(revision)). The page as it is now is kept as a version."
            : "\(RevisionLabels.detail(revision)). This version is the same as the page now.")
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor

        let column = NSTableColumn(identifier: .init("diff"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.gridStyleMask = []
        table.backgroundColor = .textBackgroundColor
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderColor = .separatorColor
        box.borderWidth = 1
        box.fillColor = .textBackgroundColor
        box.contentView = scroll
        box.contentViewMargins = .zero

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let revert = NSButton(title: "Revert", target: self, action: #selector(revert(_:)))
        revert.keyEquivalent = "\r"
        revert.isEnabled = diff.hasChanges

        for v in [title, counts, detail, box, cancel, revert] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        counts.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            counts.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            counts.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 12),
            counts.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            box.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            box.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            box.bottomAnchor.constraint(equalTo: revert.topAnchor, constant: -16),
            revert.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            revert.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            cancel.trailingAnchor.constraint(equalTo: revert.leadingAnchor, constant: -12),
            cancel.centerYAnchor.constraint(equalTo: revert.centerYAnchor),
            revert.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            cancel.widthAnchor.constraint(equalTo: revert.widthAnchor),
        ])
        // At least the old fixed size; a long diff on a big window gets the room (S-10).
        root.widthAnchor.constraint(greaterThanOrEqualToConstant: Self.size.width).isActive = true
        root.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.size.height).isActive = true
        view = root
        preferredContentSize = Self.size
    }

    /// A sheet is fixed unless its window says otherwise: resizable, the first size its minimum.
    override func viewWillAppear() {
        super.viewWillAppear()
        guard let window = view.window else { return }
        window.styleMask.insert(.resizable)
        window.contentMinSize = Self.size
    }

    /// Row heights follow the table's width (lines wrap in the text column).
    private var laidOutWidth: CGFloat = 0
    override func viewDidLayout() {
        super.viewDidLayout()
        let w = table.bounds.width
        guard w > 0, w != laidOutWidth else { return }
        laidOutWidth = w
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<model.rows.count))
    }

    /// "+4 −3", green and red.
    static func counts(added: Int, removed: Int) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let s = NSMutableAttributedString(string: "+\(added)", attributes: [.font: font, .foregroundColor: NSColor.systemGreen])
        s.append(NSAttributedString(string: "  \u{2212}\(removed)", attributes: [.font: font, .foregroundColor: NSColor.systemRed]))
        return s
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { model.rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        switch model.rows[row] {
        case .line(let layout): layout.height(width: max(200, tableView.bounds.width), metrics: model.metrics)
        case .gap: Self.gapHeight
        }
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch model.rows[row] {
        case .line(let layout):
            let cell = tableView.makeView(withIdentifier: DiffLineCell.id, owner: nil) as? DiffLineCell ?? DiffLineCell()
            cell.show(layout, metrics: model.metrics)
            return cell
        case .gap(let gap):
            let cell = tableView.makeView(withIdentifier: DiffGapCell.id, owner: nil) as? DiffGapCell ?? DiffGapCell()
            cell.show(gap.count, gutter: 2 * model.metrics.gutter, textX: model.metrics.textX)
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    /// A click on a gap opens it in place (only its rows are added).
    @objc private func clicked(_ sender: Any?) {
        let row = table.clickedRow
        guard row >= 0, case .gap = model.rows[row] else { return }
        let count = model.open(row)
        table.beginUpdates()
        table.removeRows(at: IndexSet(integer: row), withAnimation: [])
        table.insertRows(at: IndexSet(integersIn: row..<(row + count)), withAnimation: .effectFade)
        table.endUpdates()
    }

    @objc private func cancel(_ sender: Any?) {
        dismiss(sender)
    }

    @objc private func revert(_ sender: Any?) {
        dismiss(sender)
        onRevert()
    }
}

/// A line of the diff, drawn by `DiffLineLayout`.
final class DiffLineCell: NSView {
    static let id = NSUserInterfaceItemIdentifier("diff-line")
    private var layout: DiffLineLayout?
    private var metrics: DiffMetrics?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func show(_ layout: DiffLineLayout, metrics: DiffMetrics) {
        self.layout = layout
        self.metrics = metrics
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let layout, let metrics, let ctx = NSGraphicsContext.current?.cgContext else { return }
        layout.draw(in: ctx, bounds: bounds, metrics: metrics, colors: .current())
    }
}

/// A folded stretch: a quiet bar with an expand symbol over the gutters and
/// "12 unchanged lines" in the text column; a click opens it.
final class DiffGapCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("diff-gap")
    private let symbol = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var symbolCenter: NSLayoutConstraint!
    private var labelLeading: NSLayoutConstraint!

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        wantsLayer = true
        symbol.image = NSImage(systemSymbolName: "arrow.up.and.down", accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        symbol.contentTintColor = .secondaryLabelColor
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        for v in [symbol, label] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        symbolCenter = symbol.centerXAnchor.constraint(equalTo: leadingAnchor)
        labelLeading = label.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            symbolCenter, labelLeading,
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ count: Int, gutter: CGFloat, textX: CGFloat) {
        label.stringValue = DiffRowModel.gapTitle(count)
        symbolCenter.constant = gutter / 2
        labelLeading.constant = textX
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(0.08).cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
