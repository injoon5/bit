import AppKit
import BitKit
import BitTextKit

/// One main window: stock split view with a `.sidebar` item and the editor.
/// Each window has its own page, history and focus mode; windows restore with
/// their page (M1, WWDC26 289). View ▸ Split View (M7-5) puts two panes side
/// by side, each with its own page, history and Aa; the focused one drives
/// the toolbar, the title and the sidebar's selection.
final class MainWindowController: NSWindowController, NSToolbarDelegate, NSWindowDelegate, NSMenuItemValidation,
                                  NSToolbarItemValidation, NSSharingServicePickerToolbarItemDelegate {

    static let pageKey = "page"
    /// Window restoration with a split (M7-5): the second pane's place and which pane had the focus.
    static let splitPageKey = "splitPage"
    static let activePaneKey = "activePane"

    let splitViewController = NSSplitViewController()
    let sidebar = SidebarViewController()
    /// The panes, left to right: one, or two in a split (M7-5).
    private var panes: [ContentPane] = [ContentPane()]
    private var active = 0
    private let paneSplit = PaneSplitController()
    /// The focused pane's editor and content: what menus, the toolbar and the title act on.
    var editor: EditorViewController { panes[active].editor }
    var content: ContentController { panes[active].content }
    var isSplit: Bool { panes.count > 1 }
    private var sidebarItem: NSSplitViewItem!
    private var back: [Place] {
        get { panes[active].back }
        set { panes[active].back = newValue }
    }
    private var forward: [Place] {
        get { panes[active].forward }
        set { panes[active].forward = newValue }
    }
    private var focusMode = false
    private weak var dayItem: NSToolbarItem?
    private weak var dateItem: NSToolbarItem?
    private weak var historyItem: NSToolbarItemGroup?
    private weak var settingsItem: NSToolbarItem?
    private weak var shareItem: NSSharingServicePickerToolbarItem?

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        // Like Finder: the page runs under the toolbar, which matches it until you
        // scroll (then the system scroll edge effect takes over).
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        // The person's "Prefer tabs" setting decides (Finder, Notes); File ▸ Open in New Tab always tabs.
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "bit-main"
        window.isRestorable = true
        window.restorationClass = WindowRestorer.self
        window.identifier = NSUserInterfaceItemIdentifier("bit-main-\(UUID().uuidString)")
        // The sidebar's and the editor's least widths, so tiling and Stage Manager never squeeze the split.
        window.contentMinSize = NSSize(width: 640, height: 420)
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self

        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 340
        sidebarItem.allowsFullHeightLayout = true
        // Search sits at the top of the sidebar (a stock accessory, like System
        // Settings); clicking it opens the Open Quickly panel over it.
        sidebarItem.addTopAlignedAccessoryViewController(SidebarSearchController())
        let footer = SidebarFooterController(target: self)
        sidebarItem.addBottomAlignedAccessoryViewController(footer)
        sidebar.onCellGeometry = { [weak footer] icon, title in footer?.align(iconCenter: icon, titleLeft: title) }
        paneSplit.setPanes(panes.map(\.content))
        let editorItem = NSSplitViewItem(viewController: paneSplit)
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
        if let size = LaunchOptions.current.windowSize, AppDelegate.shared.windows.isEmpty {
            // A test launch at a set size (screenshots): the saved frame is neither read nor written.
            window.setContentSize(size)
            window.center()
        } else {
            if !window.setFrameUsingName("BitMainWindow") { window.center() }
            window.setFrameAutosaveName(AppDelegate.shared.windows.isEmpty ? "BitMainWindow" : "")
        }

        let toolbar = NSToolbar(identifier: "BitMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        // View ▸ Customize Toolbar…: the palette has New Page, Share, Open Quickly and spaces.
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar

        // ⌥-click a sidebar row: the other pane (M7-5).
        sidebar.onOpen = { [weak self] place in self?.openFromClick(place) }
        sidebar.onOpenInNewWindow = { id in AppDelegate.shared.newWindow(.page(id)) }
        sidebar.onTrash = { [weak self] id in self?.trash(id) }
        wire(panes[0])
        // The focused pane follows the first responder (a click, Tab, a new page's title).
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followFocus() }
        }
    }

    /// A pane's callbacks: what it opens goes to it (it has the focus when it asks), ⌥ to the other pane.
    private func wire(_ pane: ContentPane) {
        let content = pane.content
        content.journal.onOpenPage = { [weak self] id in self?.openFromClick(.page(id)) }
        content.journal.onOpenDate = { [weak self] iso in self?.openDay(iso) }
        content.tasks.onOpenPage = { [weak self] id in self?.openFromClick(.page(id)) }
        content.tasks.onOpenInNewWindow = { id in AppDelegate.shared.newWindow(.page(id)) }
        content.tasks.onNewTask = { [weak self] in self?.newTask(nil) }
        content.search.onOpenPage = { [weak self] id in self?.openFromClick(.page(id)) }
        content.search.onOpenInNewWindow = { id in AppDelegate.shared.newWindow(.page(id)) }
        content.search.pageMenuItems = { [weak self] id in self?.sidebar.pageMenuItems(for: id) ?? [] }
        content.search.pageMenuClosed = { [weak self] in self?.sidebar.pageMenuClosed() }
        content.search.onChange = { [weak self, weak pane] name, query in
            guard let self, let pane, pane === self.panes[self.active], let id = pane.content.search.searchId, self.pageId == id else { return }
            self.window?.title = name
            self.window?.subtitle = query.isEmpty ? "Saved Search" : "Saved Search: \(query)"
        }
        content.journal.onOpenInNewWindow = { id in AppDelegate.shared.newWindow(.page(id)) }
        pane.editor.onOpenPage = { [weak self] id in self?.openFromClick(.page(id)) }
        pane.editor.onOpenHeading = { [weak self] id, heading in self?.openFromClick(.page(id), heading: heading) }
        pane.editor.onOpenDate = { [weak self] iso in self?.openDay(iso) }
        pane.editor.onOpenTasks = { [weak self] in self?.openFromClick(.tasks) }
        pane.editor.onNewSubpage = { [weak self] parent in self?.newSubpage(of: parent) }
        pane.editor.pageMenu = { [weak self] id in self?.sidebar.pageMenu(for: id) }
        pane.editor.onPageChanged = { [weak self, weak pane] page in
            guard let self, let pane, pane === self.panes[self.active] else { return }
            self.pageChanged(page)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Navigation

    /// What the window shows (nil before its first page).
    var location: Place? { content.place }
    var pageId: String? { location?.pageId }

    func open(_ id: String) { open(.page(id)) }

    /// A link, a row or a list item was clicked: with ⌥ held it opens in the
    /// other pane (a split opens for it), else here. A heading link (M7-1)
    /// then puts the caret at its heading.
    func openFromClick(_ place: Place, heading: String? = nil) {
        if NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            openInOtherPane(place)
        } else {
            open(place)
        }
        if let heading { revealHeading(heading, of: place.pageId) }
    }

    /// The caret at a heading of the open page, once its text is in (a page opened this turn loads first).
    private func revealHeading(_ heading: String, of id: String?) {
        let editor = self.editor
        DispatchQueue.main.async {
            guard editor.session?.pageId == id else { return }
            editor.textView.revealHeading(heading)
        }
    }

    // MARK: - Split view (M7-5)

    /// View ▸ Split View / Close Split View.
    @objc func toggleSplitView(_ sender: Any?) {
        if isSplit { closeSplitView() } else { openSplit(location) }
    }

    /// Open in Split View (page menus): the page in the other pane.
    @objc func openInSplitView(_ sender: Any?) {
        guard let id = targetPageId else { return }
        openInOtherPane(.page(id))
    }

    /// Opens `place` in the pane that isn't focused (a split opens for it) and focuses that pane.
    func openInOtherPane(_ place: Place) {
        if !isSplit { openSplit(place); return }
        setActive(1 - active)
        open(place)
        focusActivePane()
    }

    /// A second pane on the right, showing `place` (the focused pane's place by default), focused.
    func openSplit(_ place: Place?, focus: Bool = true) {
        guard !isSplit else { return }
        content.saveNow()
        let pane = ContentPane()
        wire(pane)
        if focusMode { pane.editor.setFocusMode(true) }
        panes.append(pane)
        paneSplit.setPanes(panes.map(\.content))
        setActive(1)
        if let place { open(place, recordHistory: false) }
        if focus { focusActivePane() }
        window?.invalidateRestorableState()
    }

    /// Close Split View: the focused pane stays.
    func closeSplitView() {
        guard isSplit else { return }
        let gone = panes[1 - active]
        gone.content.close()
        panes = [panes[active]]
        active = 0
        paneSplit.setPanes(panes.map(\.content))
        focusActivePane()
        refreshChrome()
        window?.invalidateRestorableState()
    }

    private func setActive(_ index: Int) {
        guard index != active, panes.indices.contains(index) else { return }
        panes[active].content.saveNow()
        active = index
        refreshChrome()
    }

    /// The focused pane follows the first responder.
    private func followFocus() {
        guard isSplit, let view = window?.firstResponder as? NSView, view !== lastResponder else { return }
        lastResponder = view
        if let i = panes.firstIndex(where: { view.isDescendant(of: $0.content.view) }), i != active { setActive(i) }
    }
    private weak var lastResponder: NSView?

    private func focusActivePane() {
        guard let window else { return }
        switch location {
        case .tasks?: content.tasks.focus()
        case .journal?: window.makeFirstResponder(content.journal.view)
        default: window.makeFirstResponder(editor.textView)
        }
        lastResponder = window.firstResponder as? NSView
    }

    /// The title, the toolbar and the sidebar's selection for the focused pane.
    private func refreshChrome() {
        if let place = location {
            sidebar.reveal(place)
            if let title = place.title {
                window?.title = title
                window?.subtitle = ""
            } else if let id = place.pageId, let s = App.store.summary(id), s.kind == .search {
                window?.title = s.displayTitle
                window?.subtitle = "Saved Search"
            } else {
                pageChanged(editor.session?.page)
            }
        } else {
            pageChanged(nil)
        }
        updateToolbar()
        window?.invalidateRestorableState()
    }

    func open(_ place: Place, recordHistory: Bool = true) {
        // A link can point at a page that doesn't exist (yet, or any more): stay put.
        if let id = place.pageId, App.store.page(id) == nil { return }
        guard place != location else { return }
        if recordHistory, let current = location {
            back.append(current)
            forward.removeAll()
        }
        content.show(place)
        sidebar.reveal(place)
        if place == .tasks { content.tasks.focus() }
        if let id = place.pageId, let s = App.store.summary(id), s.kind == .search {
            window?.title = s.displayTitle
            window?.subtitle = "Saved Search"
            content.search.focus()
        }
        if let title = place.title {
            window?.title = title
            window?.subtitle = ""
        }
        window?.invalidateRestorableState()
        updateToolbar()
    }

    @objc func showJournal(_ sender: Any?) { open(.journal) }

    /// Go ▸ Go to Date… (M5-8): a stock calendar; the day opens in the journal stream.
    @objc func goToDate(_ sender: Any?) {
        let picker = NSDatePicker()
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBezeled = false
        picker.drawsBackground = false
        picker.dateValue = Date()
        picker.calendar = JournalSettings.calendar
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
        guard location == .journal, let item = dateItem, !item.isHidden else { return nil }
        return item.view
    }

    @objc private func datePicked(_ sender: NSDatePicker) {
        datePopover?.close()
        let iso = DailyNotes.isoDate(sender.dateValue)
        open(.journal)
        content.journal.reveal(iso)
    }
    @objc func showTasks(_ sender: Any?) { open(.tasks) }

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
        window.title = page.id == PageID.dailyTemplate ? "Daily Template" : page.kind == .template ? "Row Template" : page.displayTitle
        window.subtitle = PageTree.locationLabel(kind: page.kind, ancestors: App.store.ancestors(of: page.id))
        if page.trashedAt != nil { window.subtitle = "In the Trash" }
        updateToolbar()
    }

    private func updateToolbar() {
        let page = pageId.flatMap { App.store.summary($0) }
        dayItem?.isHidden = page?.kind != .daily
        dateItem?.isHidden = location != .journal
        settingsItem?.isHidden = location == .journal || location == .tasks || page?.kind == .search
        shareItem?.isEnabled = page != nil && page?.kind != .template && page?.kind != .search
        historyItem?.subitems.first?.isEnabled = !back.isEmpty
        historyItem?.subitems.last?.isEnabled = !forward.isEmpty
        // Only there when there's somewhere to go.
        historyItem?.isHidden = back.isEmpty && forward.isEmpty
        updateHandoff()
    }

    // MARK: - Handoff (M9-5)

    /// The window's place as a Handoff activity (current while the window is key,
    /// as AppKit does for a responder's activity); a template or a saved search isn't offered.
    private func updateHandoff() {
        let kind = pageId.flatMap { App.store.summary($0)?.kind }
        guard let place = location, kind != .template, kind != .search else {
            userActivity?.invalidate()
            userActivity = nil
            return
        }
        if let a = userActivity, Nearby.place(of: a)?.0 == place {
            a.title = place.title ?? kind.flatMap { _ in pageId.flatMap { App.store.summary($0)?.displayTitle } }
            a.needsSave = true
            return
        }
        userActivity?.invalidate()
        let a = Nearby.activity(for: place)
        a.needsSave = true
        userActivity = a
        if window?.isKeyWindow == true { a.becomeCurrent() }
    }

    /// What Handoff sends, asked for when it saves: the place and the caret's line.
    override func updateUserActivityState(_ activity: NSUserActivity) {
        guard let place = location else { return }
        let line = place.pageId != nil && editor.session?.pageId == place.pageId ? Nearby.caretLine(editor.textView) : nil
        activity.addUserInfoEntries(from: Nearby.userInfo(place, line: line))
        super.updateUserActivityState(activity)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        userActivity?.needsSave = true
        userActivity?.becomeCurrent()
    }

    @objc func goBack(_ sender: Any?) {
        guard let previous = back.popLast() else { return }
        if let location { forward.append(location) }
        open(previous, recordHistory: false)
    }

    @objc func goForward(_ sender: Any?) {
        guard let next = forward.popLast() else { return }
        if let location { back.append(location) }
        open(next, recordHistory: false)
    }

    @objc func history(_ sender: NSToolbarItemGroup) {
        sender.selectedIndex == 0 ? goBack(sender) : goForward(sender)
    }

    @objc func goToday(_ sender: Any?) { openDay(DailyNotes.today()) }

    private var currentDay: String? { pageId.flatMap { App.store.summary($0)?.dailyDate } }

    @objc func previousDay(_ sender: Any?) { openDay(DailyNotes.adding(days: -1, to: currentDay ?? DailyNotes.today())) }
    @objc func nextDay(_ sender: Any?) { openDay(DailyNotes.adding(days: 1, to: currentDay ?? DailyNotes.today())) }

    // MARK: - Page actions

    /// The page a page command acts on: a right-clicked sidebar row, else the
    /// sidebar's selected page while the sidebar has the focus, else the open page.
    var targetPageId: String? {
        sidebar.clickedPageId ?? (window?.firstResponder === sidebar.outlineView ? sidebar.selectedPageId : nil) ?? pageId
    }

    private var targetSummary: PageSummary? { targetPageId.flatMap { App.store.summary($0) } }

    @objc func newPage(_ sender: Any?) {
        Task { @MainActor in
            guard let page = try? await App.store.createPage() else { return }
            open(page.id)
            editor.focusTitle()
        }
    }

    @objc func newSubpage(_ sender: Any?) {
        newSubpage(of: targetSummary.flatMap { $0.kind == .note || $0.kind == .collection ? $0.id : nil })
    }

    /// A new page under `parent` (nil: the top level), opened with the caret in its title.
    func newSubpage(of parent: String?) {
        Task { @MainActor in
            guard let page = try? await App.store.createPage(parentId: parent) else { return }
            if let parent { sidebar.expand(parent) }
            open(page.id)
            editor.focusTitle()
        }
    }

    /// File ▸ New Task (parity-7, the iPhone Tasks' +): today's note, a task
    /// line at its end, ready to type.
    @objc func newTask(_ sender: Any?) {
        // With Tasks showing, the task is typed right there (its New Task row).
        if location == .tasks { return content.tasks.beginNewTask() }
        Task { @MainActor in
            guard let today = try? await App.store.dailyPage(DailyNotes.today()) else { return }
            open(.page(today.id))
            editor.startTaskAtEnd()
        }
    }

    /// A new collection (M4): a page whose children are its rows.
    @objc func newCollection(_ sender: Any?) {
        let parent = targetSummary.flatMap { $0.kind == .note ? $0.id : nil }
        Task { @MainActor in
            guard let page = try? await App.store.createCollection(title: "", parentId: parent) else { return }
            open(page.id)
            editor.focusTitle()
        }
    }

    @objc func openInNewWindow(_ sender: Any?) {
        AppDelegate.shared.newWindow(targetPageId.map(Place.page) ?? location)
    }

    /// File ▸ Open in New Tab: a tab of this window, whatever "Prefer tabs" says.
    @objc func openInNewTab(_ sender: Any?) {
        let wc = AppDelegate.shared.newWindow(targetPageId.map(Place.page) ?? location, show: false)
        if let w = wc.window { window?.addTabbedWindow(w, ordered: .above); w.makeKeyAndOrderFront(nil) }
    }

    override func newWindowForTab(_ sender: Any?) {
        let wc = AppDelegate.shared.newWindow(pageId.map(Place.page), show: false)
        if let w = wc.window { window?.addTabbedWindow(w, ordered: .above); w.makeKeyAndOrderFront(nil) }
    }

    /// File ▸ Revert To ▸ <version>: first a sheet with what reverting would
    /// change (M7-6). Revert saves the open text first, so it is kept as a
    /// version too, and the restored text arrives through the normal merge
    /// path (M1-8), undoable in the editor.
    @objc func revertToRevision(_ sender: NSMenuItem) {
        guard let id = (sender.representedObject as? NSNumber)?.int64Value else { return }
        showRevisionDiff(id)
    }

    func showRevisionDiff(_ id: Int64) {
        guard let pageId, let revision = App.store.revisions(pageId).first(where: { $0.id == id }) else { return }
        let editor = self.editor
        let sheet = RevisionDiffController(revision: revision, current: editor.textView.markdown) {
            Task { await editor.revert(to: id) }
        }
        splitViewController.presentAsSheet(sheet)
    }

    @objc func trashPage(_ sender: Any?) {
        // ⌘⌫ while typing (in any text, any window) deletes to the start of the
        // line, as everywhere on the Mac; it never moves the page to the Trash.
        // The menu sees the key before the text does, so it hands it back here.
        if let e = NSApp.currentEvent, e.type == .keyDown, e.charactersIgnoringModifiers == MenuKeys.delete,
           let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            text.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
            return
        }
        guard let id = targetPageId else { return }
        trash(id)
    }

    /// Move to Trash; Edit ▸ Undo puts it back (parity-2, `PageUndo`, as Finder does).
    func trash(_ id: String) {
        guard let summary = App.store.summary(id), summary.kind != .template else { return }
        func isGoing(_ page: String) -> Bool { page == id || App.store.ancestors(of: page).contains { $0.id == id } }
        guard let current = pageId, isGoing(current) else {
            PageUndo.trash(id, undoManager: window?.undoManager)
            return
        }
        // Leave the trashed page first (back in history, else today): opening
        // a page clears the window's undo, which then takes the step.
        editor.saveNow()
        if let previous = back.last(where: { place in
            place.pageId.map { !isGoing($0) && App.store.page($0)?.trashedAt == nil } ?? true
        }) {
            open(previous, recordHistory: false)
            PageUndo.trash(id, undoManager: window?.undoManager)
            return
        }
        Task { @MainActor in
            if let today = try? await App.store.dailyPage(DailyNotes.today()) { open(.page(today.id), recordHistory: false) }
            PageUndo.trash(id, undoManager: window?.undoManager)
        }
    }

    /// File ▸ Rename…: in place in the sidebar (like Finder), else the title in the editor.
    @objc func renamePage(_ sender: Any?) {
        guard let id = targetPageId else { return }
        if !sidebarItem.isCollapsed, sidebar.beginRename(id) { return }
        if id != pageId { open(id) }
        editor.selectTitle()
    }

    /// File ▸ Move To ▸ <page>: the page goes to the end of that page's subpages (or the top level).
    @objc func moveTo(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? MoveTarget else { return }
        let siblings = App.store.summaries().filter { $0.parentId == target.parent && $0.id != target.page }.count
        // Edit ▸ Undo moves it back (parity-2); a refused move beeps.
        let move = PageUndo.move(target.page, toParent: target.parent, index: siblings, undoManager: window?.undoManager)
        Task { @MainActor in
            guard await move.value else { return }
            if let parent = target.parent { sidebar.expand(parent) }
            sidebar.reveal(location ?? .page(target.page))
        }
    }

    /// File ▸ Duplicate (⇧⌘S): the copy sits after the page and opens.
    @objc func duplicatePage(_ sender: Any?) {
        guard let id = targetPageId else { return }
        Task { @MainActor in
            guard let copy = try? await App.store.duplicate(id) else { return }
            open(copy.id)
        }
    }

    @objc func togglePin(_ sender: Any?) {
        guard let s = targetSummary else { return }
        Task { try? await App.store.setPinned(s.id, !s.pinned) }
    }

    /// File ▸ Icon & Color…: the popover hangs from the page's sidebar row.
    @objc func showIconPicker(_ sender: Any?) {
        guard let id = targetPageId else { return }
        if sidebarItem.isCollapsed { splitViewController.toggleSidebar(nil) }
        sidebar.reveal(location ?? .page(id))
        sidebar.showIconPicker(for: id)
    }

    /// File ▸ Copy Page Link: `[[Title|p:id]]`, which any bit page reads as a link.
    @objc func copyPageLink(_ sender: Any?) {
        guard let s = targetSummary else { return }
        PageShare.copyLink(s)
        CopyToast.show("Page Link Copied", in: window)
    }

    /// File ▸ Share…: the system share menu, under the toolbar's trailing end (where Share sits).
    @objc func sharePage(_ sender: Any?) {
        guard let id = targetPageId, let content = window?.contentView else { return }
        editor.saveNow()
        let picker = NSSharingServicePicker(items: PageShare.items(id))
        let top = content.bounds.maxY - (window.map { $0.frame.height - $0.contentLayoutRect.height } ?? 52)
        picker.show(relativeTo: NSRect(x: content.bounds.maxX - 40, y: top, width: 1, height: 1), of: content, preferredEdge: .minY)
    }

    // MARK: - Saved searches and import (M6-8, M6-7)

    /// File ▸ Edit Query… (a saved search): its query in a sheet.
    @objc func editSearchQuery(_ sender: Any?) {
        guard let id = targetPageId, let page = App.store.page(id), page.kind == .search else { return }
        CollectionSupport.ask(.init("Edit Query", value: page.query ?? ""), in: window) { query in
            Task { try? await App.store.setQuery(id, query) }
        }
    }

    /// Save Search (Open Quickly): a saved search named after its query, renamed in place in the sidebar.
    func saveSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        Task { @MainActor in
            guard let page = try? await App.store.createSearch(name: q, query: q) else { return }
            open(page.id)
            try? await Task.sleep(for: .milliseconds(150))
            if !sidebarItem.isCollapsed { sidebar.beginRename(page.id) }
        }
    }

    /// File ▸ Import Markdown…: `.md` files become pages with their front
    /// matter as properties (M6-7); into the open collection as rows, else at the top level.
    @objc func importMarkdown(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = MarkdownImport.types
        panel.prompt = "Import"
        let into = pageId.flatMap { App.store.summary($0) }.flatMap { $0.kind == .collection ? $0.id : nil }
        panel.message = into.map { "Markdown files become rows of “\(App.store.summary($0)?.displayTitle ?? "")”." } ?? "Markdown files become pages."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in
                let ids = await MarkdownImport.run(urls, parent: into)
                if let last = ids.last, into == nil { self?.open(last) }
            }
        }
    }

    @objc func exportMarkdown(_ sender: Any?) {
        guard let id = targetPageId, let s = App.store.summary(id) else { return }
        MarkdownExportFlow.run(rootId: id, name: s.displayTitle, window: window)
    }

    @objc func toggleFocusMode(_ sender: Any?) {
        focusMode.toggle()
        // Focus mode is per window (PLAN §1): the sidebar and toolbar step back.
        if focusMode != sidebarItem.isCollapsed { splitViewController.toggleSidebar(nil) }
        window?.toolbar?.isVisible = !focusMode
        for pane in panes { pane.editor.setFocusMode(focusMode) }
    }

    var isFocusMode: Bool { focusMode }

    @objc func showPageSettings(_ sender: Any?) {
        guard let pageId else { return }
        editor.showSettings(pageId: pageId, from: window?.toolbar?.isVisible == true ? settingsItem : nil, window: self)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let target = targetSummary
        let isPage = target.map { $0.kind != .template } ?? false
        switch item.action {
        case #selector(goBack(_:)): return !back.isEmpty
        case #selector(goForward(_:)): return !forward.isEmpty
        case #selector(toggleFocusMode(_:)): item.state = focusMode ? .on : .off; return true
        case #selector(toggleSplitView(_:)):
            item.title = isSplit ? "Close Split View" : "Split View"
            return true
        case #selector(openInSplitView(_:)): return isPage
        case #selector(previousDay(_:)), #selector(nextDay(_:)): return true
        case #selector(trashPage(_:)):
            // Stays enabled while text has the focus, so ⌘⌫ reaches `trashPage` and goes back to the text.
            return isPage || NSApp.keyWindow?.firstResponder is NSTextView
        case #selector(exportMarkdown(_:)), #selector(sharePage(_:)), #selector(copyPageLink(_:)):
            return isPage && target?.kind != .search
        case #selector(openInNewTab(_:)):
            return isPage
        case #selector(editSearchQuery(_:)): return target?.kind == .search
        case #selector(importMarkdown(_:)): return true
        case #selector(openInNewWindow(_:)): return isPage || location != nil
        case #selector(renamePage(_:)): return isPage && target?.kind != .daily
        case #selector(duplicatePage(_:)): return target?.kind == .note || target?.kind == .collection
        case #selector(togglePin(_:)):
            item.title = target?.pinned == true ? "Unpin" : "Pin"
            return isPage
        case #selector(showIconPicker(_:)): return isPage
        case #selector(newSubpage(_:)): return true
        case #selector(showPageSettings(_:)): return pageId != nil && location?.pageId != nil
        default: return true
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch item.itemIdentifier {
        case Self.settingsItemID: return pageId != nil
        default: return true
        }
    }

    // MARK: - Window delegate

    func window(_ window: NSWindow, willEncodeRestorableState state: NSCoder) {
        // The left pane's place first (what a window without a split restores), then the split's.
        if let place = panes[0].content.place { state.encode(place.id as NSString, forKey: Self.pageKey) }
        if isSplit, let place = panes[1].content.place {
            state.encode(place.id as NSString, forKey: Self.splitPageKey)
            state.encode(active, forKey: Self.activePaneKey)
        }
    }

    /// Restores a split (M7-5): the second pane's place, and the focused pane.
    func restoreSplit(_ place: Place, active index: Int) {
        openSplit(place, focus: false)
        setActive(min(max(0, index), panes.count - 1))
    }

    func windowWillClose(_ notification: Notification) {
        for pane in panes { pane.content.close() }
        AppDelegate.shared.windowClosed(self)
    }

    func windowDidResignKey(_ notification: Notification) {
        for pane in panes { pane.content.saveNow() }
    }

    // MARK: - Toolbar

    private static let settingsItemID = NSToolbarItem.Identifier("bit.settings")
    private static let historyItemID = NSToolbarItem.Identifier("bit.history")
    private static let dayItemID = NSToolbarItem.Identifier("bit.day")
    private static let dateItemID = NSToolbarItem.Identifier("bit.goToDate")
    private static let newPageItemID = NSToolbarItem.Identifier("bit.newPage")
    private static let shareItemID = NSToolbarItem.Identifier("bit.share")
    private static let searchItemID = NSToolbarItem.Identifier("bit.search")

    /// Navigation leads; then the day's own controls; New Page, Aa and Share trail (Share last, as in Notes and Finder).
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, Self.historyItemID, .flexibleSpace, Self.dayItemID,
         Self.dateItemID, Self.newPageItemID, Self.settingsItemID, Self.shareItemID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [Self.searchItemID, .space, .flexibleSpace]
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
            group.paletteLabel = "Back/Forward"
            group.toolTip = "See pages you viewed before"
            group.subitems.first?.toolTip = "Back (⌘[)"
            group.subitems.last?.toolTip = "Forward (⌘])"
            group.controlRepresentation = .expanded
            // Like Finder: navigation sits at the leading edge, before the title.
            group.isNavigational = true
            historyItem = group
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return group
        case Self.dayItemID:
            // One glass capsule of three buttons, like Back/Forward: ‹ Today ›.
            func button(_ itemId: String, image: String?, title: String, tip: String, action: Selector) -> NSToolbarItem {
                let item = NSToolbarItem(itemIdentifier: .init(itemId))
                if let image { item.image = NSImage(systemSymbolName: image, accessibilityDescription: title) } else { item.title = title }
                item.label = title
                item.toolTip = tip
                item.target = self
                item.action = action
                return item
            }
            let group = NSToolbarItemGroup(itemIdentifier: id)
            group.subitems = [
                button("bit.day.previous", image: "chevron.left", title: "Previous Day", tip: "Previous Day (⌥⌘[)", action: #selector(previousDay(_:))),
                button("bit.day.today", image: nil, title: Place.todayTitle, tip: "Today (⌘T)", action: #selector(goToday(_:))),
                button("bit.day.next", image: "chevron.right", title: "Next Day", tip: "Next Day (⌥⌘])", action: #selector(nextDay(_:))),
            ]
            group.label = "Day"
            group.paletteLabel = "Previous Day, Today, Next Day"
            group.controlRepresentation = .expanded
            dayItem = group
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return group
        case Self.dateItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Go to Date"
            item.toolTip = "Go to Date (⇧⌘D)"
            // A button of its own, so the calendar can hang from it.
            let button = NSButton(image: NSImage(systemSymbolName: "calendar", accessibilityDescription: "Go to Date")!,
                                  target: self, action: #selector(goToDate(_:)))
            button.bezelStyle = .toolbar
            item.view = button
            dateItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
            return item
        case Self.newPageItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "New Page"
            item.toolTip = "New Page (⌘N)"
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "New Page")
            item.target = self
            item.action = #selector(newPage(_:))
            return item
        case Self.settingsItemID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Page Settings"
            item.paletteLabel = "Page Settings"
            item.toolTip = "Font, width and sharing for this page"
            item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Page Settings")
            item.target = self
            item.action = #selector(showPageSettings(_:))
            settingsItem = item
            return item
        case Self.shareItemID:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.label = "Share"
            item.toolTip = "Share this page"
            item.delegate = self
            shareItem = item
            DispatchQueue.main.async { [weak self] in self?.updateToolbar() }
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

    /// The toolbar's Share: the open page as a Markdown file (and its share link, when it has one).
    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        guard let id = pageId else { return [] }
        editor.saveNow()
        return PageShare.items(id)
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
        field.controlSize = .large
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .large))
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
