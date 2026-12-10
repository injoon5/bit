import UIKit
import BitKit
import BitTextKit

extension CollectionViewController: CollectionTableOwner {
    var tableColumns: [PropDef] { columns }
    var sectionRowCounts: [Int] { sections.map(\.shown.count) }
    var collectionContext: CollectionContext? { snap?.context }
    /// Under the tabs: in the bar's palette they're in the safe area already.
    var columnHeaderPin: CGFloat { tabsInPalette ? 0 : Self.tabBarHeight }

    func ask(_ prompt: CollectionSupport.Prompt, done: @escaping (String) -> Void) { CollectionSupport.ask(prompt, from: self, done: done) }

    func pickDate(_ iso: String?, done: @escaping (String?) -> Void) {
        presentFitting(DateSheet(iso: iso, done: done))
    }

    func pickPages(_ title: String, chosen: [PageRef], done: @escaping ([PageRef]) -> Void) {
        PageLinkSheet.present(from: self, title: title, chosen: chosen, multiple: true, done: done)
    }
}

/// What the table's layout asks of the collection screen (the rows ask `CollectionCellOwner`).
@MainActor protocol CollectionTableOwner: CollectionCellOwner {
    /// Section 0's height: the text, the view tabs and the count.
    var headerHeight: CGFloat { get }
    var tableColumns: [PropDef] { get }
    /// Rows shown in each section after section 0 (a folded group: 0).
    var sectionRowCounts: [Int] { get }
    /// Whether each section has a group header row.
    var isGrouped: Bool { get }
    /// How far under the top of the visible area the column header pins
    /// once scrolled past: the view tabs' height (S-21).
    var columnHeaderPin: CGFloat { get }
}

// MARK: - Table layout

/// The table on iPhone: rows as wide as their columns (wider than the screen
/// scrolls sideways), the page header pinned to the left edge, the column
/// header as a supplementary row. A plain `UICollectionViewLayout`, because
/// compositional layouts don't scroll in two directions.
final class TableGridLayout: UICollectionViewLayout {
    weak var owner: (any CollectionTableOwner)?
    static let header = "columns"
    /// A group's header row, pinned to the screen's left edge like the text.
    static let groupHeader = "group"
    let rowHeight: CGFloat = 44
    /// The system's side margin, so the table lines up with the large title.
    var margin: CGFloat { collectionView?.layoutMargins.left ?? 16 }
    private(set) var widths: [CGFloat] = []
    private var headerHeight: CGFloat = 120
    private var top: UICollectionViewLayoutAttributes?
    private var columnHeader: UICollectionViewLayoutAttributes?
    /// Rows and group headers, top to bottom (uniform height, so a visible
    /// range is a slice).
    private var items: [UICollectionViewLayoutAttributes] = []
    private var cells: [IndexPath: UICollectionViewLayoutAttributes] = [:]
    private var groupHeaders: [Int: UICollectionViewLayoutAttributes] = [:]
    private var bottom: CGFloat = 0

    var tableWidth: CGFloat { widths.reduce(0, +) }
    /// Where the column header starts (the fades cover from here down).
    var rowsTop: CGFloat { headerHeight }

    /// A vertical scroll moves only the pinned column header (S-21): its
    /// invalidation says so, and `prepare` then places that one view.
    private final class Context: UICollectionViewLayoutInvalidationContext {
        var pinOnly = false
    }
    override class var invalidationContextClass: AnyClass { Context.self }
    private var needsPrepare = true

    override func invalidateLayout(with context: UICollectionViewLayoutInvalidationContext) {
        if (context as? Context)?.pinOnly != true { needsPrepare = true }
        super.invalidateLayout(with: context)
    }

    /// The column header's y: at its place under the count, or pinned under
    /// the view tabs once that has scrolled past.
    private func columnHeaderY(offset: CGFloat) -> CGFloat {
        guard let cv = collectionView else { return headerHeight }
        return max(headerHeight, offset + cv.safeAreaInsets.top + (owner?.columnHeaderPin ?? 0))
    }

