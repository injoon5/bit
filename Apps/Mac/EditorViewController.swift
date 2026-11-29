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
    private let properties = MacPropertiesView()
    private var collectionPane: MacCollectionPane?
    private var parentObservation: StoreObservation?
    private var parentPage: Page?
    private let wordCount = NSTextField(labelWithString: "")
    private lazy var completion = CompletionController(textView: textView)
    private(set) var session: PageSession?
    private var footerObservations: [StoreObservation] = []
    private var wordCountTimer: Timer?
    private var defaultTheme = EditorTheme.mac

    var onOpenPage: ((String) -> Void)?
    var onOpenDate: ((String) -> Void)?
    var onPageChanged: ((Page?) -> Void)?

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
        document.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        document.autoresizingMask = [.width]
        textView.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        textView.minSize = NSSize(width: 0, height: 0)
        document.addSubview(textView)
        document.addSubview(footer)
        scrollView.documentView = document
        root.addSubview(scrollView)

        // Word count (Q12): quiet, bottom right corner.
        wordCount.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        wordCount.textColor = .tertiaryLabelColor
        wordCount.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(wordCount)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: root.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            wordCount.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            wordCount.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
        view = root

        textView.completionDelegate = completion
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.scheduleWordCount()
        }
        textView.callbacks.openPage = { [weak self] id in self?.onOpenPage?(id) }
        textView.callbacks.openDate = { [weak self] iso in self?.onOpenDate?(iso) }
        textView.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        textView.callbacks.openAttachment = { [weak self] src in self?.quickLook(src) }
        footer.onOpenPage = { [weak self] id in self?.onOpenPage?(id) }
        // Properties (Q-E): a grid in the space after the title.
        textView.titleAccessory = properties
        properties.onHeightChange = { [weak self] in self?.updatePropertiesHeight() }
        // A selection shows its own count in the corner ("12 of 1,234 characters").
        NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleWordCount() }
        }
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.document.layoutContents() }
        }
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.document.layoutContents() }
        }
        scrollView.contentView.postsFrameChangedNotifications = true
    }

    // MARK: - Pages

    func show(pageId: String) {
        _ = view
        session?.close()
        completion.close()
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

    /// Loads text with no page behind it (benchmarks).
    func loadDetached(_ text: String) {
        _ = view
        session?.close()
        session = nil
        footerObservations = []
        footer.update(backlinks: [], agenda: nil, mentions: [], isDaily: false)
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
        view.window?.makeFirstResponder(textView)
        let firstLineEnd = (textView.string as NSString).range(of: "\n").location
        textView.setSelectedRange(NSRange(location: firstLineEnd == NSNotFound ? (textView.string as NSString).length : firstLineEnd, length: 0))
    }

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

    // MARK: - Properties and collections (M4)

    private func updateProperties(_ page: Page?) {
        guard let page else { textView.engine.titleAccessoryHeight = 0; return }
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
        properties.theme = textView.engine.theme
        properties.update(page: page, collection: parentPage?.kind == .collection ? parentPage : nil)
        updatePropertiesHeight()
    }

    private func updatePropertiesHeight() {
        textView.engine.titleAccessoryHeight = properties.fittingHeight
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
            let pane = MacCollectionPane(collectionId: page.id, theme: textView.engine.theme)
            pane.onOpen = { [weak self] id in self?.onOpenPage?(id) }
            pane.onHeightChange = { [weak self] in self?.document.layoutContents() }
            document.addSubview(pane)
            collectionPane = pane
            document.collection = pane
        }
        collectionPane?.theme = textView.engine.theme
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

    /// File ▸ Export Collection as CSV… (13-2): the current view's rows.
    @objc func exportCSV(_ sender: Any?) {
        guard let page = session?.page, page.kind == .collection, let window = view.window else { return }
        let snap = CollectionSnapshot(page: page, rows: App.store.collectionRows(page.id))
        let csv = CollectionCSV.csv(snap, view: CollectionSupport.currentView(snap))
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
        var theme = textView.engine.theme
        theme.font = page?.font.flatMap(PageFont.init(rawValue:)) ?? defaultTheme.font
        theme.width = page?.width.flatMap(PageWidth.init(rawValue:)) ?? defaultTheme.width
        guard theme != textView.engine.theme else { return }
        textView.engine.theme = theme
        textView.updateColumnInsets()
        textView.typingAttributes = textView.engine.typingAttributes(at: textView.selectedRange().location)
        document.layoutContents()
    }

    private func observeFooter(_ page: Page?) {
        footerObservations = []
        guard let page else { return }
        var backlinks: [Backlink] = []
        var agenda: [TaskItem]? = page.kind == .daily ? [] : nil
        var mentions: [Mention] = []
        let refresh = { [weak self] in
            self?.footer.update(backlinks: backlinks, agenda: agenda, mentions: mentions, isDaily: page.kind == .daily)
            self?.document.layoutContents()
        }
        // Unlinked mentions (4-1): a scan of other pages, off the main thread;
        // again when the title changes or a mention is linked.
        var mentionTitle: String?
        let scanMentions = { [weak self] in
            let id = page.id
            let store = App.store
            Task { @MainActor in
                let found = await Task.detached(priority: .utility) { store.unlinkedMentions(of: id) }.value
                guard self?.session?.pageId == id else { return }
                mentions = found
                refresh()
            }
        }
        footer.onLinkMention = { m in
            Task { @MainActor in
                try? await App.store.linkMention(m, to: page.id)
                scanMentions()
            }
        }
        if page.kind != .daily, page.kind != .template {
            footerObservations.append(App.store.observePage(page.id) { p in
                guard let p, p.title != mentionTitle else { return }
                mentionTitle = p.title
                scanMentions()
            })
        }
        footerObservations.append(App.store.observeBacklinks(page.id, date: page.dailyDate) { links in
            backlinks = links
            refresh()
        })
        if let date = page.dailyDate {
            footerObservations.append(App.store.observeAgenda(date) { tasks in
                // Tasks written in this note are already on the page; mirror the rest.
                agenda = tasks.filter { $0.page.id != page.id }
                refresh()
            })
        }
    }

    // MARK: - Word count

    private func scheduleWordCount() {
        wordCountTimer?.invalidate()
        wordCountTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateWordCount() }
        }
    }

    /// "1,234 characters" on a mostly Korean page, "153 words" otherwise; with
    /// a selection, "12 of 1,234 characters" (Korean counts 글자 수).
    func updateWordCount() {
        let all = PageText.stats(textView.string)
        let sel = textView.selectedRange()
        guard sel.length > 0 else {
            wordCount.stringValue = all.short
            return
        }
        let part = PageText.stats((textView.string as NSString).substring(with: sel))
        wordCount.stringValue = all.isMostlyKorean
            ? "\(part.characters.formatted()) of \(all.short)"
            : "\(part.words.formatted()) of \(all.short)"
    }

    // MARK: - Settings ("Aa")

    func showSettings(pageId: String, from item: NSToolbarItem?, window: MainWindowController) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = PageSettingsViewController(pageId: pageId, text: textView.string, window: window)
        if let item { popover.show(relativeTo: item) }
        else { popover.show(relativeTo: NSRect(x: view.bounds.maxX - 60, y: view.bounds.maxY - 10, width: 1, height: 1), of: view, preferredEdge: .minY) }
    }

    func setFocusMode(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            wordCount.animator().alphaValue = on ? 0 : 1
        }
    }

    func setFont(_ font: PageFont) {
        defaultTheme.font = font
        var theme = textView.engine.theme
        theme.font = font
        textView.engine.theme = theme
    }

    private func saveSettings(font: PageFont? = nil, width: PageWidth? = nil) {
        guard let id = session?.pageId else {
            if let font { setFont(font) }
            return
        }
        let page = session?.page
        let f = font?.rawValue ?? page?.font
        let w = width?.rawValue ?? page?.width
        Task { try? await App.store.setSettings(id, font: f, width: w) }
    }

    @objc func useSFPro(_ sender: Any?) { saveSettings(font: .sfPro) }
    @objc func useNewYork(_ sender: Any?) { saveSettings(font: .newYork) }

    @objc func setPageWidth(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let width = PageWidth(rawValue: raw) else { return }
        saveSettings(width: width)
    }

    // MARK: - Quick Look (attachments, M3)

    private var previewURL: URL?

    func quickLook(_ src: String) {
        guard let url = AttachmentServices.namedFile(src), let panel = QLPreviewPanel.shared() else { return }
        previewURL = url
        view.window?.makeFirstResponder(textView)
        if panel.isVisible { panel.reloadData() } else { panel.makeKeyAndOrderFront(nil) }
    }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { previewURL != nil }
    }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = self
            panel.reloadData()
        }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            previewURL = nil
        }
    }

    @objc func exportPDF(_ sender: Any?) {
        session?.save()
        PDFExport.run(.export, pageId: session?.pageId, markdown: textView.string, font: textView.engine.theme.font, from: view.window)
    }

    /// ⌘P: the same template sheet, then the print panel.
    @objc func printPage(_ sender: Any?) {
        session?.save()
        PDFExport.run(.print, pageId: session?.pageId, markdown: textView.string, font: textView.engine.theme.font, from: view.window)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let theme = textView.engine.theme
        switch item.action {
        case #selector(useSFPro(_:)): item.state = theme.font == .sfPro ? .on : .off
        case #selector(useNewYork(_:)): item.state = theme.font == .newYork ? .on : .off
        case #selector(setPageWidth(_:)): item.state = (item.representedObject as? String) == theme.width.rawValue ? .on : .off
        case #selector(toggleCollection(_:)):
            let kind = session?.page?.kind
            item.title = kind == .collection ? "Turn into Page" : "Turn into Collection"
            return kind == .note || kind == .collection
        case #selector(addProperty(_:)): return session?.page != nil
        case #selector(exportCSV(_:)): return session?.page?.kind == .collection
        default: break
        }
        return true
    }

    // MARK: - Screenshots

    /// Caret after `needle`, or a selection from there through the end of `through`.
    func placeCaret(after needle: String, selectingThrough through: String? = nil) {
        let text = textView.string as NSString
        let r = text.range(of: needle)
        guard r.location != NSNotFound else { return }
        view.window?.makeFirstResponder(textView)
        var end = NSMaxRange(r)
        if let through {
            let t = text.range(of: through, range: NSRange(location: end, length: text.length - end))
            if t.location != NSNotFound { end = NSMaxRange(t) }
        }
        textView.setSelectedRange(NSRange(location: NSMaxRange(r), length: end - NSMaxRange(r)))
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}

