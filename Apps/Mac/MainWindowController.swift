import AppKit
import BitKit
import BitTextKit

/// One main window: stock split view with a `.sidebar` item and the editor.
/// Each window has its own page, history and focus mode; windows restore with
/// their page (M1, WWDC26 289).
final class MainWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSMenuItemValidation {

    static let pageKey = "page"

    let splitViewController = NSSplitViewController()
    let sidebar = SidebarViewController()
    let editor = EditorViewController()
    private(set) lazy var content = ContentController(editor: editor)
    private var sidebarItem: NSSplitViewItem!
    private(set) var pageId: String?
    private var back: [String] = []
    private var forward: [String] = []
    private var focusMode = false
    private weak var dayItem: NSToolbarItem?
    private weak var dateItem: NSToolbarItem?
    private weak var historyItem: NSToolbarItemGroup?
    private weak var settingsItem: NSToolbarItem?
    private(set) weak var searchAccessory: SidebarSearchController?

    init(pageId: String?) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        // Like Finder: the page runs under the toolbar, which matches it until you
        // scroll (then the system scroll edge effect takes over).
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "bit-main"
        window.isRestorable = true
        window.restorationClass = WindowRestorer.self
        window.identifier = NSUserInterfaceItemIdentifier("bit-main-\(UUID().uuidString)")
        super.init(window: window)
        window.delegate = self

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 340
        sidebarItem.allowsFullHeightLayout = true
        // Search sits at the top of the sidebar (a stock accessory, like System
        // Settings); clicking it opens the Open Quickly panel over it.
        let searchAccessory = SidebarSearchController()
        sidebarItem.addTopAlignedAccessoryViewController(searchAccessory)
        self.searchAccessory = searchAccessory
        let footer = SidebarFooterController(target: self)
        sidebarItem.addBottomAlignedAccessoryViewController(footer)
        sidebar.onCellGeometry = { [weak footer] icon, title in footer?.align(iconCenter: icon, titleLeft: title) }
        let editorItem = NSSplitViewItem(viewController: content)
        editorItem.minimumThickness = 420
        // The editor never slides under the sidebar (research §2, option A).
        editorItem.automaticallyAdjustsSafeAreaInsets = false
        // The progressive blur under the toolbar once text scrolls beneath it.
        editorItem.addTopAlignedAccessoryViewController(SoftEdgeAccessory())

        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(editorItem)
        splitViewController.splitView.autosaveName = "BitSplit"
        window.contentViewController = splitViewController
        window.setContentSize(NSSize(width: 1180, height: 820))
        if !window.setFrameUsingName("BitMainWindow") { window.center() }
        window.setFrameAutosaveName(AppDelegate.shared.windows.isEmpty ? "BitMainWindow" : "")

