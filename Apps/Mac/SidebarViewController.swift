import AppKit

/// Stock NSOutlineView source list in the stock `.sidebar` split item, on the
/// system glass, like Finder (PLAN §15 M0-9).
final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    var onSelect: ((SidebarPage) -> Void)?
    private let outline = NSOutlineView()

    private enum Node {
        case section(SidebarPage.Section)
        case page(SidebarPage)
    }
    private final class Box: NSObject {
        let node: Node
        let children: [Box]
        init(_ node: Node, _ children: [Box]) { self.node = node; self.children = children }
    }
    private var roots: [Box] = []

    private static func makeRoots() -> [Box] {
        func box(_ p: SidebarPage) -> Box { Box(.page(p), p.children.map(box)) }
        // An untitled section's pages are top-level rows, not children of an
        // invisible parent (which would indent them one level).
        return SidebarPage.sections.flatMap { section -> [Box] in
            section.title == nil ? section.pages.map(box) : [Box(.section(section), section.pages.map(box))]
        }
    }

    override func loadView() {
        let root = NSView()
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("main"))
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.backgroundColor = .clear
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .default
        outline.dataSource = self
        outline.delegate = self
        outline.autosaveExpandedItems = false
        scroll.documentView = outline

        root.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        view = root
        roots = Self.makeRoots()
        outline.reloadData()
        for r in roots { outline.expandItem(r, expandChildren: true) }
    }

    func select(_ page: SidebarPage) {
        _ = view
        for row in 0..<outline.numberOfRows {
            if let box = outline.item(atRow: row) as? Box, case .page(let p) = box.node, p == page {
                outline.selectRowIndexes([row], byExtendingSelection: false)
                return
            }
        }
    }

    // MARK: Data source

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? Box)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? Box)?.children[index] ?? roots[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? Box)?.children.isEmpty ?? true)
    }

    // MARK: Delegate

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        if case .section(let s) = (item as? Box)?.node { return s.title != nil }
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        if case .page = (item as? Box)?.node { return true }
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        if case .section = (item as? Box)?.node { return false }
        return true
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let box = item as? Box else { return nil }
        switch box.node {
        case .section(let s):
            let cell = outlineView.makeView(withIdentifier: .init("header"), owner: self) as? NSTableCellView ?? makeCell("header", image: false)
            cell.textField?.stringValue = s.title ?? ""
            return cell
        case .page(let p):
            let cell = outlineView.makeView(withIdentifier: .init("page"), owner: self) as? NSTableCellView ?? makeCell("page", image: true)
            cell.textField?.stringValue = p.title
            cell.imageView?.image = NSImage(systemSymbolName: p.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(Self.iconConfiguration(outlineView.effectiveRowSizeStyle))
            return cell
        }
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard let box = outline.item(atRow: outline.selectedRow) as? Box, case .page(let p) = box.node else { return }
        onSelect?(p)
    }

    /// One icon size for every row. Left alone, AppKit draws top-level sidebar
    /// symbols larger than nested ones. The size still follows the system's
    /// sidebar icon size (13 pt is what AppKit uses for Medium).
    private static func iconConfiguration(_ size: NSTableView.RowSizeStyle) -> NSImage.SymbolConfiguration {
        let points: CGFloat = switch size {
        case .small: 11
        case .large: 15
        default: 13
        }
        return NSImage.SymbolConfiguration(pointSize: points, weight: .regular, scale: .medium)
    }

    private func makeCell(_ id: String, image: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = .init(id)
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        if image {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(iv)
            cell.imageView = iv
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 20),
                text.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            ])
        } else {
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
        }
        NSLayoutConstraint.activate([
            text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}