    override func prepare() {
        super.prepare()
        guard let cv = collectionView, let owner else { return }
        guard needsPrepare else {
            columnHeader?.frame.origin.y = columnHeaderY(offset: cv.contentOffset.y)
            return
        }
        needsPrepare = false
        // Fill the screen when the columns are narrower than it.
        widths = CollectionCells.tableWidths(owner.tableColumns, available: cv.bounds.width - 2 * margin)
        let header = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: 0, section: 0))
        headerHeight = owner.headerHeight
        header.frame = CGRect(x: cv.contentOffset.x, y: 0, width: cv.bounds.width, height: headerHeight)
        header.zIndex = 2
        top = header
        let columns = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.header, with: IndexPath(item: 0, section: 1))
        columns.frame = CGRect(x: margin, y: columnHeaderY(offset: cv.contentOffset.y), width: tableWidth, height: rowHeight)
        // Over the rows and the group headers that scroll under it.
        columns.zIndex = 5
        columnHeader = columns
        items = []
        cells = [:]
        groupHeaders = [:]
        var y = headerHeight + rowHeight
        for (s, count) in owner.sectionRowCounts.enumerated() {
            if owner.isGrouped {
                let h = UICollectionViewLayoutAttributes(forSupplementaryViewOfKind: Self.groupHeader, with: IndexPath(item: 0, section: s + 1))
                h.frame = CGRect(x: cv.contentOffset.x, y: y, width: cv.bounds.width, height: rowHeight)
                h.zIndex = 1
                items.append(h)
                groupHeaders[s + 1] = h
                y += rowHeight
            }
            for i in 0..<count {
                let a = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: i, section: s + 1))
                a.frame = CGRect(x: margin, y: y, width: tableWidth, height: rowHeight)
                items.append(a)
                cells[a.indexPath] = a
                y += rowHeight
            }
        }
        bottom = y
    }

    override var collectionViewContentSize: CGSize {
        CGSize(width: tableWidth + 2 * margin, height: bottom + 40)
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let cv = collectionView else { return nil }
        var result: [UICollectionViewLayoutAttributes] = []
        if let h = top {
            h.frame.origin.x = cv.contentOffset.x + cv.adjustedContentInset.left
            if h.frame.intersects(rect) { result.append(h) }
        }
        if let columnHeader, columnHeader.frame.intersects(rect) { result.append(columnHeader) }
        // Uniform rows: only the visible range.
        let start = headerHeight + rowHeight
        let first = max(0, Int((rect.minY - start) / rowHeight))
        let last = min(items.count - 1, Int((rect.maxY - start) / rowHeight) + 1)
        if first <= last {
            for a in items[first...last] {
                if a.representedElementCategory == .supplementaryView { a.frame.origin.x = cv.contentOffset.x }
                if a.frame.intersects(rect) { result.append(a) }
            }
        }
        return result
    }

    override func layoutAttributesForItem(at ip: IndexPath) -> UICollectionViewLayoutAttributes? {
        ip.section == 0 ? top : cells[ip]
    }

    override func layoutAttributesForSupplementaryView(ofKind kind: String, at ip: IndexPath) -> UICollectionViewLayoutAttributes? {
        kind == Self.groupHeader ? groupHeaders[ip.section] : columnHeader
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        guard let cv = collectionView else { return false }
        if newBounds.width != cv.bounds.width || newBounds.minX != cv.bounds.minX { return true }
        // Vertically: only while the column header is (or was) pinned.
        guard let columnHeader else { return false }
        return abs(columnHeaderY(offset: newBounds.minY) - columnHeader.frame.minY) > 0.01
    }

    override func invalidationContext(forBoundsChange newBounds: CGRect) -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        guard let cv = collectionView, let c = context as? Context,
              newBounds.width == cv.bounds.width, newBounds.minX == cv.bounds.minX else { return context }
        c.pinOnly = true
        c.invalidateSupplementaryElements(ofKind: Self.header, at: [IndexPath(item: 0, section: 1)])
        return c
    }
}

// MARK: - Cells

/// Section 0: room for the page's text and the switcher (both laid over it
/// by the controller), then the row count.
final class HeaderCell: UICollectionViewCell {
    static let id = "header"
    private let count = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        count.font = .preferredFont(forTextStyle: .footnote)
        count.textColor = .tertiaryLabel
        count.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(count)
        NSLayoutConstraint.activate([
            count.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            count.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            count.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(count n: Int, total: Int) {
        count.text = n == total ? (n == 1 ? "1 page" : "\(n) pages") : "\(n) of \(total) pages"
    }
}