/// The scroll view's document: the text view on top, the footer under the
/// text column. Clicking the empty space below puts the caret at the end.
final class EditorDocumentView: NSView {
    weak var textView: BitTextView?
    weak var footer: PageFooterView?
    /// A collection page's rows, between the text and the footer (M4).
    weak var collection: MacCollectionPane?
    /// Space above the text when the page runs under the toolbar.
    var topOffset: CGFloat = 0

    override var isFlipped: Bool { true }

    func layoutContents() {
        guard let textView, let footer, let clip = enclosingScrollView?.contentView else { return }
        let width = clip.bounds.width
        if textView.frame.width != width { textView.setFrameSize(NSSize(width: width, height: textView.frame.height)) }
        if textView.frame.minY != topOffset { textView.setFrameOrigin(NSPoint(x: 0, y: topOffset)) }
        let column = textView.engine.theme.width.columnWidth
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
        let footerHeight = footer.isEmpty ? 0 : footer.fittingHeight(width: min(column, width - 2 * x))
        footer.frame = NSRect(x: x, y: y, width: min(column, width - 2 * x), height: footerHeight)
        footer.isHidden = footer.isEmpty
        let height = max(clip.bounds.height, y + footerHeight + (footer.isEmpty ? 0 : 48))
        if frame.size != NSSize(width: width, height: height) { setFrameSize(NSSize(width: width, height: height)) }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutContents()
    }

