import AppKit
import BitKit

/// A saved search's results: a place in the window like Tasks, with
/// back and forward and window restoration (its page id). A stock table,
/// Name, Location and the text around the match, kept current as pages
/// change. A click or Return opens the page, ⌘↩ in a new window.
final class SearchResultsViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {

    var onOpenPage: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?
    /// The search's name or query changed (the window's title shows them).
    var onChange: ((_ name: String, _ query: String) -> Void)?

    private(set) var searchId: String?
    private var query: String?
    private let scrollView = NSScrollView()
    private let table = TasksTableView()
    private let empty = NSTextField(labelWithString: "No Results")
    private let emptyDetail = NSTextField(labelWithString: "")
    private var results: [SearchResult] = []
    private var tree = PageTree([])
    private var pageObservation: StoreObservation?
    private var resultsObservation: StoreObservation?
    private var treeObservation: StoreObservation?

    override func loadView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        for (id, title, width) in [("title", "Name", 260.0), ("location", "Location", 200.0), ("snippet", "Text", 360.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = 80
            column.resizingMask = [.userResizingMask, .autoresizingMask]
            table.addTableColumn(column)
        }
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.rowHeight = 28
        table.backgroundColor = .clear
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        table.onReturn = { [weak self] newWindow in self?.openSelected(newWindow: newWindow) }
        table.onSpace = {}
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        table.setAccessibilityLabel("Search results")
        scrollView.documentView = table

        let root = NSView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)
        empty.font = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
        empty.textColor = .secondaryLabelColor
        emptyDetail.textColor = .tertiaryLabelColor
        let emptyStack = NSStackView(views: [empty, emptyDetail])
        emptyStack.orientation = .vertical
        emptyStack.spacing = 6
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            // Under the toolbar like the page, Tasks and the journal: rows scroll into the soft edge.
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyStack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -20),
        ])
        view = root
    }

    /// Shows a saved search; its results follow its query and the pages.
    func show(searchId id: String) {
        _ = view
        guard id != searchId else { return }
        stop()
        searchId = id
        treeObservation = App.store.observeSummaries { [weak self] in self?.tree = PageTree($0); self?.table.reloadData() }
        pageObservation = App.store.observePage(id) { [weak self] page in
            guard let self, let page, page.kind == .search else { return }
            let q = page.query ?? ""
            onChange?(page.displayTitle, q)
            guard q != query else { return }
            query = q
            emptyDetail.stringValue = q.isEmpty ? "This search has no query. Choose Edit Query… to add one." : "Nothing matches “\(q)”."
            resultsObservation = App.store.observeSearchResults(q) { [weak self] results in self?.apply(results) }
        }
    }

    func focus() {
        guard let window = view.window, !results.isEmpty else { return }
        window.makeFirstResponder(table)
        if table.selectedRow < 0 { table.selectRowIndexes([0], byExtendingSelection: false) }
    }

    func stop() {
        pageObservation = nil
        resultsObservation = nil
        treeObservation = nil
        searchId = nil
        query = nil
    }

    private func apply(_ new: [SearchResult]) {
        let selected = table.selectedRow >= 0 && table.selectedRow < results.count ? results[table.selectedRow].id : nil
        results = new
        table.reloadData()
        if let selected, let row = results.firstIndex(where: { $0.id == selected }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
        let isEmpty = results.isEmpty
        empty.isHidden = !isEmpty
        emptyDetail.isHidden = !isEmpty
        scrollView.isHidden = isEmpty
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < results.count, let id = tableColumn?.identifier.rawValue else { return nil }
        let r = results[row]
        let cell = tableView.makeView(withIdentifier: .init(id), owner: self) as? NSTableCellView ?? Self.makeCell(id, icon: id == "title")
        switch id {
        case "title":
            cell.textField?.stringValue = r.summary.displayTitle
            cell.textField?.textColor = r.summary.title.isEmpty ? .tertiaryLabelColor : .labelColor
            cell.imageView?.image = NSImage(systemSymbolName: r.summary.symbol, accessibilityDescription: nil)
            cell.imageView?.contentTintColor = r.summary.tint ?? .secondaryLabelColor
        case "location":
            cell.textField?.stringValue = tree.locationLabel(of: r.summary)
        default:
            cell.textField?.stringValue = r.snippet
        }
        return cell
    }

    private static func makeCell(_ id: String, icon: Bool) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = .init(id)
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        if id != "title" { text.textColor = .secondaryLabelColor }
        cell.addSubview(text)
        cell.textField = text
        var constraints = [text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                           text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2)]
        if icon {
            let iv = NSImageView()
            iv.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(iv)
            cell.imageView = iv
            constraints += [iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                            iv.widthAnchor.constraint(equalToConstant: 18), text.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6)]
        } else {
            constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
        }
        NSLayoutConstraint.activate(constraints)
        return cell
    }

    @objc private func clicked() {
        let row = table.clickedRow
        guard row >= 0, row < results.count else { return }
        onOpenPage?(results[row].id)
    }

    private func openSelected(newWindow: Bool) {
        let row = table.selectedRow
        guard row >= 0, row < results.count else { return }
        newWindow ? onOpenInNewWindow?(results[row].id) : onOpenPage?(results[row].id)
    }

    // MARK: - Context menu

    private var menuPage: String?
    /// The sidebar's page menu for a row's page (as the iPhone's rows have it), and its close.
    var pageMenuItems: ((String) -> [NSMenuItem])?
    var pageMenuClosed: (() -> Void)?

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow >= 0 ? table.clickedRow : table.selectedRow
        guard row >= 0, row < results.count else { menuPage = nil; return }
        menuPage = results[row].id
        menu.addItem(withTitle: "Open", action: #selector(menuOpen), keyEquivalent: "").target = self
        let items = pageMenuItems?(results[row].id) ?? []
        guard !items.isEmpty else {
            menu.addItem(withTitle: "Open in New Window", action: #selector(menuOpenInNewWindow), keyEquivalent: "").target = self
            return
        }
        for item in items { menu.addItem(item) }
    }

    func menuDidClose(_ menu: NSMenu) { pageMenuClosed?() }

    @objc private func menuOpen() { if let id = menuPage { onOpenPage?(id) } }
    @objc private func menuOpenInNewWindow() { if let id = menuPage { onOpenInNewWindow?(id) } }
}