        let toolbar = NSToolbar(identifier: "BitMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        sidebar.onOpen = { [weak self] id in self?.open(id) }
        sidebar.onOpenPlace = { [weak self] id in self?.open(id) }
        content.journal.onOpenPage = { [weak self] id in self?.open(id) }
        content.journal.onOpenDate = { [weak self] iso in self?.openDay(iso) }
        content.tasks.onOpenPage = { [weak self] id in self?.open(id) }
        sidebar.onOpenInNewWindow = { id in AppDelegate.shared.newWindow(pageId: id) }
        editor.onOpenPage = { [weak self] id in self?.open(id) }
        editor.onOpenDate = { [weak self] iso in self?.openDay(iso) }
        editor.onPageChanged = { [weak self] page in self?.pageChanged(page) }
        if let font = LaunchOptions.current.font { editor.setFont(font) }
        if let pageId { open(pageId, recordHistory: false) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Navigation

    /// Where the window is: a page id, or the journal / Tasks (`ContentController` ids).
    var location: String? {
        switch content.mode {
        case .page: pageId
        case .journal: ContentController.journalId
        case .tasks: ContentController.tasksId
        }
    }

    func open(_ id: String, recordHistory: Bool = true) {
        if id == ContentController.journalId || id == ContentController.tasksId {
            guard id != location else { return }
            if recordHistory, let current = location { back.append(current); forward.removeAll() }
            editor.close()
            pageId = nil
            content.show(id == ContentController.journalId ? .journal : .tasks)
            sidebar.reveal(id)
            window?.title = id == ContentController.journalId ? "Journal" : "Tasks"
            window?.subtitle = ""
            window?.invalidateRestorableState()
            updateToolbar()
            return
        }
        // A link can point at a page that doesn't exist (yet, or any more): stay put.
        guard id != location, App.store.page(id) != nil else { return }
        if recordHistory, let current = location {
            back.append(current)
            forward.removeAll()
        }
        content.show(.page)
        pageId = id
        editor.show(pageId: id)
        sidebar.reveal(id)
        window?.invalidateRestorableState()
        updateToolbar()
    }

    @objc func showJournal(_ sender: Any?) { open(ContentController.journalId) }

    /// Go ▸ Go to Date… (M5-8): a stock calendar; the day opens in the journal stream.
    @objc func goToDate(_ sender: Any?) {
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.dateValue = Date()
        var calendar = Calendar.current
        calendar.firstWeekday = JournalSettings.firstWeekday
        picker.calendar = calendar
        picker.target = self
        picker.action = #selector(datePicked(_:))
        picker.sizeToFit()
        let vc = NSViewController()
        let box = NSView(frame: NSRect(x: 0, y: 0, width: picker.frame.width + 24, height: picker.frame.height + 24))
        picker.frame.origin = NSPoint(x: 12, y: 12)
        box.addSubview(picker)
        vc.view = box
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = vc
        datePopover = popover
        if let button = dateItemButton() {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        } else if let view = window?.contentView {
            popover.show(relativeTo: NSRect(x: view.bounds.midX, y: view.bounds.maxY - 60, width: 1, height: 1), of: view, preferredEdge: .minY)
        }
    }
    private var datePopover: NSPopover?

    private func dateItemButton() -> NSView? {
        guard content.mode == .journal, let item = dateItem, !item.isHidden else { return nil }
        return item.view
    }

    @objc private func datePicked(_ sender: NSDatePicker) {
        datePopover?.close()
        let iso = DailyNotes.isoDate(sender.dateValue)
        open(ContentController.journalId)
        content.journal.reveal(iso)
    }
    @objc func showTasks(_ sender: Any?) { open(ContentController.tasksId) }

    func openDay(_ iso: String) {
        Task { @MainActor in
            guard let page = try? await App.store.dailyPage(iso) else { return }
            open(page.id)
        }
    }

    private func pageChanged(_ page: Page?) {
        guard let window else { return }
        guard let page else {
            window.title = "bit"
            window.subtitle = ""
            return
        }
        window.title = page.kind == .template ? "Daily Template" : page.displayTitle
        let path = App.store.ancestors(of: page.id).map(\.displayTitle).joined(separator: " › ")
        window.subtitle = page.kind == .daily ? "Journal" : path
        if page.trashedAt != nil { window.subtitle = "In the Trash" }
        updateToolbar()
    }

    private func updateToolbar() {
        let page = pageId.flatMap { App.store.summary($0) }
        dayItem?.isHidden = page?.kind != .daily
        dateItem?.isHidden = content.mode != .journal
        settingsItem?.isHidden = content.mode != .page
        historyItem?.subitems.first?.isEnabled = !back.isEmpty
        historyItem?.subitems.last?.isEnabled = !forward.isEmpty
        // Only there when there's somewhere to go.
        historyItem?.isHidden = back.isEmpty && forward.isEmpty
    }

    @objc func goBack(_ sender: Any?) {
        guard let previous = back.popLast() else { return }
        if let location { forward.append(location) }
        pageId = nil
        open(previous, recordHistory: false)
    }

    @objc func goForward(_ sender: Any?) {
        guard let next = forward.popLast() else { return }
        if let location { back.append(location) }
        pageId = nil
        open(next, recordHistory: false)
    }

    @objc func history(_ sender: NSToolbarItemGroup) {
        sender.selectedIndex == 0 ? goBack(sender) : goForward(sender)
    }

    @objc func goToday(_ sender: Any?) { openDay(DailyNotes.today()) }

    private var currentDay: String? { pageId.flatMap { App.store.summary($0)?.dailyDate } }

    @objc func previousDay(_ sender: Any?) { openDay(DailyNotes.adding(days: -1, to: currentDay ?? DailyNotes.today())) }
    @objc func nextDay(_ sender: Any?) { openDay(DailyNotes.adding(days: 1, to: currentDay ?? DailyNotes.today())) }

    @objc func dayNavigation(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 0: previousDay(sender)
        case 1: goToday(sender)
        default: nextDay(sender)
        }
    }

    // MARK: - Page actions

    @objc func newPage(_ sender: Any?) {
        Task { @MainActor in
            guard let page = try? await App.store.createPage() else { return }
            open(page.id)
            editor.focusTitle()
        }
    }

    @objc func newSubpage(_ sender: Any?) {
        let parent = sidebar.clickedPageId ?? pageId.flatMap { App.store.summary($0) }.flatMap { $0.kind == .note || $0.kind == .collection ? $0.id : nil }
        Task { @MainActor in
            guard let page = try? await App.store.createPage(parentId: parent) else { return }
            open(page.id)
            editor.focusTitle()
        }
    }

    /// A new collection (M4): a page whose children are its rows.
    @objc func newCollection(_ sender: Any?) {
        let parent = sidebar.clickedPageId ?? pageId.flatMap { App.store.summary($0) }.flatMap { $0.kind == .note ? $0.id : nil }
        Task { @MainActor in
            guard let page = try? await App.store.createCollection(title: "", parentId: parent) else { return }
            open(page.id)
            editor.focusTitle()
        }
    }

    @objc func openInNewWindow(_ sender: Any?) {
        AppDelegate.shared.newWindow(pageId: sidebar.clickedPageId ?? pageId)
    }

    override func newWindowForTab(_ sender: Any?) {
        let wc = AppDelegate.shared.newWindow(pageId: pageId, show: false)
        if let w = wc.window { window?.addTabbedWindow(w, ordered: .above); w.makeKeyAndOrderFront(nil) }
    }

    /// File ▸ Revert To ▸ <version>. The open text is saved first, so it is
    /// kept as a version too, and the restored text arrives through the
    /// normal merge path (M1-8), undoable in the editor.
    @objc func revertToRevision(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? NSNumber)?.int64Value else { return }
        Task { await editor.revert(to: id) }
    }

