import AppKit
import BitKit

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
        let note = NSTextField(labelWithString: Trash.note)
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
            // Under the title bar, like the main window's lists: rows scroll into its soft edge.
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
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
            let days = Trash.daysLeft(trashedAt: item.trashedAt)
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
        // Trashed pages aren't in the live tree; the store's ancestors() reads them anyway.
        let path = PageTree.locationLabel(kind: item.summary.kind, ancestors: App.store.ancestors(of: item.id))
        let when = item.trashedAt.formatted(.relative(presentation: .named))
        cell.configure(CompletionItem(title: item.summary.displayTitle,
                                      subtitle: path.isEmpty ? "Trashed \(when)" : "\(path), trashed \(when)",
                                      symbol: item.summary.symbol, tint: item.summary.tint,
                                      action: .page(id: item.id, title: item.summary.displayTitle)))
        return cell
    }
}
