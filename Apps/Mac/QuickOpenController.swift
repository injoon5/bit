import AppKit
import BitKit
import UniformTypeIdentifiers

/// ⌘O Open Quickly (PLAN §10): a Spotlight-style panel built from stock parts,
/// an `NSSearchField` and an `NSTableView`. Empty query = recently opened.
/// ↩ opens here, ⌘↩ in a new window, esc closes.
final class QuickOpenController: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let shared = QuickOpenController()

    private var panel: KeyPanel?
    private let field = NSTextField()
    private let table = NSTableView()
    private var results: [SearchResult] = []
    private weak var target: MainWindowController?
    private var tree = PageTree([])

    /// Always centered over the window, a little above the middle, like
    /// Spotlight. The sidebar's search field is only a button for it (M2-2).
    func show(for window: MainWindowController, query: String = "") {
        target = window
        tree = PageTree(App.store.summaries())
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

    func close() { panel?.orderOut(nil) }

    private static let width: CGFloat = 640
    private static let fieldHeight: CGFloat = 52

    /// Spotlight's shape on macOS 27: one glass slab, a large borderless query
    /// field, a hairline, then rows. Stock parts only: `NSGlassEffectView`,
    /// `NSSearchField` (borderless, extra-large), `NSTableView`.
    private func makePanel() -> KeyPanel {
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.fieldHeight),
                             styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.delegate = self

        let glass = NSGlassEffectView()
        glass.cornerRadius = Self.panelRadius
        // A light tint keeps rows legible over busy text (Spotlight's slab is denser than clear glass).
        glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.55)
        let content = NSView()

        // Spotlight's query line: a magnifier and a large borderless field.
        field.placeholderString = "Open a page"
        field.font = .systemFont(ofSize: 22)
        field.isBordered = false
        field.drawsBackground = false
        field.isBezeled = false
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

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        // ↑ ↓ wrap around, like Spotlight (your note).
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            guard !results.isEmpty else { return true }
            let delta = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let row = (table.selectedRow + delta + results.count) % results.count
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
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
        let cell = tableView.makeView(withIdentifier: .init("spot"), owner: self) as? CompletionCell ?? CompletionCell(style: .spotlight)
        cell.identifier = .init("spot")
        let r = results[row]
        let path = r.summary.kind == .daily ? "Journal" : tree.path(of: r.id)
        let subtitle = r.snippet.isEmpty ? path : (path.isEmpty ? r.snippet : "\(path) — \(r.snippet)")
        cell.configure(CompletionItem(title: r.summary.displayTitle, subtitle: subtitle, symbol: r.summary.symbol,
                                      tint: r.summary.tint, action: .page(id: r.id, title: r.summary.displayTitle)))
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HighlightRowView(radius: Self.rowRadius) }
}

