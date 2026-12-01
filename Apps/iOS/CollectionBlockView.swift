import UIKit
import BitKit
import BitTextKit

/// A collection inside a page on iPhone (`bit-view`, M4-9, M6-9): its title,
/// then up to six rows in the block's view, drawn with the collection
/// screen's own cells (`CollectionCells.swift`) and edited in place as there:
/// the table's values, checkboxes, selects and dates, a tap on a title, a
/// list row or a tile opens the page; past six rows, "N more" opens the
/// collection. A calendar block lists the coming dated rows (M5-17).
///
/// The cells are made once and reconfigured when the collection changes, so
/// typing in the page and scrolling past the block never rebuild it.
final class EmbeddedCollectionView: UIView, EmbedView, CollectionCellOwner, UIScrollViewDelegate, UIContextMenuInteractionDelegate {
    let collectionId: String
    let view: String?
    var embedKey: String { "\(collectionId)|\(view ?? "")" }
    var sideMargins: (left: CGFloat, right: CGFloat) = (20, 20) {
        didSet { if sideMargins != oldValue { setNeedsLayout() } }
    }
    var onHeightChange: (() -> Void)?
    var onFieldResigning: ((Bool) -> Void)?
    var onReveal: ((CGRect) -> Void)?
    var onOpen: ((String) -> Void)?
    var onChangeView: ((String) -> Void)?
    var onRemove: (() -> Void)?

    static let maxRows = 6
    static let tileWidth: CGFloat = 148
    private static let titleHeight: CGFloat = 30
    private static let rowHeight: CGFloat = 44

    private var observation: StoreObservation?
    private var thumbnails: NSObjectProtocol?
    private var keyboard: NSObjectProtocol?
    private var snap: CollectionSnapshot?
    private var current: CollectionView?
    private var rows: [CollectionRow] = []
    /// Rows past the cap (the "N more" row).
    private var more = 0
    private var columns: [PropDef] = []
    private var kind: CollectionView.Kind = .table
    private var placedAtMargin = false
    private weak var editingField: UIView?

    private let title = UIButton(type: .system)
    /// Table and gallery scroll sideways, edge to edge.
    private let scroll = SidewaysScrollView()
    private let header = TableHeaderRow()
    private var tableRows: [TableRowCell] = []
    private var tiles: [CardCell] = []
    private var listRows: [BlockListRow] = []
    private let moreButton = UIButton(type: .system)

