import AppKit
import BitKit
import UniformTypeIdentifiers

/// ⌘O Open Quickly (PLAN §10): a Spotlight-style panel built from stock parts,
/// an `NSSearchField` and an `NSTableView`. Empty query = recently opened.
/// ↩ opens here, ⌘↩ in a new window, esc closes.
final class QuickOpenController: NSObject, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let shared = QuickOpenController()

    private var panel: KeyPanel?
    private let field = NSSearchField()
    private let table = NSTableView()
    private var results: [SearchResult] = []
    private weak var target: MainWindowController?
    private var tree = PageTree([])

    /// With an `anchor` (the sidebar's search field) the panel opens right over
    /// it, so the field seems to grow into the panel; otherwise it is centered.
    func show(for window: MainWindowController, query: String = "", anchor: NSView? = nil) {
        target = window
        tree = PageTree(App.store.summaries())
        let panel = self.panel ?? makePanel()
        self.panel = panel
        anchorTop = nil
        if let anchor, let anchorWindow = anchor.window {
            let rect = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            anchorTop = NSPoint(x: rect.minX - 14, y: rect.maxY + 14)
        } else if let frame = window.window?.frame {
            anchorTop = NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.18)
        }
        field.stringValue = query
        search()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func close() { panel?.orderOut(nil) }

    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
                             styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.delegate = self

        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true

        field.placeholderString = "Open a page"
        field.controlSize = .regular
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.focusRingType = .none
        field.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 44
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected(_:))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        effect.addSubview(field)
        effect.addSubview(separator)
        effect.addSubview(scroll)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: effect.topAnchor, constant: 14),
            field.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 14),
            field.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -14),
            separator.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            separator.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -6),
        ])
        panel.contentView = effect
        return panel
    }

    // MARK: - Search

    private func search() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            let recents = RecentPages.ids.compactMap { tree.all[$0] }
            let fill = tree.journal.prefix(1) + tree.pinned
            var seen = Set<String>()
            results = (recents + fill).filter { seen.insert($0.id).inserted }.prefix(20)
                .map { SearchResult(summary: $0, snippet: "", titleMatch: true) }
        } else {
            // Fuzzy title matches first (they also catch 초성 and partial words),
            // then full-text hits from FTS5.
            let fuzzy = tree.all.values.compactMap { s in FuzzyMatch.score(q, s.displayTitle).map { (s, $0) } }
                .sorted { $0.1 > $1.1 }.prefix(10).map { SearchResult(summary: $0.0, snippet: "", titleMatch: true) }
            var seen = Set(fuzzy.map(\.id))
            let text = App.store.search(q).filter { seen.insert($0.id).inserted }
            results = fuzzy + text
        }
        table.reloadData()
        if !results.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        fitToResults()
    }

    /// The panel grows with its results (up to 8 rows), keeping its top edge.
    private var anchorTop: NSPoint?

    private func fitToResults() {
        guard let panel else { return }
        table.layoutSubtreeIfNeeded()
        let rows = min(results.count, 8)
        let list = rows > 0 ? table.rect(ofRow: rows - 1).maxY + table.rect(ofRow: 0).minY : 0
        let height = 14 + field.fittingSize.height + 12 + 1 + 4 + list + (rows > 0 ? 8 : 0)
        var frame = panel.frame
        if let top = anchorTop {
            frame.origin = NSPoint(x: top.x, y: top.y - height)
        } else {
            frame.origin.y += frame.height - height
        }
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    func controlTextDidChange(_ obj: Notification) { search() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            table.selectRowIndexes([min(results.count - 1, table.selectedRow + 1)], byExtendingSelection: false)
            table.scrollRowToVisible(table.selectedRow)
            return true
        case #selector(NSResponder.moveUp(_:)):
            table.selectRowIndexes([max(0, table.selectedRow - 1)], byExtendingSelection: false)
            table.scrollRowToVisible(table.selectedRow)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            open(newWindow: NSApp.currentEvent?.modifierFlags.contains(.command) == true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
    }

    @objc private func openSelected(_ sender: Any?) { open(newWindow: false) }

    private func open(newWindow: Bool) {
        guard results.indices.contains(table.selectedRow) else { return }
        let id = results[table.selectedRow].id
        close()
        if newWindow || target == nil {
            AppDelegate.shared.newWindow(pageId: id)
        } else {
            target?.open(id)
            target?.window?.makeKeyAndOrderFront(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: .init("row"), owner: self) as? CompletionCell ?? CompletionCell()
        cell.identifier = .init("row")
        let r = results[row]
        let path = r.summary.kind == .daily ? "Journal" : tree.path(of: r.id)
        let subtitle = r.snippet.isEmpty ? path : (path.isEmpty ? r.snippet : "\(path) — \(r.snippet)")
        cell.configure(CompletionItem(title: r.summary.displayTitle, subtitle: subtitle, symbol: r.summary.symbol,
                                      tint: r.summary.tint, action: .page(id: r.id, title: r.summary.displayTitle)))
        return cell
    }
}

/// A borderless panel that can take key focus (for the search field).
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// View ▸ Trash: pages trashed in the last 30 days (Q26), restore or delete.
final class TrashWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private var items: [TrashedPage] = []
    private var observation: StoreObservation?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 360),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Trash"
        window.setFrameAutosaveName("BitTrash")
        super.init(window: window)

        for (id, title, width) in [("title", "Page", 260.0), ("date", "Trashed", 150.0)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            table.addTableColumn(c)
        }
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        let restore = NSButton(title: "Restore", target: self, action: #selector(restore(_:)))
        let delete = NSButton(title: "Delete Now…", target: self, action: #selector(deleteNow(_:)))
        let note = NSTextField(labelWithString: "Pages are deleted after 30 days.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let buttons = NSStackView(views: [note, NSView(), delete, restore])
        let stack = NSStackView(views: [scroll, buttons])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 12)
        buttons.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 0)
        window.contentView = stack
        window.center()

        observation = App.store.observeTrash { [weak self] items in
            self?.items = items
            self?.table.reloadData()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var selected: [TrashedPage] { table.selectedRowIndexes.compactMap { items.indices.contains($0) ? items[$0] : nil } }

    @objc private func restore(_ sender: Any?) {
        let ids = selected.map(\.id)
        Task { for id in ids { try? await App.store.restore(id) } }
    }

    @objc private func deleteNow(_ sender: Any?) {
        let pages = selected
        guard !pages.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = pages.count == 1 ? "Delete “\(pages[0].summary.displayTitle)” now?" : "Delete \(pages.count) pages now?"
        alert.informativeText = "Subpages are deleted too. This can't be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { for p in pages { try? await App.store.deleteForever(p.id) } }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = items[row]
        let cell = NSTableCellView()
        let text = NSTextField(labelWithString: tableColumn?.identifier.rawValue == "date"
            ? item.trashedAt.formatted(date: .abbreviated, time: .shortened) : item.summary.displayTitle)
        text.lineBreakMode = .byTruncatingTail
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }
}

/// File ▸ Export as Markdown… : a zip of `.md` files with front matter (§16.7).
enum MarkdownExportFlow {
    static func run(rootId: String?, name: String, window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(MarkdownExporter.fileName(name)).zip"
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let pages = App.store.pagesForExport()
                    let zip = try await Export.zip(pages: pages, rootId: rootId, name: MarkdownExporter.fileName(name))
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.moveItem(at: zip, to: url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch {
                    if let window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
                }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }
}
