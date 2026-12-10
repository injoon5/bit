import AppKit
import BitKit
import BitTextKit

/// The journal stream: every day with a note in one scroll,
/// newest first, each day editable right where it is. A stock view-based
/// table: only the days on screen have a live text view (cells are reused),
/// each with its own page session, so a year of days scrolls like a short list.
final class JournalViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    var onOpenPage: ((String) -> Void)?
    var onOpenDate: ((String) -> Void)?
    var onOpenInNewWindow: ((String) -> Void)?

    private let scrollView = NSScrollView()
    private let table = JournalTableView()
    /// The table's rows are the stream's items, one for one: days and gap markers.
    private var stream = JournalStream(days: [], today: "", opened: [])
    private var rows: [JournalStream.Item] { stream.items }
    private var all: [JournalDay] = []
    private var byIso: [String: JournalDay] = [:]
    private var observation: StoreObservation?
    private var todayNote = TodayNote()
    /// Measured heights by row key; estimates until a day has been on screen.
    private var heights: [String: CGFloat] = [:]
    private var estimates: [String: CGFloat] = [:]
    private var scrolledToToday = false
    /// Days opened here this session: they stay even while still blank.
    private var opened: Set<String> = []
    /// A day to scroll to and focus once it shows up.
    private var pendingFocus: String?

    override func loadView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        let column = NSTableColumn(identifier: .init("day"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        table.gridStyleMask = []
        table.usesAutomaticRowHeights = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        scrollView.documentView = table
        view = scrollView
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.widthChanged() }
        }
        scrollView.contentView.postsFrameChangedNotifications = true
    }

    /// Starts following the store.
    func start() {
        _ = view
        guard observation == nil else { return }
        observation = App.store.observeJournal { [weak self] all in self?.update(all) }
    }

    func stop() {
        observation?.cancel()
        observation = nil
        todayNote.reset()
        for row in 0..<table.numberOfRows { (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? JournalDayCell)?.unbind() }
    }

    func saveNow() {
        for row in 0..<table.numberOfRows { (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? JournalDayCell)?.session?.save() }
    }

    /// The journal benchmark's one look inside: the stream's scroll view, the
    /// rows in the table and the days among them.
    var benchState: (scrollView: NSScrollView, rows: Int, days: Int) {
        (scrollView, table.numberOfRows, rows.filter { if case .day = $0 { true } else { false } }.count)
    }

    /// Opens a day in the stream (Go to Date, a gap marker): it shows in place,
    /// scrolls into view and takes the caret. A day with no note yet shows
    /// unsaved; typing in it makes it (`Store.dailyDraft`).
    func reveal(_ iso: String) {
        start()
        opened.insert(iso)
        pendingFocus = iso
        rebuild()
    }

    private func update(_ all: [JournalDay]) {
        self.all = all
        todayNote.ensure()
        rebuild()
    }

    private func rebuild() {
        let today = DailyNotes.today()
        let before = (stream, byIso)
        stream = JournalStream(days: all, today: today, opened: opened)
        byIso = Dictionary(all.map { ($0.iso, $0) }, uniquingKeysWith: { a, _ in a })
        // A new list, or a shown day whose note changed (made, filled, emptied).
        let changed = stream != before.0 || rows.contains { item in
            if case .day(let iso) = item { byIso[iso] != before.1[iso] } else { false }
        }
        if changed {
            estimate()
            // Keep what's on screen in place across a reload.
            let anchor = topVisibleRow()
            table.reloadData()
            if let anchor { scroll(toKey: anchor.key, offset: anchor.offset) }
        }
        if !scrolledToToday, stream.items.contains(.day(today)) {
            scrolledToToday = true
            scroll(toKey: today, offset: 0)
            focus(today)
        }
        if let iso = pendingFocus, rows.contains(.day(iso)) {
            pendingFocus = nil
            scroll(toKey: iso, offset: -24)
            focus(iso)
        }
    }

    /// Height guesses from line counts and lengths (one query, no parsing).
    private func estimate() {
        let width = table.bounds.width > 0 ? table.bounds.width : 700
        let column = min(EditorTheme.mac.width.columnWidth, max(200, width - 48))
        let perLine = max(30, column / 7.5)          // characters per wrapped line, roughly
        estimates = [:]
        for (iso, size) in App.store.journalSizes() {
            let (chars, lines) = size
            let wrapped = max(Double(lines), Double(chars) / perLine)
            estimates[iso] = JournalDayCell.chrome + 58 + CGFloat(wrapped) * 27
        }
    }

    private func widthChanged() {
        guard table.bounds.width > 0 else { return }
        // A new width rewraps every day: measured heights no longer hold.
        if let w = lastWidth, abs(w - table.bounds.width) < 1 { return }
        lastWidth = table.bounds.width
        heights = [:]
        estimate()
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<rows.count))
    }
    private var lastWidth: CGFloat?

    // MARK: - Data source

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if case .gap = rows[row] { return JournalGapCell.height }
        let key = Self.key(rows[row])
        return heights[key] ?? estimates[key] ?? 160
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        switch rows[row] {
        case .day(let iso):
            let cell = tableView.makeView(withIdentifier: JournalDayCell.id, owner: self) as? JournalDayCell ?? JournalDayCell()
            cell.owner = self
            cell.bind(byIso[iso] ?? JournalDay(iso: iso, pageId: nil, isBlank: true))
            cell.showsRule = row + 1 < rows.count && !stream.isFollowedByGap(row)
            return cell
        case .gap(let newer, let older):
            let cell = tableView.makeView(withIdentifier: JournalGapCell.id, owner: self) as? JournalGapCell ?? JournalGapCell()
            cell.configure(JournalStream.skipped(newer: newer, older: older)) { [weak self] iso in self?.reveal(iso) }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        // A day scrolled away: save and let its session go (the cell is reused).
        (rowView.view(atColumn: 0) as? JournalDayCell)?.unbind()
    }

    /// A day's text view changed height: the row follows, without animation.
    func cell(_ cell: JournalDayCell, measured height: CGFloat) {
        guard let iso = cell.day?.iso, let row = rows.firstIndex(of: .day(iso)) else { return }
        let h = height.rounded(.up)
        guard abs((heights[iso] ?? 0) - h) >= 1 else { return }
        heights[iso] = h
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0
            ctx.allowsImplicitAnimation = false
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        }
    }

    // MARK: - Scrolling

    private func topVisibleRow() -> (key: String, offset: CGFloat)? {
        let visible = scrollView.contentView.bounds
        let row = table.row(at: NSPoint(x: 1, y: visible.minY + 1))
        guard row >= 0, row < rows.count else { return nil }
        return (Self.key(rows[row]), visible.minY - table.rect(ofRow: row).minY)
    }

    /// A row's key for heights and scroll anchors: a day's ISO date, or its gap marker's.
    private static func key(_ item: JournalStream.Item) -> String {
        switch item {
        case .day(let iso): iso
        case .gap(let newer, _): "gap:" + newer
        }
    }

    func scroll(toKey key: String, offset: CGFloat) {
        guard let row = rows.firstIndex(where: { Self.key($0) == key }) else { return }
        let y = max(0, table.rect(ofRow: row).minY + offset)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    func focus(_ iso: String) {
        guard let row = rows.firstIndex(of: .day(iso)),
              let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? JournalDayCell else { return }
        cell.focusEnd()
    }

    func open(_ day: JournalDay) {
        if let id = day.pageId { onOpenPage?(id) } else { onOpenDate?(day.iso) }
    }

    func openInNewWindow(_ day: JournalDay) {
        if let id = day.pageId { onOpenInNewWindow?(id) }
    }
}

