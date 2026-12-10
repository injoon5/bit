import AppKit
import Quartz
import BitKit
import BitTextKit

/// The editor pane: the text column, then the page footer (the "Due today"
/// agenda on daily notes, backlinks), and the word count in the corner.
final class EditorViewController: NSViewController, NSMenuItemValidation {

    let textView = BitTextView(theme: .mac)
    let scrollView = NSScrollView()
    private let document = EditorDocumentView()
    private let footer = PageFooterView()
    /// Subpages under the text (as on iPhone).
    private let subpages = PageChildrenView()
    private let properties = MacPropertiesView()
    private var collectionPane: MacCollectionPane?
    private var parentObservation: StoreObservation?
    private var parentPage: Page?
    private let wordCount = WordCountButton()
    private lazy var completion = CompletionController(textView: textView) { [weak self] in .page(self?.session?.pageId) }
    /// Hovering a page link shows its start.
    private(set) lazy var linkPreview = LinkPreviewController(textView: textView)
    private(set) var session: PageSession?
    private var footerModel: PageFooterModel?
    /// Benches: today's agenda has reached the footer.
    var footerHasAgenda: Bool { footerModel?.content.agenda?.isEmpty == false }
    private var wordCountTimer: Timer?
    private var defaultTheme = EditorViewController.themeFromDefaults()
    /// `-BitFont`: a launch's font wins over Settings ▸ General.
    private var launchFont: PageFont?

    var onOpenPage: ((String) -> Void)?
    /// A heading link: the page and the heading's text.
    var onOpenHeading: ((String, String) -> Void)?
    var onOpenDate: ((String) -> Void)?
    /// The agenda's "N more in Tasks".
    var onOpenTasks: (() -> Void)?
    var onPageChanged: ((Page?) -> Void)?
    /// The New Page row under the text: a subpage of this page.
    var onNewSubpage: ((String) -> Void)?
    /// A subpage row's right-click menu (the sidebar's page menu).
    var pageMenu: ((String) -> NSMenu?)?