    @objc func trashPage(_ sender: Any?) {
        guard let id = sidebar.clickedPageId ?? pageId else { return }
        trash(id)
    }

    func trash(_ id: String) {
        guard let summary = App.store.summary(id), summary.kind != .template else { return }
        let wasOpen = id == pageId || App.store.ancestors(of: pageId ?? "").contains { $0.id == id }
        Task { @MainActor in
            try? await App.store.trash(id)
            if wasOpen {
                // Leave the trashed page: back in history, else today.
                if let previous = back.last(where: { App.store.page($0)?.trashedAt == nil }) {
                    pageId = nil
                    open(previous, recordHistory: false)
                } else {
                    goToday(nil)
                }
            }
        }
    }

    @objc func exportMarkdown(_ sender: Any?) {
        guard let id = sidebar.clickedPageId ?? pageId, let s = App.store.summary(id) else { return }
        MarkdownExportFlow.run(rootId: id, name: s.displayTitle, window: window)
    }

    @objc func toggleFocusMode(_ sender: Any?) {
        focusMode.toggle()
        // Focus mode is per window (PLAN §1): the sidebar and toolbar step back.
        if focusMode != sidebarItem.isCollapsed { splitViewController.toggleSidebar(nil) }
        window?.toolbar?.isVisible = !focusMode
        editor.setFocusMode(focusMode)
    }

    var isFocusMode: Bool { focusMode }
    var isSidebarVisible: Bool { !sidebarItem.isCollapsed }

    @objc func showPageSettings(_ sender: Any?) {
        guard let pageId else { return }
        editor.showSettings(pageId: pageId, from: window?.toolbar?.isVisible == true ? settingsItem : nil, window: self)
    }