    init(collectionId: String, view: String?) {
        self.collectionId = collectionId
        self.view = view
        super.init(frame: .zero)
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        c.imagePlacement = .trailing
        c.imagePadding = 4
        c.contentInsets = .zero
        c.baseForegroundColor = .label
        title.configuration = c
        title.contentHorizontalAlignment = .leading
        title.addAction(UIAction { [weak self] _ in self?.openCollection() }, for: .primaryActionTriggered)
        addSubview(title)
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.isDirectionalLockEnabled = true
        scroll.delegate = self
        addSubview(scroll)
        moreButton.contentHorizontalAlignment = .leading
        moreButton.addAction(UIAction { [weak self] _ in self?.openCollection() }, for: .primaryActionTriggered)
        addSubview(moreButton)
        addInteraction(UIContextMenuInteraction(delegate: self))
        observation = App.store.observeCollection(collectionId) { [weak self] snap in self?.apply(snap) }
        // Thumbnails arrive after the first build.
        thumbnails = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { [weak self] note in
            let src = note.userInfo?["src"] as? String
            MainActor.assumeIsolated {
                guard let self, self.kind == .gallery else { return }
                for (i, r) in self.rows.enumerated() where r.firstImage == src && i < self.tiles.count {
                    self.tiles[i].configure(r, meta: CollectionSupport.metaLine(r, columns: self.columns, max: 2))
                }
            }
        }
        keyboard = NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revealEditingField() }
        }
    }

    isolated deinit {
        if let thumbnails { NotificationCenter.default.removeObserver(thumbnails) }
        if let keyboard { NotificationCenter.default.removeObserver(keyboard) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Data

    private func apply(_ s: CollectionSnapshot?) {
        snap = s
        guard let s else { rows = []; more = 0; build(); onHeightChange?(); return }
        let v = CollectionView.resolve(view, in: s.views)
        current = v
        kind = v.kind
        columns = v.columns(s.schema)
        let all = CollectionSupport.rows(s, view: v)
        rows = Array(all.prefix(Self.maxRows))
        more = all.count - rows.count
        // A calendar block (2-3, M5-17): the coming dated rows (today on), as a short list, date first.
        if v.kind == .calendar {
            kind = .list
            more = 0
            if let date = CollectionQuery.calendarDate(v, schema: s.schema) {
                rows = CollectionQuery.datedList(v, schema: s.schema, rows: s.rows, from: DailyNotes.today(), limit: Self.maxRows).map(\.row)
                columns = [date] + columns.filter { $0.key != date.key }
            } else {
                rows = []
            }
        }
        // The block's view after its name once the collection's views have names (M6-1).
        var name = AttributedString(s.page.displayTitle, attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.semibold)]))
        if s.views.contains(where: { $0.name != nil }) {
            name += AttributedString("  " + v.title, attributes: AttributeContainer([
                .font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.secondaryLabel]))
        }
        title.configuration?.attributedTitle = name
        // Touch and hold the title: which view the block shows, Open, Remove from Page.
        title.menu = UIMenu(children: [
            UIMenu(title: "Show View", image: UIImage(systemName: "rectangle.stack"), options: .singleSelection, children: s.views.map { view in
                UIAction(title: view.title, image: UIImage(systemName: view.kind.symbol), state: view.id == v.id ? .on : .off) { [weak self] _ in
                    if view.id != v.id { self?.onChangeView?(view.id) }
                }
            }),
            UIAction(title: "Open \(s.page.displayTitle)", image: UIImage(systemName: "arrow.up.forward.square")) { [weak self] _ in self?.openCollection() },
            // As the Mac block's New (parity-6): a row with the view's filter values (dated today in a calendar), opened.
            UIAction(title: "New Page", image: UIImage(systemName: "plus")) { [weak self] _ in self?.newRow() },
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Remove from Page", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.onRemove?() },
            ]),
        ])
        build()
        onHeightChange?()
    }

    /// A new row of the collection, as the collection screen's New makes it.
    private func newRow() {
        guard let snap, let v = current else { return }
        let dated = v.kind == .calendar && CollectionQuery.calendarDate(v, schema: snap.schema) != nil ? snap.today : nil
        let props = CollectionQuery.newRowProps(v, schema: snap.schema, dated: dated, day: CollectionSupport.day(snap))
        let id = collectionId
        Task { @MainActor [weak self] in
            do {
                let page = try await App.store.addRow(to: id, props: props)
                let editor = EditorViewController(pageId: page.id)
                editor.startEditingTitle = true
                self?.host?.navigationController?.pushViewController(editor, animated: true)
            } catch { CollectionSupport.failed(error) }
        }
    }

    /// The cells for the rows, reused (a value edit reconfigures them in place).
    private func build() {
        let table = kind == .table && !rows.isEmpty, gallery = kind == .gallery, list = kind == .list
        // Table.
        header.isHidden = !table
        if table, header.superview == nil { scroll.addSubview(header) }
        resize(&tableRows, to: table ? rows.count : 0, in: scroll) { TableRowCell(frame: .zero) }
        // Gallery.
        resize(&tiles, to: gallery ? rows.count : 0, in: scroll) {
            let card = CardCell(frame: .zero)
            card.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tileTapped(_:))))
            return card
        }
        for (r, card) in zip(rows, tiles) { card.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 2)) }
        // List.
        resize(&listRows, to: list ? rows.count : 0, in: self) {
            let row = BlockListRow()
            row.addAction(UIAction { [weak self, weak row] _ in if let id = row?.rowId { self?.open(id) } }, for: .primaryActionTriggered)
            return row
        }
        for (i, (r, row)) in zip(rows, listRows).enumerated() {
            row.configure(r, columns: columns, separator: i < rows.count - 1 || more > 0)
        }
        // "N more".
        moreButton.isHidden = more == 0
        if more > 0 {
            var c = UIButton.Configuration.plain()
            c.attributedTitle = AttributedString("\(more.formatted()) more", attributes: AttributeContainer([
                .font: UIFont.preferredFont(forTextStyle: .subheadline)]))
            c.contentInsets = .zero
            moreButton.configuration = c
            moreButton.accessibilityHint = "Opens the collection"
        }
        setNeedsLayout()
    }

    private func resize<V: UIView>(_ views: inout [V], to n: Int, in parent: UIView, make: () -> V) {
        while views.count > n { views.removeLast().removeFromSuperview() }
        while views.count < n {
            let v = make()
            parent.addSubview(v)
            views.append(v)
        }
    }

    private var listHeights: [CGFloat] { listRows.map { $0.height(width: max(1, bounds.width - sideMargins.left - sideMargins.right)) } }

    func fittingHeight(width: CGFloat) -> CGFloat {
        if rows.isEmpty { return 60 }
        let moreHeight = more > 0 ? Self.rowHeight : 8
        switch kind {
        case .gallery: return Self.titleHeight + CardCell.height(width: Self.tileWidth) + moreHeight
        case .table: return Self.titleHeight + Self.rowHeight * CGFloat(rows.count + 1) + moreHeight
        default:
            let w = max(1, width - sideMargins.left - sideMargins.right)
            return Self.titleHeight + listRows.reduce(0) { $0 + $1.height(width: w) } + moreHeight
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let m = sideMargins
        let inner = bounds.width - m.left - m.right
        title.frame = CGRect(x: m.left, y: 0, width: inner, height: 26)
        var y = Self.titleHeight
        switch kind {
        case .table where !rows.isEmpty:
            let widths = CollectionCells.tableWidths(columns, available: inner)
            let tableWidth = widths.reduce(0, +)
            let height = Self.rowHeight * CGFloat(rows.count + 1)
            placeScroll(y: y, height: height, contentWidth: tableWidth)
            header.frame = CGRect(x: 0, y: 0, width: tableWidth, height: Self.rowHeight)
            header.configure(columns: columns, widths: widths, sort: current?.sort,
                             onTap: { [weak self] key in self?.headerTapped(key) }, menu: { [weak self] key in self?.headerMenu(key) })
            for (i, (r, cell)) in zip(rows, tableRows).enumerated() {
                cell.frame = CGRect(x: 0, y: Self.rowHeight * CGFloat(i + 1), width: tableWidth, height: Self.rowHeight)
                cell.configure(r, columns: columns, widths: widths, owner: self, last: i == rows.count - 1)
            }
            y += height
        case .gallery:
            let h = CardCell.height(width: Self.tileWidth)
            let gap: CGFloat = 12
            for (i, card) in tiles.enumerated() {
                card.frame = CGRect(x: CGFloat(i) * (Self.tileWidth + gap), y: 0, width: Self.tileWidth, height: h)
            }
            placeScroll(y: y, height: h, contentWidth: max(0, CGFloat(tiles.count) * (Self.tileWidth + gap) - gap))
            y += h
        default:
            scroll.frame = .zero
            for (row, h) in zip(listRows, listHeights) {
                row.frame = CGRect(x: m.left, y: y, width: inner, height: h)
                y += h
            }
        }
        moreButton.frame = CGRect(x: m.left, y: y, width: inner, height: Self.rowHeight)
    }

    /// The sideways scroller runs edge to edge and starts on the text's margin.
    private func placeScroll(y: CGFloat, height: CGFloat, contentWidth: CGFloat) {
        let m = sideMargins
        let frame = CGRect(x: 0, y: y, width: bounds.width, height: height)
        if scroll.frame != frame { scroll.frame = frame }
        let inset = UIEdgeInsets(top: 0, left: m.left, bottom: 0, right: m.right)
        if scroll.contentInset != inset { scroll.contentInset = inset }
        scroll.contentSize = CGSize(width: contentWidth, height: height)
        if !placedAtMargin || scroll.contentOffset.x < -m.left { scroll.contentOffset.x = -m.left; placedAtMargin = true }
        EdgeFade.update(scroll)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { EdgeFade.update(scrollView) }

    // MARK: - Actions

    private var host: UIViewController? {
        var r: UIResponder? = self
        while let next = r?.next {
            if let vc = next as? UIViewController { return vc }
            r = next
        }
        return nil
    }

    private func openCollection() { onOpen?(collectionId) }

    func open(_ id: String) { onOpen?(id) }

    @objc private func tileTapped(_ g: UITapGestureRecognizer) {
        guard let card = g.view as? CardCell, let i = tiles.firstIndex(of: card), i < rows.count else { return }
        open(rows[i].id)
    }

    /// A header tap sorts the block's view (the collection's own view, as on its screen).
    private func headerTapped(_ key: String) {
        guard let snap, var v = current else { return }
        v.toggleSort(key)
        CollectionSupport.save(v, in: snap.context)
    }

    private func headerMenu(_ key: String) -> UIMenu? {
        guard let snap, let def = snap.schema.first(where: { $0.key == key }) else { return nil }
        let ask: CollectionSupport.Ask = { [weak self] p, d in self?.ask(p, done: d) }
        return CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, in: snap.context, view: current, ask: ask), title: def.name)
    }

    // MARK: - CollectionCellOwner

    var collectionContext: CollectionContext? { snap?.context }

    func ask(_ prompt: CollectionSupport.Prompt, done: @escaping (String) -> Void) {
        CollectionSupport.ask(prompt, from: host, done: done)
    }

    func pickDate(_ iso: String?, done: @escaping (String?) -> Void) {
        host?.presentFitting(DateSheet(iso: iso, done: done))
    }

    func pickPages(_ title: String, chosen: [PageRef], done: @escaping ([PageRef]) -> Void) {
        guard let host else { return }
        PageLinkSheet.present(from: host, title: title, chosen: chosen, multiple: true, done: done)
    }

    func fieldResigning(_ on: Bool) { onFieldResigning?(on) }

    func fieldBegan(_ field: UIView) {
        editingField = field
        revealEditingField()
    }

    /// The field being edited, sideways in the table and up from under the keyboard.
    private func revealEditingField() {
        guard let f = editingField, f.isFirstResponder else { return }
        scroll.scrollRectToVisible(f.convert(f.bounds, to: scroll).insetBy(dx: -16, dy: 0), animated: true)
        onReveal?(f.convert(f.bounds, to: self).insetBy(dx: 0, dy: -Self.rowHeight))
    }

    // MARK: - Touch and hold: the page's preview and the page menu

    private func rowId(at p: CGPoint) -> (id: String, view: UIView)? {
        for (r, cell) in zip(rows, tableRows) where cell.convert(cell.bounds, to: self).contains(p) {
            // Only the title: a value's own control keeps its menu.
            let local = convert(p, to: cell)
            return local.x < (CollectionCells.tableWidths(columns, available: bounds.width - sideMargins.left - sideMargins.right).first ?? 0)
                ? (r.id, cell) : nil
        }
        for (r, card) in zip(rows, tiles) where card.convert(card.bounds, to: self).contains(p) { return (r.id, card) }
        for (r, row) in zip(rows, listRows) where row.frame.contains(p) { return (r.id, row) }
        return nil
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let (id, source) = rowId(at: location), let s = App.store.summary(id), let host else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: { PagePreviewController(pageId: id) }) { [weak self, weak host] _ in
            guard let host else { return nil }
            return PageActions.menu(for: s, from: host, sourceView: source, open: { self?.open(id) }, onDeleted: {})
        }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        guard let id = identifier as? String, let i = rows.firstIndex(where: { $0.id == id }) else { return nil }
        let v: UIView? = i < tiles.count ? tiles[i] : i < listRows.count ? listRows[i] : i < tableRows.count ? tableRows[i] : nil
        guard let v, v.window != nil else { return nil }
        let params = UIPreviewParameters()
        params.visiblePath = UIBezierPath(roundedRect: v.bounds, cornerRadius: 12)
        return UITargetedPreview(view: v, parameters: params)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                animator: any UIContextMenuInteractionCommitAnimating) {
        guard let id = configuration.identifier as? String else { return }
        animator.addCompletion { [weak self] in self?.open(id) }
    }
}

