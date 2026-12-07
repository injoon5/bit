import AppKit
import BitKit

/// ⌘O Open Quickly: a Spotlight-style panel built from stock parts,
/// an `NSSearchField` and an `NSTableView`. Empty query = recently opened.
/// ↩ opens here, ⌘↩ in a new window, esc closes. `#` alone lists every tag
/// with its page count (picking one searches it); the last row saves
/// the query as a saved search (also ⌘S). That row is never selected
/// by default: ↩ saves only once you've clicked or arrowed onto it.
final class QuickOpenController: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let shared = QuickOpenController()

    private var panel: KeyPanel?
    private let field = NSSearchField()
    private let table = NSTableView()
    private enum Row {
        case page(SearchResult)
        case tag(TagCount)
        case save(String)
    }
    private var results: [Row] = []
    private weak var target: MainWindowController?
    private var tree = PageTree([])
    private let runner = PageSearch.Runner()

    /// Always centered over the window, a little above the middle, like
    /// Spotlight. The sidebar's search field is only a button for it.
    func show(for window: MainWindowController, query: String = "") {
        target = window
        tree = PageFeed.shared.tree
        let panel = self.panel ?? makePanel()
        self.panel = panel
        anchorTop = nil
        if let frame = window.window?.frame {
            anchorTop = NSPoint(x: frame.midX - Self.width / 2, y: frame.maxY - frame.height * 0.22)
        }
        field.stringValue = query
        search()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func close() {
        runner.cancel()
        panel?.orderOut(nil)
    }

    private static let width: CGFloat = 640
    private static let fieldHeight: CGFloat = 52

    /// Spotlight's shape on macOS 27: one glass slab, a large borderless query
    /// field, a hairline, then rows. Stock parts only: `NSGlassEffectView`,
    /// `NSSearchField` (borderless, extra-large), `NSTableView`.
    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.fieldHeight),
                             styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.onSave = { [weak self] in self?.saveSearch() }
        panel.isFloatingPanel = true
        // A `-BitShow quickopen` or `quicksave` check keeps it up while the app is in the background (screenshots).
        panel.hidesOnDeactivate = !["quickopen", "quicksave"].contains { LaunchOptions.current.show?.hasPrefix($0) == true }
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self

        let glass = TintedGlassView()
        glass.cornerRadius = Self.panelRadius
        let content = NSView()

        // Spotlight's query line: a magnifier and a large borderless search field (S-12): its
        // clear button, and Esc clears a query before it closes the panel. The magnifier is
        // our own, larger one, so the cell's is left out.
        field.placeholderString = "Open a page"
        field.allowsWritingTools = false
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.isBezeled = false
        (field.cell as? NSSearchFieldCell)?.searchButtonCell = nil
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(searchFieldAction(_:))
        field.delegate = self
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.translatesAutoresizingMaskIntoConstraints = false
        let magnifier = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        magnifier.symbolConfiguration = .init(pointSize: 20, weight: .regular)
        magnifier.contentTintColor = .secondaryLabelColor
        magnifier.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(magnifier)

        let column = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = CompletionCell.spotlightRowHeight
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected(_:))
        table.refusesFirstResponder = true
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(field)
        content.addSubview(separator)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            magnifier.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            magnifier.centerYAnchor.constraint(equalTo: content.topAnchor, constant: Self.fieldHeight / 2),
            field.centerYAnchor.constraint(equalTo: magnifier.centerYAnchor),
            field.leadingAnchor.constraint(equalTo: magnifier.trailingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            separator.topAnchor.constraint(equalTo: content.topAnchor, constant: Self.fieldHeight),
            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: Self.listInset),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.listInset),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.listInset),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.listInset),
        ])
        glass.contentView = content
        // Clip the window itself to the glass shape: otherwise the borderless
        // panel's square backing shows as gray corners around the slab.
        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = glass.cornerRadius
        root.layer?.cornerCurve = .continuous
        root.layer?.masksToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: root.topAnchor),
            glass.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: root.trailingAnchor),
        ])
        panel.contentView = root
        return panel
    }

    private static let listInset: CGFloat = 8
    private static let panelRadius: CGFloat = 24
    /// Concentric with the panel: the selection's corners follow the slab's (your note).
    private static let rowRadius: CGFloat = panelRadius - listInset
    private let scroll = NSScrollView()
    private let separator = NSBox()

    // MARK: - Search

    private func search() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        // `#` or `#pre`: the tags (with their page counts) it starts, until one is typed whole.
        var tags: [TagCount] = []
        if q.hasPrefix("#"), !q.contains(" ") {
            let prefix = String(q.dropFirst()).lowercased()
            let all = App.store.allTags()
            if !all.contains(where: { $0.id == prefix }) { tags = all.filter { prefix.isEmpty || $0.id.hasPrefix(prefix) } }
        }
        guard q != "#" else {
            runner.cancel()
            show(tags: tags, pages: [], query: q, keepSelection: false)
            searchCompleted?()
            return
        }
        // Empty: recently opened, then the newest day and the pinned pages. Title
        // matches show at once, the full-text hits when the store's search returns.
        var first = true
        runner.run(q, tree: tree, whenEmpty: { [tree] in
            let recents = RecentPages.ids.compactMap { tree.all[$0] }
            let fill = tree.journal.prefix(1) + tree.pinned
            var seen = Set<String>()
            return Array((recents + fill).filter { seen.insert($0.id).inserted }.prefix(20))
        }) { [weak self] pages, complete in
            self?.show(tags: tags, pages: pages, query: q, keepSelection: !first)
            first = false
            if complete { self?.searchCompleted?() }
        }
    }

    /// Bench hook: called when a query's full results are shown.
    var searchCompleted: (() -> Void)?

    /// The rows for `query`. The full-text hits arriving after the title
    /// matches keep the row you moved to. The first page or tag is selected,
    /// never Save Search: with no match yet nothing is, and ↩ does nothing.
    private func show(tags: [TagCount], pages: [SearchResult], query q: String, keepSelection: Bool) {
        let selected = keepSelection && results.indices.contains(table.selectedRow) ? Self.key(results[table.selectedRow]) : nil
        results = tags.map(Row.tag) + pages.map(Row.page)
        let first: Int? = results.isEmpty ? nil : 0
        if !q.isEmpty, q != "#" { results.append(.save(q)) }
        table.reloadData()
        if let row = selected.flatMap({ key in results.firstIndex { Self.key($0) == key } }) ?? first {
            table.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        fitToResults()
    }

    private static func key(_ row: Row) -> String {
        switch row {
        case .page(let r): "p:" + r.id
        case .tag(let t): "t:" + t.id
        case .save: "s"
        }
    }

    /// The panel grows with its results (up to 8 rows), keeping its top edge.
    private var anchorTop: NSPoint?

    private func fitToResults() {
        guard let panel else { return }
        let rows = min(results.count, 8)
        let list = rows > 0 ? CGFloat(rows) * (table.rowHeight + table.intercellSpacing.height) + 2 * Self.listInset + 1 : 0
        separator.isHidden = rows == 0
        scroll.isHidden = rows == 0
        let height = Self.fieldHeight + list
        var frame = panel.frame
        if let top = anchorTop {
            frame.origin = NSPoint(x: top.x, y: top.y - height)
        } else {
            frame.origin.y += frame.height - height
        }
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    func controlTextDidChange(_ obj: Notification) { search() }

    /// The clear button empties the field without a text change: show the recents.
    @objc private func searchFieldAction(_ sender: NSSearchField) {
        if sender.stringValue.isEmpty { search() }
    }

    /// Benchmarks: the field's text, then what a keystroke in it does.
    func setQueryForBench(_ q: String) {
        field.stringValue = q
        search()
    }

    /// Checks: a key the field's editor handles (↩ ↑ ↓), as `doCommandBy` gets it.
    func sendCommandForCheck(_ selector: Selector) {
        _ = control(field, textView: field.currentEditor() as? NSTextView ?? NSTextView(), doCommandBy: selector)
    }

    /// Checks: the selected row (`page:`, `tag:`, `save`, or `none`) and the row count.
    var selectionForCheck: String {
        guard results.indices.contains(table.selectedRow) else { return "none of \(results.count)" }
        let row = switch results[table.selectedRow] {
        case .page(let r): "page:" + r.summary.displayTitle
        case .tag(let t): "tag:" + t.tag
        case .save: "save"
        }
        return "\(row) of \(results.count)"
    }

    var isShownForCheck: Bool { panel?.isVisible == true }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        // ↑ ↓ wrap around, like Spotlight (your note).
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !results.isEmpty else { return true }
            let down = selector == #selector(NSResponder.moveDown(_:))
            // From no selection, ↓ goes to the first row and ↑ to the last.
            let row = table.selectedRow < 0 ? (down ? 0 : results.count - 1) : (table.selectedRow + (down ? 1 : -1) + results.count) % results.count
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            open(newWindow: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue.isEmpty {
                close()
            } else {
                field.stringValue = ""
                search()
            }
            return true
        default:
            return false
        }
    }

    @objc private func openSelected(_ sender: Any?) { open(newWindow: false) }

    /// Save Search (⌘S, or its row): the query becomes a saved search in the sidebar.
    private func saveSearch() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q != "#" else { NSSound.beep(); return }
        close()
        let wc = target ?? AppDelegate.shared.newWindow(nil)
        wc.saveSearch(q)
    }

    private func open(newWindow: Bool) {
        guard results.indices.contains(table.selectedRow) else { NSSound.beep(); return }
        let id: String
        switch results[table.selectedRow] {
        case .tag(let t):
            // A tag: search for it (its pages, inline or in a Tags property).
            field.stringValue = "#" + t.tag
            field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            search()
            return
        case .save: saveSearch(); return
        case .page(let r): id = r.id
        }
        close()
        if newWindow || target == nil {
            AppDelegate.shared.newWindow(.page(id))
        } else {
            target?.open(id)
            target?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: .init("spot"), owner: self) as? CompletionCell ?? CompletionCell(style: .spotlight)
        cell.identifier = .init("spot")
        let r: SearchResult
        switch results[row] {
        case .tag(let t):
            cell.configure(CompletionItem(title: "#" + t.tag, subtitle: t.count == 1 ? "1 page" : "\(t.count) pages", symbol: "number",
                                          tint: nil, action: .create(title: t.tag)))
            return cell
        case .save(let q):
            cell.configure(CompletionItem(title: "Save Search", subtitle: "“\(q)” in the sidebar’s Searches", symbol: "magnifyingglass.circle",
                                          tint: nil, action: .create(title: q)))
            return cell
        case .page(let result): r = result
        }
        let path = r.summary.kind == .search ? "Saved Search" : tree.locationLabel(of: r.summary)
        let subtitle = r.snippet.isEmpty ? path : (path.isEmpty ? r.snippet : "\(path) — \(r.snippet)")
        cell.configure(CompletionItem(title: r.summary.displayTitle, subtitle: subtitle, symbol: r.summary.symbol,
                                      tint: r.summary.tint, action: .page(id: r.id, title: r.summary.displayTitle)))
        return cell
    }

    /// Reused, not made again on every keystroke's reload (S-14).
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        if let v = tableView.makeView(withIdentifier: Self.rowId, owner: self) as? HighlightRowView { return v }
        let v = HighlightRowView(radius: Self.rowRadius)
        v.identifier = Self.rowId
        return v
    }
    private static let rowId = NSUserInterfaceItemIdentifier("spot-row")
}

/// A borderless panel that can take key focus (for the search field); ⌘S saves the search.
final class KeyPanel: NSPanel {
    var onSave: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods == .command, event.charactersIgnoringModifiers == "s", let onSave { onSave(); return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// The slab's glass with a light tint that keeps rows legible over busy text (Spotlight's slab
/// is denser than clear glass). The tint is resolved again when the appearance changes (S-13).
final class TintedGlassView: NSGlassEffectView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        updateTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTint()
    }

    private func updateTint() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            tintColor = NSColor.windowBackgroundColor.usingColorSpace(.sRGB)?.withAlphaComponent(0.55)
        }
    }
}