    @objc func runBenchmarks(_ sender: Any?) {
        Task { await MacBench(window: self).run(["open", "scroll", "caret", "ime", "typing"]) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack(_:)): return !back.isEmpty
        case #selector(goForward(_:)): return !forward.isEmpty
        case #selector(toggleFocusMode(_:)): item.state = focusMode ? .on : .off; return true
        case #selector(previousDay(_:)), #selector(nextDay(_:)): return true
        case #selector(trashPage(_:)), #selector(exportMarkdown(_:)):
            return (sidebar.clickedPageId ?? pageId).flatMap { App.store.summary($0) }.map { $0.kind != .template } ?? false
        default: return true
        }
    }

    /// `-BitShow settings|icon|quickopen|completion|trash` for screenshots.
    func showForScreenshot(_ what: String) {
        switch what {
        case "settings": showPageSettings(nil)
        case "quickopen": QuickOpenController.shared.show(for: self, query: UserDefaults.standard.string(forKey: "BitQuery") ?? "")
        case "icon": if let pageId { sidebar.showIconPicker(for: pageId) }
        case "trash":
            // Scratch stores only (-BitSeed): put two sample pages in the Trash first.
            Task { @MainActor in
                for title in ["Typography", "Notes on AppKit"] {
                    if let s = App.store.summaries().first(where: { $0.title == title }) { try? await App.store.trash(s.id) }
                }
                AppDelegate.shared.showTrash(nil)
            }
        case "newpage":
            newPage(nil)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                var actual = NSRange()
                let r = editor.textView.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actual)
                benchLog("empty page caret rect \(r) font \(String(describing: editor.textView.typingAttributes[.font]))")
            }
        case "emptycaret":
            // M2-30 check: the caret on a blank line, and whether AppKit resets
            // the insertion indicator's frame later (blink, layout, typing).
            editor.placeCaret(after: UserDefaults.standard.string(forKey: "BitCaretAfter") ?? "when they don't.")
            Task { @MainActor in
                let tv = editor.textView
                @MainActor func log(_ label: String) {
                    func find(_ v: NSView) -> NSView? {
                        if v is NSTextInsertionIndicator { return v }
                        for s in v.subviews { if let f = find(s) { return f } }
                        return nil
                    }
                    let ind = tv.window?.contentView.flatMap(find)
                    benchLog("emptycaret \(label): key \(tv.window?.isKeyWindow ?? false) indicator \(ind.map { "\($0.frame) in \(type(of: $0.superview!)) (tv? \($0.superview === tv))" } ?? "none") sel \(tv.selectedRange().location) emptyH \(tv.engine.emptyLineCaretHeight(at: tv.selectedRange().location) ?? -1)")
                }
                // The blank line after the first paragraph.
                tv.moveRight(nil)
                for t in [100, 400, 900, 1500, 2500] {
                    try? await Task.sleep(for: .milliseconds(t == 100 ? 100 : 400))
                    log("\(t) ms")
                }
                tv.insertText("x", replacementRange: tv.selectedRange())
                try? await Task.sleep(for: .milliseconds(200)); log("after typing x")
                tv.deleteBackward(nil)
                try? await Task.sleep(for: .milliseconds(200)); log("after delete")
                try? await Task.sleep(for: .milliseconds(1500)); log("idle 1.5 s")
            }
        case "spelling":
            // M3-1 check: bit's Korean marks next to system spelling, and the right-click menu.
            editor.focusEnd()
            let tv = editor.textView
            tv.insertText("\n몇일 걸려요? 내일 할께요. 이건 할수있다. 선생님들께 드렸다. Teh typo.", replacementRange: tv.selectedRange())
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                benchLog("spelling stats \(KoreanCheckStats.shared.summary)")
                let text = tv.string as NSString
                for word in ["몇일", "할께요", "할수있"] {
                    let r = text.range(of: word)
                    guard let rect = tv.rect(for: NSRange(location: r.location + 1, length: 0)), let window = tv.window else {
                        benchLog("spelling: no rect for \(word) at \(r)"); continue
                    }
                    let p = tv.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                    let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    let titles = tv.menu(for: e)?.items.prefix(9).map { $0.isSeparatorItem ? "—" : "\($0.title)[\($0.action.map(NSStringFromSelector) ?? "-")]" } ?? []
                    benchLog("spelling menu at \(word): \(titles)")
                }
            }
        case "images":
            // M3 check: one image alone, then three as a gallery, then a PDF chip (files from -BitImages <dir>).
            Task { @MainActor in
                guard let dir = UserDefaults.standard.string(forKey: "BitImages"),
                      let files = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)
                        .filter({ ["png", "jpg", "pdf"].contains($0.pathExtension) }).sorted(by: { $0.path < $1.path }) else { return }
                var lines: [String] = []
                for f in Array(files.filter { $0.pathExtension != "pdf" }.prefix(4)) + files.filter({ $0.pathExtension == "pdf" }).prefix(1) {
                    let mime = f.pathExtension == "pdf" ? "application/pdf" : "image/\(f.pathExtension == "jpg" ? "jpeg" : "png")"
                    if let md = await AttachmentServices.store(try! Data(contentsOf: f), mime: mime, name: f.lastPathComponent) { lines.append(md) }
                }
                let tv = editor.textView
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "\n").location, length: 0))
                tv.insertAttachmentLines(Array(lines.prefix(1)))
                tv.insertText("\nA gallery of three:", replacementRange: tv.selectedRange())
                tv.insertAttachmentLines(Array(lines.dropFirst().prefix(3)))
                tv.insertText("\nAnd a PDF:", replacementRange: tv.selectedRange())
                tv.insertAttachmentLines(Array(lines.suffix(1)))
                window?.makeFirstResponder(nil)
            }
        case "print": editor.printPage(nil)
        case "export": editor.exportPDF(nil)
        case "tabletest":
            Task { @MainActor in await editor.textView.runTableSelfTest { benchLog($0) } }
        case "completion":
            editor.focusEnd()
            editor.textView.insertText(UserDefaults.standard.string(forKey: "BitQuery") ?? "\n[[wr", replacementRange: editor.textView.selectedRange())
        default: break
        }
    }

    // MARK: - Window delegate

    func window(_ window: NSWindow, willEncodeRestorableState state: NSCoder) {
        if let location { state.encode(location as NSString, forKey: Self.pageKey) }
    }

    func windowWillClose(_ notification: Notification) {
        content.show(.page)
        editor.close()
        AppDelegate.shared.windowClosed(self)
    }

    func windowDidResignKey(_ notification: Notification) {
        editor.saveNow()
        content.journal.saveNow()
    }

    // MARK: - Toolbar

    private static let settingsItemID = NSToolbarItem.Identifier("bit.settings")
    private static let historyItemID = NSToolbarItem.Identifier("bit.history")
    private static let dayItemID = NSToolbarItem.Identifier("bit.day")
    private static let dateItemID = NSToolbarItem.Identifier("bit.goToDate")
    private static let searchItemID = NSToolbarItem.Identifier("bit.search")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.historyItemID, .flexibleSpace, Self.dayItemID,
         Self.dateItemID, Self.settingsItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case Self.historyItemID:
            let group = NSToolbarItemGroup(itemIdentifier: id, images: [
                NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Back")!,
                NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Forward")!,
            ], selectionMode: .momentary, labels: ["Back", "Forward"], target: self, action: #selector(history(_:)))
            group.label = "Back/Forward"
            group.controlRepresentation = .expanded
            // Like Finder: navigation sits at the leading edge, before the title.
            group.isNavigational = true
            historyItem = group
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return group
        case Self.dayItemID:
            let control = NSSegmentedControl(labels: ["", "Today", ""], trackingMode: .momentary,
                                             target: self, action: #selector(dayNavigation(_:)))
            control.setImage(NSImage(systemSymbolName: "chevron.left", accessibilityDescription: "Previous Day"), forSegment: 0)
            control.setImage(NSImage(systemSymbolName: "chevron.right", accessibilityDescription: "Next Day"), forSegment: 2)
            let item = NSToolbarItem(itemIdentifier: id)
            item.view = control
            item.label = "Day"
            item.toolTip = "Previous day, today, next day"
            dayItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return item
        case Self.dateItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Go to Date"
            item.toolTip = "Go to a day in the journal"
            // A button of its own, so the calendar can hang from it.
            let button = NSButton(image: NSImage(systemSymbolName: "calendar", accessibilityDescription: "Go to Date")!,
                                  target: self, action: #selector(goToDate(_:)))
            button.bezelStyle = .toolbar
            item.view = button
            dateItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return item
        case Self.settingsItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Page"
            item.toolTip = "Font, width and focus for this page"
            item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Page settings")
            item.target = self
            item.action = #selector(showPageSettings(_:))
            settingsItem = item
            return item
        case Self.searchItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Open Quickly"
            item.toolTip = "Open Quickly (⌘O)"
            item.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Open Quickly")
            item.target = AppDelegate.shared
            item.action = #selector(AppDelegate.openQuickly(_:))
            return item
        default:
            return nil
        }
    }
}