/// A list row in a block: the collection's list content (`CollectionCells.listContent`)
/// and a disclosure chevron, highlighted while pressed like a list cell.
///
/// A button, not a bare `UIControl`: UIKit gives a single tap on a button to
/// the button, ahead of the tap recognizers around it, and a button sends
/// `.primaryActionTriggered` for it; a bare control is sure of neither.
final class BlockListRow: UIButton {
    private(set) var rowId: String?
    private let content = UIListContentView(configuration: UIListContentConfiguration.subtitleCell())
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward",
                                                     withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)))
    private let line = UIView()
    private var measured: (width: CGFloat, height: CGFloat)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        content.isUserInteractionEnabled = false
        addSubview(content)
        chevron.tintColor = .tertiaryLabel
        addSubview(chevron)
        line.backgroundColor = .separator
        addSubview(line)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ r: CollectionRow, columns: [PropDef], separator: Bool) {
        rowId = r.id
        var c = CollectionCells.listContent(r, columns: columns, max: 3)
        c.directionalLayoutMargins.leading = 0
        if content.configuration as? UIListContentConfiguration != c {
            content.configuration = c
            measured = nil
        }
        line.isHidden = !separator
        accessibilityLabel = [c.text, c.secondaryText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        setNeedsLayout()
    }

    func height(width: CGFloat) -> CGFloat {
        if let measured, measured.width == width { return measured.height }
        let h = max(44, ceil(content.systemLayoutSizeFitting(CGSize(width: width - 24, height: 0),
                                                             withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height))
        measured = (width, h)
        return h
    }

    override var isHighlighted: Bool {
        didSet { backgroundColor = isHighlighted ? .systemFill : nil }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = chevron.intrinsicContentSize
        content.frame = CGRect(x: 0, y: 0, width: bounds.width - size.width - 8, height: bounds.height)
        chevron.frame = CGRect(x: bounds.width - size.width, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        let hair = 1 / max(1, traitCollection.displayScale)
        let textX = (content.configuration as? UIListContentConfiguration)?.image == nil ? 0 : 40
        line.frame = CGRect(x: CGFloat(textX), y: bounds.height - hair, width: bounds.width - CGFloat(textX), height: hair)
    }
}