/// Days skipped between two written days: a hairline, a short label
/// ("3 days", or the day itself), a hairline. A click picks a day to write in.
final class JournalGapCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("journal-gap")
    static let height: CGFloat = 40
    private let button = NSButton()
    private let left = NSBox(), right = NSBox()
    private var days: [String] = []
    private var onPick: ((String) -> Void)?

    init() {
        super.init(frame: .zero)
        identifier = Self.id
        for b in [left, right] { b.boxType = .separator; addSubview(b) }
        button.isBordered = false
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.contentTintColor = .tertiaryLabelColor
        button.target = self
        button.action = #selector(pick)
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func configure(_ days: [String], onPick: @escaping (String) -> Void) {
        self.days = days
        self.onPick = onPick
        let title = DailyNotes.gapLabel(days)
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .foregroundColor: NSColor.tertiaryLabelColor, .font: button.font!,
        ])
        button.toolTip = days.count == 1 ? "Write on \(DailyNotes.title(for: days[0]))" : "Write on one of these days"
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // The column the days' text uses.
        let column = min(EditorTheme.mac.width.columnWidth, bounds.width - 48)
        let x = ((bounds.width - column) / 2).rounded()
        let size = button.fittingSize
        let bx = (bounds.width - size.width) / 2
        button.frame = NSRect(x: bx, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
        left.frame = NSRect(x: x, y: bounds.midY, width: max(0, bx - 12 - x), height: 1)
        right.frame = NSRect(x: bx + size.width + 12, y: bounds.midY, width: max(0, x + column - bx - size.width - 12), height: 1)
    }

    override func resetCursorRects() {
        addCursorRect(button.frame, cursor: .pointingHand)
    }

    /// A right-click on the marker: the same choices as a click (a hover-free route).
    override func menu(for event: NSEvent) -> NSMenu? { daysMenu() }

    @objc private func pick() {
        guard days.count > 1 else { if let d = days.first { onPick?(d) }; return }
        daysMenu().popUp(positioning: nil, at: NSPoint(x: button.frame.minX, y: button.frame.maxY + 4), in: self)
    }

    private func daysMenu() -> NSMenu {
        let menu = NSMenu()
        for iso in days.prefix(JournalStream.menuLimit) {
            let item = NSMenuItem(title: "Write on " + DailyNotes.title(for: iso), action: #selector(chose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = iso
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Go to Date…", action: #selector(MainWindowController.goToDate(_:)), keyEquivalent: ""))
        return menu
    }

    @objc private func chose(_ sender: NSMenuItem) {
        if let iso = sender.representedObject as? String { onPick?(iso) }
    }
}

/// The table never takes first responder itself: clicks go to the day's text.
final class JournalTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
}