/// The sidebar's bottom bar: "New Page", like the design (a stock split item
/// accessory). Lined up with the tree: the `+` is centered on the top-level
/// rows' icons and the label starts where their titles start.
final class SidebarFooterController: NSSplitViewItemAccessoryViewController {
    private let row: SidebarActionRow
    private var plusCenter: NSLayoutConstraint!
    private var labelLeading: NSLayoutConstraint!
    private var bottomInset: NSLayoutConstraint!
    private var topInset: NSLayoutConstraint!

    init(target: MainWindowController) {
        row = SidebarActionRow(title: "New Page", symbol: "plus", target: target, action: #selector(MainWindowController.newPage(_:)))
        super.init(nibName: nil, bundle: nil)
        let root = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(row)
        plusCenter = row.icon.centerXAnchor.constraint(equalTo: root.leadingAnchor, constant: 24)
        labelLeading = row.label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 44)
        // The + sits as far from the window's bottom edge, and from the top of
        // this bar, as from the window's left edge.
        bottomInset = row.icon.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        topInset = row.icon.topAnchor.constraint(equalTo: root.topAnchor, constant: 16)
        NSLayoutConstraint.activate([
            plusCenter, labelLeading, bottomInset, topInset,
            row.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -8),
            row.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor),
        ])
        view = root
        // Rows scrolling under the bar fade out instead of being cut off.
        preferredScrollEdgeEffectStyle = .soft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Positions from the outline, in window coordinates.
    func align(iconCenter: CGFloat, titleLeft: CGFloat) {
        guard view.window != nil else {
            DispatchQueue.main.async { [weak self] in
                if self?.view.window != nil { self?.align(iconCenter: iconCenter, titleLeft: titleLeft) }
            }
            return
        }
        let c = view.convert(NSPoint(x: iconCenter, y: 0), from: nil).x.rounded()
        let l = view.convert(NSPoint(x: titleLeft, y: 0), from: nil).x.rounded()
        if abs(plusCenter.constant - c) > 0.5 { plusCenter.constant = c }
        if abs(labelLeading.constant - l) > 0.5 { labelLeading.constant = l }
        // Window x of the glyph's left edge = its distance from the window's left edge.
        let glyphWidth = row.icon.image?.size.width ?? 12
        let inset = (iconCenter - glyphWidth / 2).rounded()
        // This view's bottom may sit above the window's bottom edge; measure from the window.
        let ownBottom = view.convert(NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), to: nil).y
        let constant = -(inset - ownBottom).rounded()
        if abs(bottomInset.constant - constant) > 0.5 { bottomInset.constant = constant }
        if abs(topInset.constant - inset) > 0.5 { topInset.constant = inset }
    }
}