    override func loadView() {
        let root = NSView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // The page has no fill of its own: the window's background shows through,
        // as in Finder, so the toolbar matches the page at rest and its scroll
        // edge effect only appears once text scrolls under it.
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        document.textView = textView
        document.footer = footer
        document.subpages = subpages
        document.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        document.autoresizingMask = [.width]
        textView.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        textView.minSize = NSSize(width: 0, height: 0)
        document.addSubview(textView)
        document.addSubview(subpages)
        document.addSubview(footer)
        scrollView.documentView = document
        root.addSubview(scrollView)

        // Word count (Q12): quiet, bottom right corner; a click shows the next count.
        wordCount.translatesAutoresizingMaskIntoConstraints = false
        wordCount.target = self
        wordCount.action = #selector(cycleWordCount(_:))
        wordCount.isHidden = !Self.showsWordCount
        root.addSubview(wordCount)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            wordCount.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            wordCount.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
            // The macOS minimum click target (HIG Layout: 20×20 pt); the small label sits in it.
            wordCount.heightAnchor.constraint(greaterThanOrEqualToConstant: 20),
            wordCount.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
        ])
        view = root

        textView.completionDelegate = completion
        // Each pane's text keeps its own undo (split view puts two editors in one window):
        // opening a page clears only this pane's steps, and ⌘Z never takes the other pane's.
        textView.ownsUndo = true
        _ = linkPreview
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.scheduleWordCount()
        }
        textView.callbacks.openPage = { [weak self] id in self?.onOpenPage?(id) }
        textView.callbacks.openHeading = { [weak self] id, heading in self?.onOpenHeading?(id, heading) }
        // Copy Link on a page link: the link as it is written anywhere (one inside this page keeps its short form).
        textView.callbacks.pageLink = { [weak self] id, heading in
            guard let s = App.store.summary(id) else { return nil }
            let here = id == self?.session?.pageId
            return heading.map { PageLink.markdown(id: id, title: here ? nil : s.displayTitle, heading: $0) } ?? PageLink.markdown(id: id, title: s.displayTitle)
        }
        textView.callbacks.openDate = { [weak self] iso in self?.onOpenDate?(iso) }
        Completion.wire(textView) { [weak self] in self?.session?.pageId }
        textView.callbacks.importMarkdownFiles = { [weak self] urls in
            // Subpages of this page (rows of a collection); a daily note's go to the top level.
            let page = self?.session?.page
            let parent = page.flatMap { $0.kind == .note || $0.kind == .collection ? $0.id : nil }
            let ids = await MarkdownImport.run(urls, parent: parent)
            return ids.compactMap { id in App.store.summary(id).map { PageLink.markdown(id: id, title: $0.displayTitle) } }
        }
        textView.callbacks.openTag = { [weak self] tag in
            guard let wc = self?.view.window?.windowController as? MainWindowController else { return }
            QuickOpenController.shared.show(for: wc, query: "#" + tag)
        }
        textView.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        textView.callbacks.openAttachment = { [weak self] src in self?.quickLook(src) }
        textView.callbacks.pick = { [weak self] command in self?.completion.pick(command) }
        footer.onOpenPage = { [weak self] id in self?.onOpenPage?(id) }
        footer.onOpenTasks = { [weak self] in self?.onOpenTasks?() }
        footer.onLinkMention = { [weak self] m in self?.footerModel?.link(m) }
        footer.onToggleMentions = { [weak self] in self?.footerModel?.toggleMentions() }
        subpages.onOpen = { [weak self] id in self?.onOpenPage?(id) }
        subpages.onNewPage = { [weak self] id in self?.onNewSubpage?(id) }
        subpages.pageMenu = { [weak self] id in self?.pageMenu?(id) }
        subpages.onHeightChange = { [weak self] in self?.document.layoutContents() }
        // Properties (Q-E): a grid in the space after the title.
        textView.titleAccessory = properties
        properties.onHeightChange = { [weak self] in self?.updatePropertiesHeight() }
        // A selection shows its own count in the corner ("12 of 1,234 characters").
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleWordCount() }
        })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.document.layoutContents() }
        })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.document.layoutContents() }
        })
        scrollView.contentView.postsFrameChangedNotifications = true
        // Settings ▸ General: the font and width of pages without their own.
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.defaultsChanged() }
        })
    }

    /// Block observers stay registered until removed: they go with the editor.
    private var observers: [any NSObjectProtocol] = []

    isolated deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

    private static func themeFromDefaults() -> EditorTheme {
        var theme = EditorTheme.mac
        theme.font = PageDefaults.font
        theme.width = PageDefaults.width
        return theme
    }

    private func defaultsChanged() {
        var theme = Self.themeFromDefaults()
        if let launchFont { theme.font = launchFont }
        guard theme != defaultTheme else { return }
        defaultTheme = theme
        applySettings(session?.page)
    }

    // MARK: - Pages

    func show(pageId: String) {
        _ = view
        session?.close()
        completion.close()
        linkPreview.close()
        let session = PageSession(pageId: pageId, textView: textView)
        self.session = session
        session.pageChanged = { [weak self] page in self?.pageChanged(page) }
        textView.scrollToBeginningOfDocument(nil)
        applySettings(session.page)
        pageChanged(session.page)
        observeFooter(session.page)
        updateWordCount()
        view.window?.makeFirstResponder(textView)
        // Daily notes open with the caret at the end, ready to write.
        if session.page?.kind == .daily { focusEnd() }
    }

    /// Where you are in the page: the scroll position and the selection (Back and Forward keep it).
    struct Spot {
        var origin: NSPoint
        var selection: NSRange
    }

    var spot: Spot { Spot(origin: scrollView.contentView.bounds.origin, selection: textView.selectedRange()) }

    func restore(_ spot: Spot) {
        view.layoutSubtreeIfNeeded()
        let length = (textView.string as NSString).length
        let location = min(spot.selection.location, length)
        textView.setSelectedRange(NSRange(location: location, length: min(spot.selection.length, length - location)))
        document.layoutContents()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: min(spot.origin.y, max(0, document.frame.height - scrollView.contentView.bounds.height))))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Loads text with no page behind it (benchmarks).
    func loadDetached(_ text: String) {
        _ = view
        session?.close()
        session = nil
        footerModel = nil
        footer.show(PageFooterModel.Content())
        subpages.show(pageId: nil)
        textView.load(text)
        textView.scrollToBeginningOfDocument(nil)
        view.window?.makeFirstResponder(textView)
    }

    func saveNow() { session?.save() }
    func revert(to revision: Int64) async { await session?.revert(to: revision) }

    func close() {
        session?.close()
        completion.close()
    }

    func focusTitle() {
        textView.focusEndOfTitle()
    }

    /// File ▸ Rename… with the sidebar hidden: the title's text, selected.
    func selectTitle() { textView.selectTitle() }

    /// File ▸ New Task: a task line at the end of the page, ready to type.
    func startTaskAtEnd() {
        view.window?.makeFirstResponder(textView)
        textView.apply(EditCommands.taskAtEnd(text: textView.string as NSString))
        textView.undoManager?.setActionName("New Task")
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    /// The subpage rows as shown (`-BitShow subpages`).
    var subpagesReport: String { subpages.report }
    func expandFirstSubpage() { subpages.expandFirst() }

    func focusEnd() {
        view.window?.makeFirstResponder(textView)
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
        textView.scrollRangeToVisible(NSRange(location: end, length: 0))
    }

    private var lastSettings: (String?, String?) = (nil, nil)

    private func pageChanged(_ page: Page?) {
        onPageChanged?(page)
        if let page, (page.font, page.width) != lastSettings { applySettings(page) }
        updateProperties(page)
        updateCollection(page)
    }

    // MARK: - Properties and collections

    private func updateProperties(_ page: Page?) {
        guard let page else { textView.titleAccessoryHeight = 0; return }
        // A row follows its collection's schema: watch the parent too.
        if page.parentId != parentPage?.id || parentObservation == nil {
            parentPage = page.parentId.flatMap { App.store.page($0) }
            parentObservation = page.parentId.map { pid in
                App.store.observePage(pid) { [weak self] parent in
                    guard let self, let current = self.session?.page else { return }
                    self.parentPage = parent
                    self.properties.update(page: current, collection: parent?.kind == .collection ? parent : nil)
                    self.updatePropertiesHeight()
                }
            }
        }
        properties.theme = textView.theme
        properties.update(page: page, collection: parentPage?.kind == .collection ? parentPage : nil)
        updatePropertiesHeight()
    }

    private func updatePropertiesHeight() {
        textView.titleAccessoryHeight = properties.fittingHeight
    }

    private func updateCollection(_ page: Page?) {
        guard let page, page.kind == .collection else {
            collectionPane?.removeFromSuperview()
            collectionPane = nil
            document.collection = nil
            document.layoutContents()
            return
        }
        if collectionPane?.collectionId != page.id {
            collectionPane?.removeFromSuperview()
            let pane = MacCollectionPane(collectionId: page.id, theme: textView.theme)
            pane.onOpen = { [weak self] id in self?.onOpenPage?(id) }
            pane.onHeightChange = { [weak self] in self?.document.layoutContents() }
            document.addSubview(pane)
            collectionPane = pane
            document.collection = pane
        }
        collectionPane?.theme = textView.theme
        document.layoutContents()
    }

    @objc func addProperty(_ sender: Any?) {
        guard let page = session?.page else { return }
        properties.update(page: page, collection: parentPage?.kind == .collection ? parentPage : nil)
        let menu = CollectionSupport.nsMenu(properties.addMenu())
        let caret = textView.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: nil)
        let point = view.window.map { view.convert($0.convertPoint(fromScreen: caret.origin), from: nil) } ?? .zero
        menu.popUp(positioning: nil, at: point, in: view)
    }

    /// The open collection's pane (View ▸ Collection View, Group By), when the editor shows a collection.
    var collectionPaneForMenus: MacCollectionPane? { view.isHidden ? nil : collectionPane }

    /// View ▸ Filter Rows…
    @objc func showCollectionFilters(_ sender: Any?) { collectionPane?.showFilters() }

    /// Format ▸ Edit Row Template…: made on first use, opened like a page.
    @objc func editRowTemplate(_ sender: Any?) {
        guard let page = session?.page, page.kind == .collection else { return }
        Task { @MainActor in
            guard let template = try? await App.store.makeRowTemplate(for: page.id) else { return }
            onOpenPage?(template.id)
        }
    }

    @objc func removeRowTemplate(_ sender: Any?) {
        guard let page = session?.page, page.kind == .collection else { return }
        Task { try? await App.store.removeRowTemplate(of: page.id) }
    }

    /// File ▸ Export Collection as CSV…: the current view's rows.
    @objc func exportCSV(_ sender: Any?) {
        guard let page = session?.page, page.kind == .collection, let window = view.window else { return }
        let snap = CollectionSnapshot(page: page, rows: App.store.collectionRows(page.id))
        let csv = CollectionCSV.csv(snap, view: CollectionSupport.currentView(snap.context))
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = MarkdownExporter.fileName(page.displayTitle) + ".csv"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            try? Data(csv.utf8).write(to: url, options: .atomic)
        }
    }

    @objc func toggleCollection(_ sender: Any?) {
        guard let page = session?.page else { return }
        let on = page.kind != .collection
        Task { try? await App.store.setCollection(page.id, on) }
    }

    private func applySettings(_ page: Page?) {
        lastSettings = (page?.font, page?.width)
        guard textView.setPage(font: page?.font.flatMap(PageFont.init(rawValue:)) ?? defaultTheme.font,
                               width: page?.width.flatMap(PageWidth.init(rawValue:)) ?? defaultTheme.width) else { return }
        subpages.setBodySize(textView.theme.bodySize)
        document.layoutContents()
    }

    private func observeFooter(_ page: Page?) {
        footerModel = nil
        subpages.show(pageId: page?.id)
        guard let page else { return }
        footerModel = PageFooterModel(page: page) { [weak self] content in
            self?.footer.show(content)
            self?.document.layoutContents()
        }
        // Subpages, from the footer's own look at the pages (daily notes and templates list none).
        footerModel?.onPages = { [weak self] pages in self?.subpages.update(pages) }
    }

    // MARK: - Word count

    private func scheduleWordCount() {
        wordCountTimer?.invalidate()
        wordCountTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateWordCount() }
        }
    }

    /// "1,234 characters" on a mostly Korean page, "153 words" otherwise; a
    /// click shows the other count, then the reading time, then back (as in
    /// Notes and iA Writer; remembered). With a selection, "12 of 1,234 characters".
    func updateWordCount() {
        guard !wordCount.isHidden else { return }
        let all = PageText.stats(textView.string)
        let sel = textView.selectedRange()
        // 0: the page's lead count, 1: the other one, 2: reading time.
        let mode = UserDefaults.standard.integer(forKey: Self.wordCountModeKey) % 3
        let characters = all.isMostlyKorean ? mode != 1 : mode == 1
        func count(_ s: PageText.Stats) -> Int { characters ? s.characters : s.words }
        let noun = characters ? "character" : "word"
        func plural(_ n: Int) -> String { n == 1 ? "1 \(noun)" : "\(n.formatted()) \(noun)s" }
        if mode == 2, sel.length == 0 {
            wordCount.title = "\(all.readingMinutes) min read"
        } else if sel.length > 0 {
            let part = PageText.stats((textView.string as NSString).substring(with: sel))
            wordCount.title = "\(count(part).formatted()) of \(plural(count(all)))"
        } else {
            wordCount.title = plural(count(all))
        }
        wordCount.toolTip = "Click to show \(mode == 0 ? (all.isMostlyKorean ? "words" : "characters") : mode == 1 ? "reading time" : (all.isMostlyKorean ? "characters" : "words"))"
    }

    private static let wordCountModeKey = "BitWordCountMode"
    private static let wordCountHiddenKey = "BitWordCountHidden"
    private static var showsWordCount: Bool { !UserDefaults.standard.bool(forKey: wordCountHiddenKey) }

    @objc private func cycleWordCount(_ sender: Any?) {
        let mode = UserDefaults.standard.integer(forKey: Self.wordCountModeKey)
        UserDefaults.standard.set((mode + 1) % 3, forKey: Self.wordCountModeKey)
        updateWordCount()
    }

    /// View ▸ Word Count: shows or hides the count in the corner (every window).
    @objc func toggleWordCount(_ sender: Any?) {
        UserDefaults.standard.set(Self.showsWordCount, forKey: Self.wordCountHiddenKey)
        NotificationCenter.default.post(name: Self.wordCountToggled, object: nil)
    }

    static let wordCountToggled = Notification.Name("BitWordCountToggled")

    // MARK: - Settings ("Aa")

    func showSettings(pageId: String, from item: NSToolbarItem?, window: MainWindowController) {
        let popover = NSPopover()
        popover.behavior = .transient
        let settings = PageSettingsViewController(pageId: pageId, text: textView.string, window: window)
        pageSettingsForChecks = settings
        popover.contentViewController = settings
        if let item { popover.show(relativeTo: item) }
        else { popover.show(relativeTo: NSRect(x: view.bounds.maxX - 60, y: view.bounds.maxY - 10, width: 1, height: 1), of: view, preferredEdge: .minY) }
    }

    /// The Aa popover that is up (screenshots, `-BitShow copylink`).
    weak var pageSettingsForChecks: PageSettingsViewController?

    func setFocusMode(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            wordCount.animator().alphaValue = on ? 0 : 1
        }
    }

    func setFont(_ font: PageFont) {
        launchFont = font
        defaultTheme.font = font
        textView.setPage(font: font)
    }

    private func saveFont(_ font: PageFont) {
        guard let id = session?.pageId else { setFont(font); return }
        PageSettings.set(id, font: font)
    }

    @objc func useSFPro(_ sender: Any?) { saveFont(.sfPro) }
    @objc func useNewYork(_ sender: Any?) { saveFont(.newYork) }

    @objc func setPageWidth(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let width = PageWidth(rawValue: raw), let id = session?.pageId else { return }
        PageSettings.set(id, width: width)
    }

    // MARK: - Quick Look (attachments)

    /// Every attachment on the page, in order, so Left and Right page through
    /// them; the one clicked opens first, zooming from where it sits in the text.
    private var previewItems: [(url: URL, src: String)] = []
    private var previewIndex = 0

    func quickLook(_ src: String) {
        guard let panel = QLPreviewPanel.shared() else { return }
        let all = textView.attachmentSources().compactMap { s in AttachmentServices.namedFile(s).map { ($0, s) } }
        guard let index = all.firstIndex(where: { $0.1 == src }) else { return }
        previewItems = all
        previewIndex = index
        view.window?.makeFirstResponder(textView)
        // A panel that opens from a click must come with the app in front.
        NSApp.activate()
        if panel.isVisible {
            panel.reloadData()
            panel.currentPreviewItemIndex = index
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { !previewItems.isEmpty }
    }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.currentPreviewItemIndex = previewIndex
        }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            panel.delegate = nil
            previewItems = []
        }
    }

    @objc func exportPDF(_ sender: Any?) {
        session?.save()
        PDFExport.run(.export, pageId: session?.pageId, markdown: textView.string, font: textView.theme.font, from: view.window)
    }

    /// ⌘P: the same template sheet, then the print panel.
    @objc func printPage(_ sender: Any?) {
        session?.save()
        PDFExport.run(.print, pageId: session?.pageId, markdown: textView.string, font: textView.theme.font, from: view.window)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let theme = textView.theme
        switch item.action {
        case #selector(useSFPro(_:)): item.state = theme.font == .sfPro ? .on : .off
        case #selector(useNewYork(_:)): item.state = theme.font == .newYork ? .on : .off
        case #selector(setPageWidth(_:)): item.state = (item.representedObject as? String) == theme.width.rawValue ? .on : .off
        case #selector(toggleCollection(_:)):
            let kind = session?.page?.kind
            item.title = kind == .collection ? "Turn into Page" : "Turn into Collection"
            return kind == .note || kind == .collection
        case #selector(addProperty(_:)): return session?.page != nil
        case #selector(exportCSV(_:)), #selector(showCollectionFilters(_:)), #selector(editRowTemplate(_:)):
            return session?.page?.kind == .collection
        case #selector(removeRowTemplate(_:)):
            return session?.page.map { $0.kind == .collection && App.store.rowTemplate(of: $0.id) != nil } ?? false
        case #selector(toggleWordCount(_:)): item.state = Self.showsWordCount ? .on : .off
        default: break
        }
        return true
    }
}