/// One day: the note's own text (its title line is the date) in a live
/// editor, a hairline under it, and an Open button on hover.
final class JournalDayCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("journal-day")
    /// Space around the text inside a row.
    static let chrome: CGFloat = 2 * 18 + 1

    weak var owner: JournalViewController?
    private(set) var day: JournalDay?
    private(set) var session: PageSession?
    var showsRule = true { didSet { rule.isHidden = !showsRule } }
    /// Day headers at 22 pt (Title 1), as on the iPhone, not a page title's 32.
    static let theme: EditorTheme = {
        var t = EditorTheme.mac
        t.titleScale = 22 / t.bodySize
        return t
    }()
    let text = BitTextView(theme: JournalDayCell.theme)
    /// A day leaves itself out of `[[`; a page made from it goes to the top level (as on iPhone).
    private lazy var completion = CompletionController(textView: text) { [weak self] in
        Completion.Context(pageId: self?.session?.pageId, parentId: nil)
    }
    private let rule = NSBox()
    private let openButton = NSButton()
    private var tracking: NSTrackingArea?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 700, height: 200))
        identifier = Self.id
        text.textContainerInset = NSSize(width: EditorMetrics.textMargin, height: 18)
        text.ownsUndo = true
        text.minSize = .zero
        text.automaticFullLayout = true
        text.completionDelegate = completion
        addSubview(text)
        rule.boxType = .separator
        addSubview(rule)
        openButton.image = NSImage(systemSymbolName: "arrow.up.forward.square", accessibilityDescription: "Open Page")
        openButton.isBordered = false
        openButton.contentTintColor = .tertiaryLabelColor
        openButton.toolTip = "Open Page"
        openButton.target = self
        openButton.action = #selector(openDay)
        openButton.alphaValue = 0
        addSubview(openButton)
        text.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: text, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.textResized() }
        }
        text.callbacks.textChanged = { [weak self] in self?.session?.textChanged() }
        text.callbacks.openPage = { [weak self] id in self?.owner?.onOpenPage?(id) }
        text.callbacks.openDate = { [weak self] iso in self?.owner?.onOpenDate?(iso) }
        text.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        text.callbacks.openAttachment = { [weak self] _ in self?.openDay() }
        text.callbacks.pick = { [weak self] command in self?.completion.pick(command) }
        Completion.wire(text) { [weak self] in self?.session?.pageId }
        // Right-click: Open Page, besides the button that shows on hover.
        text.callbacks.contextItems = { [weak self] in
            guard let self, self.day?.pageId != nil else { return [] }
            let open = NSMenuItem(title: "Open Page", action: #selector(self.openDay), keyEquivalent: "")
            open.target = self
            let window = NSMenuItem(title: "Open in New Window", action: #selector(self.openDayInNewWindow), keyEquivalent: "")
            window.target = self
            return [open, window]
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func bind(_ day: JournalDay) {
        guard day != self.day || session == nil else { return }
        // A day with no note yet is unsaved until it's typed in: made, it keeps its session (and caret).
        let id = day.pageId ?? App.store.dailyDraft(day.iso).id
        if session?.pageId == id, self.day?.iso == day.iso {
            self.day = day
            return
        }
        unbind()
        self.day = day
        session = PageSession(pageId: id, textView: text, touchRecent: false)
        needsLayout = true
    }

    func unbind() {
        completion.close()
        session?.close()
        session = nil
    }

    func focusEnd() {
        window?.makeFirstResponder(text)
        text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        if text.frame.width != w || text.frame.minY != 0 {
            text.frame = NSRect(x: 0, y: 0, width: w, height: text.frame.height)
        }
        let x = text.textContainerOrigin.x
        let column = min(text.theme.width.columnWidth, w - 2 * x)
        rule.frame = NSRect(x: x, y: bounds.height - 1, width: max(0, column), height: 1)
        openButton.frame = NSRect(x: x + column - 22, y: text.textContainerInset.height + 3, width: 22, height: 22)   // on the 22 pt title line
    }

    override var isFlipped: Bool { true }

    private func textResized() {
        owner?.cell(self, measured: text.frame.height + 1)
    }

    // MARK: - Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { openButton.animator().alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { openButton.animator().alphaValue = 0 }

    @objc private func openDay() {
        session?.save()
        if let day { owner?.open(day) }
    }

    @objc private func openDayInNewWindow() {
        session?.save()
        if let day { owner?.openInNewWindow(day) }
    }
}