/// A clickable row: a symbol and a title. The owner positions both.
final class SidebarActionRow: NSControl {
    let icon = NSImageView()
    let label: NSTextField

    init(title: String, symbol: String, target: AnyObject, action: Selector) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        self.target = target
        self.action = action
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = .secondaryLabelColor
        label.textColor = .secondaryLabelColor
        for v in [icon, label] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: icon.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        let hug = icon.leadingAnchor.constraint(equalTo: leadingAnchor)
        hug.priority = .defaultLow
        hug.isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.5
        guard let window, let next = window.nextEvent(matching: [.leftMouseUp]) else { alphaValue = 1; return }
        alphaValue = 1
        if bounds.contains(convert(next.locationInWindow, from: nil)) { sendAction(action, to: target) }
    }

    override func accessibilityPerformPress() -> Bool { sendAction(action, to: target) }
}

/// A zero-height top accessory on the editor pane that asks for the soft
/// scroll edge effect (a progressive blur under the toolbar). The page has no
/// fill of its own, so at rest the toolbar and page match, like Finder.
final class SoftEdgeAccessory: NSSplitViewItemAccessoryViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 0).isActive = true
        view = v
        preferredScrollEdgeEffectStyle = .soft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The search field at the top of the sidebar. It is a launcher: clicking it
/// (or ⌘O) opens the Open Quickly panel right over it, where typing happens.
final class SidebarSearchController: NSSplitViewItemAccessoryViewController {
    let field = LauncherSearchField()

    init() {
        super.init(nibName: nil, bundle: nil)
        field.placeholderString = "Search"
        field.translatesAutoresizingMaskIntoConstraints = false
        field.onActivate = { [weak self] in
            guard let self, let wc = self.view.window?.windowController as? MainWindowController else { return }
            QuickOpenController.shared.show(for: wc)
        }
        let root = NSView()
        root.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            field.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        view = root
        automaticallyAppliesContentInsets = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A stock search field that never takes focus itself: a click opens the panel.
final class LauncherSearchField: NSSearchField {
    var onActivate: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onActivate?() }
    override var acceptsFirstResponder: Bool { false }
    override func accessibilityPerformPress() -> Bool { onActivate?(); return true }
}