/// The scroll view's document: the text view on top, the footer under the
/// text column. Clicking the empty space below puts the caret at the end.
final class EditorDocumentView: NSView {
    weak var textView: BitTextView?
    weak var footer: PageFooterView?
    /// Subpages, right under the text (before the footer).
    weak var subpages: PageChildrenView?
    /// A collection page's rows, between the text and the footer.
    weak var collection: MacCollectionPane?

    override var isFlipped: Bool { true }

    func layoutContents() {
        guard let textView, let footer, let clip = enclosingScrollView?.contentView else { return }
        let width = clip.bounds.width
        if textView.frame.width != width { textView.setFrameSize(NSSize(width: width, height: textView.frame.height)) }
        if textView.frame.minY != 0 { textView.setFrameOrigin(.zero) }
        let column = textView.theme.width.columnWidth
        let x = textView.textContainerInset.width
        var y = textView.frame.maxY
        if let collection {
            // Tuck under the text's bottom inset: the pane follows the last line.
            y -= max(0, textView.textContainerInset.height - 12)
            // As wide as the page allows (a table may be wider than the text column).
            // Left edge on the text's; it may run wider to the right.
            let cx = textView.textContainerOrigin.x
            let w = max(min(column, width - cx - x), min(width - cx - 24, max(column, 760)))
            let h = collection.fittingHeight(width: w)
            collection.frame = NSRect(x: cx, y: y - 8, width: w, height: h)
            y = collection.frame.maxY + 8
        }
        var hasSubpages = false
        if let subpages {
            hasSubpages = !subpages.isEmpty
            subpages.isHidden = !hasSubpages
            if hasSubpages {
                // Right after the last line (in the text's bottom inset), the footer after them.
                let top = y - max(0, textView.textContainerInset.height - 4)
                subpages.frame = NSRect(x: x, y: top, width: min(column, width - 2 * x), height: subpages.fittingHeight)
                y = max(y, subpages.frame.maxY)
            }
        }
        let footerHeight = footer.isEmpty ? 0 : footer.fittingHeight(width: min(column, width - 2 * x))
        footer.frame = NSRect(x: x, y: y, width: min(column, width - 2 * x), height: footerHeight)
        footer.isHidden = footer.isEmpty
        let height = max(clip.bounds.height, y + footerHeight + (footer.isEmpty && !hasSubpages ? 0 : 48))
        if frame.size != NSSize(width: width, height: height) { setFrameSize(NSSize(width: width, height: height)) }
        window?.invalidateCursorRects(for: self)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutContents()
    }