/// A borderless panel that can take key focus (for the search field).
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// View ▸ Trash: pages trashed in the last 30 days (Q26), restore or delete.
/// Shaped like Notes' Recently Deleted and Finder lists on macOS 27: an inset
/// table without alternating rows (icon, title, where it was, days left), an
/// empty state, and a bottom bar with the 30-day note and the two actions,
/// enabled only with a selection. Double-click or ↩ restores.
final class TrashWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSMenuItemValidation {
    private let table = NSTableView()
    private var items: [TrashedPage] = []
    private var observation: StoreObservation?
    private let empty = NSTextField(labelWithString: "No Pages in the Trash")
    private let restoreButton = NSButton(title: "Restore", target: nil, action: nil)
    private let deleteButton = NSButton(title: "Delete Now…", target: nil, action: nil)

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 380),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Trash"
        window.minSize = NSSize(width: 420, height: 260)
        window.setFrameAutosaveName("BitTrash2")
        super.init(window: window)

        for (id, title, width) in [("title", "Name", 300.0), ("left", "Deletes In", 110.0)] {
            let c = NSTableColumn(identifier: .init(id))
            c.title = title
            c.width = width
            c.minWidth = 80
            table.addTableColumn(c)
        }
        table.style = .inset
        table.rowHeight = 36
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(restore(_:))
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let menu = NSMenu()
        menu.addItem(withTitle: "Restore", action: #selector(restore(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Delete Now…", action: #selector(deleteNow(_:)), keyEquivalent: "").target = self
        table.menu = menu
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        empty.font = .systemFont(ofSize: 15, weight: .medium)
        empty.textColor = .tertiaryLabelColor
        empty.translatesAutoresizingMaskIntoConstraints = false

        restoreButton.target = self
        restoreButton.action = #selector(restore(_:))
        restoreButton.keyEquivalent = "\r"
        deleteButton.target = self
        deleteButton.action = #selector(deleteNow(_:))
        let note = NSTextField(labelWithString: "Pages are deleted after 30 days.")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let bar = NSStackView(views: [note, NSView(), deleteButton, restoreButton])
        bar.alignment = .centerY
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 20)
        bar.translatesAutoresizingMaskIntoConstraints = false
        let line = NSBox()
        line.boxType = .separator
        line.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        for v in [scroll, empty, line, bar] { content.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: line.topAnchor),
            empty.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            line.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bar.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 52),
        ])
        window.contentView = content
        window.center()

        observation = App.store.observeTrash { [weak self] items in
            guard let self else { return }
            self.items = items
            self.table.reloadData()
            self.empty.isHidden = !items.isEmpty
            self.updateButtons()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var selected: [TrashedPage] {
        let rows = table.clickedRow >= 0 && !table.selectedRowIndexes.contains(table.clickedRow)
            ? IndexSet(integer: table.clickedRow) : table.selectedRowIndexes
        return rows.compactMap { items.indices.contains($0) ? items[$0] : nil }
    }

    private func updateButtons() {
        let any = !table.selectedRowIndexes.isEmpty
        restoreButton.isEnabled = any
        deleteButton.isEnabled = any
    }

    func tableViewSelectionDidChange(_ notification: Notification) { updateButtons() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { !selected.isEmpty }

    @objc private func restore(_ sender: Any?) {
        let ids = selected.map(\.id)
        Task { for id in ids { try? await App.store.restore(id) } }
    }

    @objc private func deleteNow(_ sender: Any?) {
        let pages = selected
        guard !pages.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = pages.count == 1 ? "Delete “\(pages[0].summary.displayTitle)” now?" : "Delete \(pages.count) pages now?"
        alert.informativeText = "Subpages are deleted too. You can’t undo this action."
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
        if tableColumn?.identifier.rawValue == "left" {
            let days = max(0, 30 - (Calendar.current.dateComponents([.day], from: item.trashedAt, to: Date()).day ?? 0))
            let cell = NSTableCellView()
            let text = NSTextField(labelWithString: days == 1 ? "1 day" : "\(days) days")
            text.textColor = .secondaryLabelColor
            text.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(text)
            cell.textField = text
            NSLayoutConstraint.activate([
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }
        let cell = tableView.makeView(withIdentifier: .init("trash"), owner: self) as? CompletionCell ?? CompletionCell(style: .spotlight)
        cell.identifier = .init("trash")
        // Trashed pages aren't in the live tree; ancestors() reads them anyway.
        let path = item.summary.kind == .daily ? "Journal" : App.store.ancestors(of: item.id).map(\.displayTitle).joined(separator: " › ")
        let when = item.trashedAt.formatted(.relative(presentation: .named))
        cell.configure(CompletionItem(title: item.summary.displayTitle,
                                      subtitle: path.isEmpty ? "Trashed \(when)" : "\(path) · trashed \(when)",
                                      symbol: item.summary.symbol, tint: item.summary.tint,
                                      action: .page(id: item.id, title: item.summary.displayTitle)))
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
