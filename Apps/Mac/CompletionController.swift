import AppKit
import BitKit
import BitTextKit

/// `[[` and `@` completion on the Mac (PLAN §8, §16.3): a borderless child
/// panel holding a stock `NSTableView`, positioned under the trigger. The text
/// view keeps focus (so the Korean IME keeps working); ↑ ↓ ↩ ⇥ esc reach this
/// controller through `doCommand(by:)`.
final class CompletionController: NSObject, BitTextViewCompletionDelegate, NSTableViewDataSource, NSTableViewDelegate {

    private weak var textView: BitTextView?
    /// The owner's page (an editor's, a journal day's): left out of `[[`, and where "Create" puts a page.
    private let context: () -> Completion.Context
    private var panel: NSPanel?
    private let table = NSTableView()
    private var items: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    private var accepting = false

    init(textView: BitTextView, context: @escaping () -> Completion.Context) {
        self.textView = textView
        self.context = context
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
        // `[[Page#` / `[[#` (M7-1): this page's headings come from the text as it is now.
        let headings: [PageHeading]? = if case .link(_, let q) = trigger, q.contains("#") { textView.headings } else { nil }
        items = Completion.items(for: trigger, excluding: context().pageId, currentHeadings: headings)
        guard !items.isEmpty else { close(); return }
        table.reloadData()
        show(in: textView)
        table.selectRowIndexes([0], byExtendingSelection: false)
        table.scrollRowToVisible(0)
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !items.isEmpty, panel?.isVisible == true || command == .cancel else { return false }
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
        guard !items.isEmpty else { return }
        let row = (table.selectedRow + delta + items.count) % items.count   // wraps around
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func accept(row: Int) {
        guard let trigger, let textView, items.indices.contains(row) else { return }
        close()
        let followUp = Completion.accept(items[row], trigger: trigger, in: textView, context: context()) { [weak self] busy in
            self?.accepting = busy
        }
        switch followUp {
        case .pickImage: pickAttachments(for: textView)
        case .pickCollection: pickCollection(for: textView)
        case nil: break
        }
    }

    /// Insert ▸ Image or PDF… / Collection View…: the same pickers as the slash commands.
    func pick(_ command: SlashCommand) {
        guard let textView else { return }
        switch command {
        case .image: pickAttachments(for: textView)
        case .collection: pickCollection(for: textView)
        default: break
        }
    }

    /// /collection: a stock menu of collections at the caret; the choice
    /// becomes a ` ```bit-view ``` ` block on its own lines (M4).
    private func pickCollection(for textView: BitTextView) {
        let choices = Completion.collectionChoices()
        let menu = NSMenu()
        if choices.isEmpty {
            let none = NSMenuItem(title: "No collections yet (File ▸ New Collection)", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for choice in choices {
            let item = MenuClosure.item(choice.title) { [weak textView] in
                textView?.insertAttachmentLines([choice.markdown])
            }
            item.image = NSImage(systemSymbolName: choice.kind.symbol, accessibilityDescription: nil)
            if choice.kind != .table { item.indentationLevel = 1 }
            menu.addItem(item)
        }
        let caret = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
        guard let window = textView.window else { return }
        let p = textView.convert(window.convertPoint(fromScreen: CGPoint(x: caret.minX, y: caret.minY)), from: nil)
        menu.popUp(positioning: nil, at: p, in: textView)
    }

    /// /image: an open panel for images and PDFs; each becomes a line.
    private func pickAttachments(for textView: BitTextView) {
        guard let window = textView.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in
                textView.insertAttachmentLines(await AttachmentServices.lines(forFiles: urls))
            }
        }
    }

    // MARK: - Panel

    /// Sized to its rows like a menu: single-line rows, as wide as the widest
    /// title + path (within limits). Placement rules (M2-3):
    /// - never over the typed trigger: the panel sits 4 pt under the trigger's
    ///   own segment rect (TextKit 2), or above it when there isn't room below;
    /// - "room" is the part of the text that is actually visible (the scroll
    ///   view minus the toolbar band), clipped to the screen; if neither side
    ///   fits all rows, it takes the larger side and shows fewer rows;
    /// - it stays inside that area horizontally;
    /// - it follows scrolling, window moves and resizes, and hides while the
    ///   trigger is scrolled out of view.
    private func show(in textView: BitTextView) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        observe(textView)
        guard let trigger, let frame = placement(for: trigger.range, in: textView) else {
            panel.orderOut(nil)
            return
        }
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
        if panel.parent == nil { textView.window?.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
        // The edit that opened the panel may still move the line (layout, the
        // caret-visibility scroll): place it again once that has happened.
        DispatchQueue.main.async { [weak self] in self?.reposition() }
    }

    private func placement(for range: Range<Int>, in textView: BitTextView) -> NSRect? {
        guard let window = textView.window, let scroll = textView.enclosingScrollView,
              let local = textView.rect(for: NSRange(location: range.lowerBound, length: range.count)) else { return nil }
        let anchor = window.convertToScreen(textView.convert(local, to: nil))
        // The visible text: the clip view minus the content insets (toolbar band), on screen.
        let clip = scroll.contentView
        var visible = clip.convert(clip.bounds, to: nil)
        visible.origin.y += scroll.contentInsets.bottom
        visible.size.height -= scroll.contentInsets.top + scroll.contentInsets.bottom
        var area = window.convertToScreen(visible)
        if let screen = window.screen?.visibleFrame { area = area.intersection(screen) }
        // The trigger itself must be on screen.
        guard area.intersects(anchor) else { return nil }

        let gap: CGFloat = 4
        let rowHeight = CompletionCell.menuRowHeight
        let below = anchor.minY - gap - area.minY
        let above = area.maxY - (anchor.maxY + gap)
        let wanted = CGFloat(min(items.count, 10)) * rowHeight + 2 * Self.inset
        let downward = below >= wanted || below >= above
        let room = max(rowHeight + 2 * Self.inset, downward ? below : above)
        let rows = max(1, min(min(items.count, 10), Int((room - 2 * Self.inset) / rowHeight)))
        let height = CGFloat(rows) * rowHeight + 2 * Self.inset
        let widest = items.prefix(20).map { CompletionCell.menuWidth(for: $0) }.max() ?? 240
        let width = min(420, max(240, widest + 2 * Self.inset + 20), area.width)
        // Titles line up with the trigger's first character.
        var x = anchor.minX - Self.inset - CompletionCell.menuTextOffset
        x = min(max(x, area.minX), area.maxX - width)
        let y = downward ? anchor.minY - gap - height : anchor.maxY + gap
        return NSRect(x: x, y: y, width: width, height: height)
    }

    private var observedTextView: BitTextView?
    private var observers: [NSObjectProtocol] = []

    /// Scrolling, moving or resizing the window re-places (or hides) the panel.
    private func observe(_ textView: BitTextView) {
        guard observedTextView !== textView else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        observedTextView = textView
        let center = NotificationCenter.default
        let reposition: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
        if let clip = textView.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main, using: reposition))
        }
        // The text view grows inside its container document view as lines are
        // added, which moves the text on screen without scrolling.
        for view in [textView, textView.superview].compactMap({ $0 }) {
            view.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main, using: reposition))
        }
        if let window = textView.window {
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main, using: reposition))
            }
            observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.close()
                    self?.textView?.closeCompletion()
                }
            })
        }
    }

    private func reposition() {
        guard let panel, panel.parent != nil, let trigger, let textView else { return }
        if let frame = placement(for: trigger.range, in: textView) {
            panel.setFrame(frame, display: true)
            if !panel.isVisible { panel.orderFront(nil) }
        } else {
            panel.orderOut(nil)
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    private static let inset: CGFloat = 5
    private static let radius: CGFloat = 12

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.becomesKeyOnlyIfNeeded = true

        // The stock menu material and corner radius, so it reads as a menu.
        let effect = MenuMaterialView()
        effect.material = .menu
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = Self.radius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.updateBorder()

        let column = NSTableColumn(identifier: .init("c"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = CompletionCell.menuRowHeight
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
            scroll.topAnchor.constraint(equalTo: effect.topAnchor, constant: Self.inset),
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -Self.inset),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: Self.inset),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -Self.inset),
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
        let cell = tableView.makeView(withIdentifier: .init("menu"), owner: self) as? CompletionCell ?? CompletionCell(style: .menu)
        cell.identifier = .init("menu")
        cell.configure(items[row])
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { HighlightRowView(radius: Self.radius - Self.inset) }   // concentric with the panel
}

/// The menu material with a hairline border that follows light and dark
/// (a `cgColor` is a fixed color, taken in the appearance current at the time).
private final class MenuMaterialView: NSVisualEffectView {
    func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance { self.layer?.borderColor = NSColor.separatorColor.cgColor }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }
}