    /// The empty space below the text takes text clicks, so it shows the I-beam.
    override func resetCursorRects() {
        guard let textView else { return }
        let below = NSRect(x: 0, y: textView.frame.maxY, width: bounds.width, height: max(0, bounds.maxY - textView.frame.maxY))
        if !below.isEmpty { addCursorRect(below, cursor: .iBeam) }
    }

    /// A click below the text is a click at the end of its last line, handed to the text view:
    /// the caret goes to the end, a drag selects back up, Shift-click extends the selection.
    override func mouseDown(with event: NSEvent) {
        guard let textView, let window else { return }
        window.makeFirstResponder(textView)
        let inset = textView.textContainerInset
        let end = textView.convert(NSPoint(x: textView.bounds.maxX - inset.width - 1,
                                           y: max(0, textView.bounds.maxY - inset.height - 2)), to: nil)
        guard let forwarded = NSEvent.mouseEvent(with: .leftMouseDown, location: end, modifierFlags: event.modifierFlags,
                                                 timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                                 eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) else {
            let length = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: length, length: 0))
            return
        }
        textView.mouseDown(with: forwarded)
    }
}

extension EditorViewController: @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewItems.indices.contains(index) ? previewItems[index].url as NSURL : nil
    }

    /// The zoom starts and ends on the attachment in the text (when it is on screen).
    func previewPanel(_ panel: QLPreviewPanel!, sourceFrameOnScreenFor item: (any QLPreviewItem)!) -> NSRect {
        guard let url = item as? URL ?? (item as? NSURL) as URL?, let src = previewItems.first(where: { $0.url == url })?.src,
              let rect = textView.attachmentRect(src), let window = textView.window else { return .zero }
        let visible = textView.visibleRect
        guard visible.intersects(rect) else { return .zero }
        return window.convertToScreen(textView.convert(rect.intersection(visible), to: nil))
    }

    func previewPanel(_ panel: QLPreviewPanel!, transitionImageFor item: (any QLPreviewItem)!, contentRect: UnsafeMutablePointer<NSRect>!) -> Any! {
        guard let url = item as? URL ?? (item as? NSURL) as URL? else { return nil }
        return NSImage(contentsOf: url)
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool { false }
}

/// The word count in the editor's corner: quiet text that cycles on click.
final class WordCountButton: NSButton {
    init() {
        super.init(frame: .zero)
        isBordered = false
        font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        contentTintColor = .tertiaryLabelColor
        setButtonType(.momentaryChange)
        alignment = .right
        toggled = NotificationCenter.default.addObserver(forName: EditorViewController.wordCountToggled, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isHidden = UserDefaults.standard.bool(forKey: "BitWordCountHidden")
                (self.target as? EditorViewController)?.updateWordCount()
            }
        }
    }

    private var toggled: (any NSObjectProtocol)?

    isolated deinit {
        if let toggled { NotificationCenter.default.removeObserver(toggled) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var title: String {
        didSet {
            attributedTitle = NSAttributedString(string: title, attributes: [
                .font: font ?? .systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.tertiaryLabelColor,
            ])
        }
    }
}
