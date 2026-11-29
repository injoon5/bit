import AppKit
import BitKit
import BitTextKit

/// `[[` and `@` completion on the Mac (PLAN §8, §16.3): a borderless child
/// panel holding a stock `NSTableView`, positioned under the trigger. The text
/// view keeps focus (so the Korean IME keeps working); ↑ ↓ ↩ ⇥ esc reach this
/// controller through `doCommand(by:)`.
final class CompletionController: NSObject, BitTextViewCompletionDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private weak var textView: BitTextView?
    private var panel: NSPanel?
    private let table = NSTableView()
    private var items: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    private var accepting = false

    init(textView: BitTextView) {
        self.textView = textView
        super.init()
    }

    func close() {
        trigger = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil) }
    }

    // MARK: - BitTextViewCompletionDelegate

    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?) {
        guard !accepting else { return }
        self.trigger = trigger
        guard let trigger else { close(); return }
        let current = (textView.window?.windowController as? MainWindowController)?.pageId
        items = Completion.items(for: trigger, excluding: current)
        guard !items.isEmpty else { close(); return }
        table.reloadData()
        show(at: trigger.range.lowerBound, in: textView)
        table.selectRowIndexes([0], byExtendingSelection: false)
        table.scrollRowToVisible(0)
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !items.isEmpty, panel?.isVisible == true else { return false }
        switch command {
        case .up: move(-1)
        case .down: move(1)
        case .accept: accept(row: table.selectedRow)
        case .cancel:
            close()
            textView.closeCompletion()
        }
        return true
    }

    private func move(_ delta: Int) {
        let row = max(0, min(items.count - 1, table.selectedRow + delta))
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func accept(row: Int) {
        guard let trigger, let textView, items.indices.contains(row) else { return }
        let item = items[row]
        let parent = (textView.window?.windowController as? MainWindowController)?.pageId
            .flatMap { App.store.summary($0) }.flatMap { $0.kind == .note ? $0.parentId : nil }
        close()
        textView.closeCompletion()
        accepting = true
        Task { @MainActor in
            defer { accepting = false }
            guard let insertion = await Completion.insertion(for: item, trigger: trigger, parentId: parent) else { return }
            // The trigger text must still be there (nothing typed meanwhile).
            let ns = textView.string as NSString
            guard trigger.range.upperBound <= ns.length else { return }
            let caret = trigger.range.lowerBound + (insertion as NSString).length
            textView.apply(TextEdit(range: trigger.range, replacement: insertion, selection: caret..<caret))
        }
    }

    // MARK: - Panel

    private func show(at location: Int, in textView: BitTextView) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        var actual = NSRange()
        let rect = textView.firstRect(forCharacterRange: NSRange(location: location, length: 0), actualRange: &actual)
        // Rows plus the inset table's own padding and the panel's margins.
        table.layoutSubtreeIfNeeded()
        let rows = min(items.count, 8)
        let tableHeight = rows > 0 ? table.rect(ofRow: rows - 1).maxY + (table.rect(ofRow: 0).minY) : 0
        let height = max(tableHeight, CGFloat(rows) * 38) + 14
        let width: CGFloat = 340
        var origin = NSPoint(x: rect.minX - 12, y: rect.minY - height - 4)
        if let screen = textView.window?.screen?.visibleFrame, origin.y < screen.minY {
            origin.y = rect.maxY + 4    // no room below: open above the line
        }
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
        if panel.parent == nil { textView.window?.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.becomesKeyOnlyIfNeeded = true

        let effect = NSVisualEffectView()
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true

        let column = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 38
        table.backgroundColor = .clear
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked(_:))
        table.refusesFirstResponder = true
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: effect.topAnchor, constant: 6),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -6),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
        ])
        panel.contentView = effect
        return panel
    }

    @objc private func clicked(_ sender: Any?) {
        accept(row: table.clickedRow)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: .init("row"), owner: self) as? CompletionCell ?? CompletionCell()
        cell.identifier = .init("row")
        cell.configure(items[row])
        return cell
    }
}

/// Two-label row: title, and the page's path (or the date) in secondary text.
final class CompletionCell: NSTableCellView {
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let icon = NSImageView()

    init() {
        super.init(frame: .zero)
        title.lineBreakMode = .byTruncatingTail
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = .secondaryLabelColor
        let text = NSStackView(views: [title, subtitle])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        let row = NSStackView(views: [icon, text])
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = title
        imageView = icon
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ item: CompletionItem) {
        title.stringValue = item.title
        subtitle.stringValue = item.subtitle
        subtitle.isHidden = item.subtitle.isEmpty
        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        icon.contentTintColor = item.tint ?? .secondaryLabelColor
    }
}