    override func mouseDown(with event: NSEvent) {
        guard let textView else { return }
        window?.makeFirstResponder(textView)
        let end = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: end, length: 0))
    }
}

/// Under the text: "Due today" (daily notes) and "Linked from N pages" (Q-G:
/// always open). Stock controls only: checkbox buttons and link-style buttons.
final class PageFooterView: NSView {
    var onOpenPage: ((String) -> Void)?
    var onLinkMention: ((Mention) -> Void)?
    private var mentions: [Mention] = []
    private let stack = NSStackView()
    private(set) var isEmpty = true

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func fittingHeight(width: CGFloat) -> CGFloat {
        frame.size.width = width
        layoutSubtreeIfNeeded()
        return stack.fittingSize.height + 8
    }

    func update(backlinks: [Backlink], agenda: [TaskItem]?, mentions: [Mention], isDaily: Bool) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        self.mentions = mentions
        isEmpty = backlinks.isEmpty && (agenda?.isEmpty ?? true) && mentions.isEmpty
        guard !isEmpty else { return }
        stack.addArrangedSubview(separator())
        if let agenda, !agenda.isEmpty {
            let done = agenda.filter(\.checked).count
            stack.addArrangedSubview(header("Due today", detail: "\(done) of \(agenda.count)"))
            for task in agenda {
                let overdue = (task.due ?? "9999") < DailyNotes.today() && !task.checked
                var views: [NSView]
                if task.isRow {
                    // A dated collection row: the same checkbox (it marks the row done), its title opens it.
                    let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleRow(_:)))
                    box.state = task.checked ? .on : .off
                    box.identifier = NSUserInterfaceItemIdentifier(task.page.id)
                    let b = linkButton(task.text, id: task.page.id, small: false)
                    b.font = .systemFont(ofSize: NSFont.systemFontSize)
                    b.attributedTitle = NSAttributedString(string: task.text, attributes: [.foregroundColor: NSColor.labelColor, .font: b.font!])
                    let pair = NSStackView(views: [box, b])
                    pair.spacing = 0
                    views = [pair]
                } else {
                    let box = NSButton(checkboxWithTitle: task.text, target: self, action: #selector(toggle(_:)))
                    box.state = task.checked ? .on : .off
                    box.identifier = NSUserInterfaceItemIdentifier("\(task.page.id)\n\(task.line)")
                    box.lineBreakMode = .byTruncatingTail
                    views = [box]
                }
                if let repeats = task.repeats {
                    let r = NSImageView(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: repeats)!)
                    r.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize, weight: .regular)
                    r.contentTintColor = .tertiaryLabelColor
                    r.toolTip = repeats.prefix(1).capitalized + repeats.dropFirst()
                    views.append(r)
                }
                views.append(linkButton(task.isRow ? (task.collection ?? "") : task.page.displayTitle, id: task.page.id, small: true))
                if overdue {
                    let due = NSTextField(labelWithString: "due \(task.due!)")
                    due.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                    due.textColor = .systemRed
                    views.append(due)
                }
                let row = NSStackView(views: views)
                row.spacing = 8
                stack.addArrangedSubview(row)
            }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
        if !backlinks.isEmpty {
            let pages = Set(backlinks.map(\.source.id)).count
            stack.addArrangedSubview(header(pages == 1 ? "Linked from 1 page" : "Linked from \(pages) pages", detail: nil))
            for link in backlinks.prefix(30) {
                let title = linkButton(link.source.displayTitle, id: link.source.id, small: false)
                title.image = NSImage(systemSymbolName: link.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = link.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: link.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                let context = NSTextField(wrappingLabelWithString: link.context)
                context.textColor = .secondaryLabelColor
                context.font = .systemFont(ofSize: NSFont.systemFontSize)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let col = NSStackView(views: [title, context])
                col.orientation = .vertical
                col.alignment = .leading
                col.spacing = 2
                stack.addArrangedSubview(col)
                context.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(10, after: col)
            }
        }
        if !mentions.isEmpty {
            if let last = stack.arrangedSubviews.last, !(last is NSBox) { stack.setCustomSpacing(18, after: last) }
            stack.addArrangedSubview(header("Unlinked mentions", detail: "\(mentions.count)"))
            for (i, m) in mentions.prefix(20).enumerated() {
                let title = linkButton(m.source.displayTitle, id: m.source.id, small: false)
                title.image = NSImage(systemSymbolName: m.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = m.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: m.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                let link = NSButton(title: "Link", target: self, action: #selector(linkMention(_:)))
                link.bezelStyle = .push
                link.controlSize = .small
                link.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                link.tag = i
                let top = NSStackView(views: [title, link])
                top.spacing = 8
                let context = NSTextField(wrappingLabelWithString: "")
                context.attributedStringValue = Self.highlighted(m.context, m.text)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let col = NSStackView(views: [top, context])
                col.orientation = .vertical
                col.alignment = .leading
                col.spacing = 2
                stack.addArrangedSubview(col)
                context.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(10, after: col)
            }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 2000).priority = .defaultLow
        return box
    }

    private func header(_ text: String, detail: String?) -> NSView {
        let label = NSTextField(labelWithString: text.uppercased())
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        guard let detail else { return label }
        let d = NSTextField(labelWithString: detail)
        d.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        d.textColor = .tertiaryLabelColor
        return NSStackView(views: [label, d])
    }

    private func linkButton(_ title: String, id: String, small: Bool) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(openPage(_:)))
        b.isBordered = false
        b.identifier = NSUserInterfaceItemIdentifier(id)
        b.font = small ? .systemFont(ofSize: NSFont.smallSystemFontSize) : .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        b.contentTintColor = small ? .tertiaryLabelColor : .labelColor
        if small { b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.tertiaryLabelColor, .font: b.font!]) }
        return b
    }

    @objc private func openPage(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpenPage?(id) }
    }

    /// The context line with the mention in the label color, the rest secondary.
    static func highlighted(_ context: String, _ text: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let out = NSMutableAttributedString(string: context, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: font])
        let r = (context as NSString).range(of: text, options: .caseInsensitive)
        if r.location != NSNotFound {
            out.addAttributes([.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)], range: r)
        }
        return out
    }

    @objc private func linkMention(_ sender: NSButton) {
        guard mentions.indices.contains(sender.tag) else { return }
        sender.isEnabled = false
        onLinkMention?(mentions[sender.tag])
    }

    @objc private func toggleRow(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let done = sender.state == .on
        Task { try? await App.store.setRowDone(id, done) }
    }

    @objc private func toggle(_ sender: NSButton) {
        guard let parts = sender.identifier?.rawValue.split(separator: "\n"), parts.count == 2, let line = Int(parts[1]) else { return }
        let id = String(parts[0])
        Task { try? await App.store.toggleTask(id, line: line) }
    }
}

extension EditorViewController: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewURL == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { previewURL as NSURL? }
}
