import AppKit
import Quartz
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// A markdown file from Finder (bit is the default app for `.md`): one window
/// per file, drawn by bit's own editor. It opens read-only, the file cleaned up
/// for reading (`ForeignMarkdown`: wrapped lines joined, HTML as markdown,
/// relative images and links resolved) and kept current as the file changes on
/// disk. File ▸ Edit File (⇧⌘E) shows the file's exact text in the editor
/// instead and writes each change back to it; Done returns to reading.
/// Find, Print and Export as PDF work as on a page; Import into bit makes it one.
final class MarkdownViewerController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation,
                                      NSToolbarItemValidation, NSSharingServicePickerToolbarItemDelegate, NSMenuDelegate {

    private(set) static var all: [MarkdownViewerController] = []

    private(set) var url: URL
    private var file: MarkdownFile
    private let content = MarkdownViewerViewController()
    private var textView: BitTextView { content.textView }
    private var watcher: FileWatcher?
    private(set) var isEditing = false
    /// The front matter while editing: written back in front of the editor's text.
    private var editHead = ""
    /// What this window last wrote: the change on disk it makes isn't read back in.
    private var lastWritten: String?
    private var saveTimer: Timer?
    private var missing = false

    // MARK: - Opening

    /// Opens `url` in its window (an open one comes to the front), at `anchor`'s heading.
    @discardableResult
    static func open(_ url: URL, anchor: String? = nil) -> MarkdownViewerController? {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        if let open = all.first(where: { $0.url.path == url.path }) {
            open.showWindow(nil)
            if let anchor { open.reveal(anchor: anchor) }
            return open
        }
        guard let file = MarkdownFile.read(url) else {
            let alert = NSAlert()
            alert.messageText = "“\(url.lastPathComponent)” Can’t Be Opened"
            alert.informativeText = FileManager.default.fileExists(atPath: url.path)
                ? "bit can open text files, and this one isn’t text it can read."
                : "The file isn’t there any more."
            alert.runModal()
            return nil
        }
        let viewer = MarkdownViewerController(url: url, file: file)
        all.append(viewer)
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        viewer.showWindow(nil)
        if let anchor { viewer.reveal(anchor: anchor) }
        return viewer
    }

    /// Quitting: every pending edit written first (a syllable mid-composition committed).
    static func saveAll(finishing: Bool = false) {
        for viewer in all { viewer.saveNow(finishing: finishing) }
    }

    private init(url: URL, file: MarkdownFile) {
        self.url = url
        self.file = file
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 900),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        // As the main window: the text runs under the toolbar, which matches it until you scroll.
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.tabbingMode = .automatic
        window.tabbingIdentifier = "bit-markdown"
        window.isRestorable = false
        window.contentMinSize = NSSize(width: 420, height: 320)
        super.init(window: window)
        window.delegate = self

        let split = NSSplitViewController()
        let item = NSSplitViewItem(viewController: content)
        item.addTopAlignedAccessoryViewController(SoftEdgeAccessory())
        split.addSplitViewItem(item)
        window.contentViewController = split
        window.setContentSize(NSSize(width: 860, height: 900))
        if let last = Self.all.last?.window {
            window.setFrame(last.frame, display: false)
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: last.frame.minX, y: last.frame.maxY)))
        } else {
            if !window.setFrameUsingName("BitMarkdownViewer") { window.center() }
            window.setFrameAutosaveName("BitMarkdownViewer")
        }

        let toolbar = NSToolbar(identifier: "BitMarkdownToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        content.onOpenURL = { [weak self] link in self?.follow(link) ?? false }
        content.onTextChanged = { [weak self] in self?.scheduleSave() }
        showFile()
        updateTitle()
        watch()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - The file

    private func watch() {
        watcher?.stop()
        let w = FileWatcher(url: url)
        w.onChange = { [weak self] in self?.reload() }
        w.onMove = { [weak self] moved in
            guard let self else { return }
            self.url = moved
            self.updateTitle()
        }
        watcher = w
    }

    /// The file changed on disk: shown again where the reader is.
    private func reload() {
        guard let fresh = MarkdownFile.read(url) else {
            if !missing { missing = true; updateTitle() }
            return
        }
        if missing { missing = false; updateTitle() }
        guard fresh.text != file.text else { return }
        // Never under Korean text being composed: once it is committed.
        if isEditing, textView.hasMarkedText() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.reload() }
            return
        }
        let ours = lastWritten == fresh.text
        file = fresh
        if ours { return }
        if isEditing {
            // Another app saved it while it is open here: its text wins (last write wins).
            saveTimer?.invalidate()
            saveTimer = nil
            let split = file.frontMatterSplit
            editHead = split.head
            textView.applyExternalText(split.body)
        } else {
            let (text, properties) = readingText()
            content.setProperties(properties)
            textView.applyExternalText(text)
        }
    }

    /// The text as read: bit's dialect, the front matter as a line of properties.
    private func readingText() -> (String, String) {
        // Plain text is shown as it is: joining its lines would be wrong (a log, a list).
        let bit = MarkdownFile.isMarkdown(url) ? ForeignMarkdown.bitText(file.text, file: url) : file.text
        let page = FrontMatter.page(from: bit, fallbackTitle: url.deletingPathExtension().lastPathComponent)
        let properties = page.props.filter { !$0.value.isEmpty }
            .map { "\($0.name): \($0.value.display(titles: { _ in nil }))" }.joined(separator: " · ")
        return (page.body, properties)
    }

    private func showFile() {
        if isEditing {
            let split = file.frontMatterSplit
            editHead = split.head
            content.show(split.body, editable: true)
        } else {
            let (text, properties) = readingText()
            content.setProperties(properties)
            content.show(text, editable: false)
        }
    }

    private func updateTitle() {
        guard let window else { return }
        window.title = url.lastPathComponent
        window.representedURL = url
        let folder = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        window.subtitle = missing ? "Not on disk" : isEditing ? "Editing · \(folder)" : folder
    }

    // MARK: - Editing

    private var canEdit: Bool { !missing && FileManager.default.isWritableFile(atPath: url.path) }

    /// File ▸ Edit File / Done Editing (⇧⌘E), and the toolbar's pencil.
    @objc func toggleEditing(_ sender: Any?) {
        guard isEditing || canEdit else { return NSSound.beep() }
        if isEditing { saveNow() }
        // The section being read stays in view: its heading in the other text.
        let anchor = content.headingInView()
        isEditing.toggle()
        showFile()
        if let anchor { content.reveal(anchor) }
        if isEditing { window?.makeFirstResponder(textView) }
        updateTitle()
        window?.toolbar?.validateVisibleItems()
    }

    private func scheduleSave() {
        guard isEditing else { return }
        saveTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        saveTimer = timer
    }

    /// `finishing`: the window closes or bit quits, so text being composed is committed and saved.
    func saveNow(finishing: Bool = false) {
        saveTimer?.invalidate()
        saveTimer = nil
        guard isEditing else { return }
        if textView.hasMarkedText() {
            guard finishing else { return scheduleSave() }
            textView.unmarkText()
        }
        let text = editHead + textView.string
        guard text != file.text else { return }
        do {
            try file.write(text, to: url)
            lastWritten = text
            file.text = text
        } catch {
            AppAlert.show("“\(url.lastPathComponent)” Couldn’t Be Saved", error.localizedDescription)
        }
    }

    // MARK: - Links

    /// A link in the text: another markdown file opens in its own window, `#anchor` scrolls here.
    private func follow(_ link: URL) -> Bool {
        guard link.isFileURL else { return false }
        var target = link
        let anchor = link.fragment
        if anchor != nil, var parts = URLComponents(url: link, resolvingAgainstBaseURL: false) {
            parts.fragment = nil
            target = parts.url ?? link
        }
        target = target.standardizedFileURL.resolvingSymlinksInPath()
        if target.path == url.path {
            if let anchor { reveal(anchor: anchor) }
        } else if MarkdownFile.isMarkdown(target), FileManager.default.fileExists(atPath: target.path) {
            Self.open(target, anchor: anchor)
        } else if FileManager.default.fileExists(atPath: target.path) {
            // Documents open; an app, a script or a folder is only shown in Finder.
            let type = (try? target.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            let runs = type.map { $0.conforms(to: .application) || $0.conforms(to: .executable) || $0.conforms(to: .script) || $0.conforms(to: .directory) } ?? true
            if runs || FileManager.default.isExecutableFile(atPath: target.path) && type?.conforms(to: .text) != true {
                NSWorkspace.shared.activateFileViewerSelecting([target])
            } else {
                NSWorkspace.shared.open(target)
            }
        } else {
            NSSound.beep()
        }
        return true
    }

    /// `#anchor`: the heading whose GitHub-style slug (or text) it names.
    func reveal(anchor: String) {
        let name = anchor.removingPercentEncoding ?? anchor
        let headings = PageHeadings.list(textView.string)
        let slugs = PageHeadings.slugs(headings)
        let i = slugs.firstIndex(of: name.lowercased())
            ?? headings.firstIndex { PageHeadings.slug($0.text) == PageHeadings.slug(name) }
        if let i { textView.revealLine(headings[i].line) }
    }

    // MARK: - Commands

    /// File ▸ Import into bit: the file as a new page (its local images as attachments), opened.
    @objc func importIntoBit(_ sender: Any?) {
        saveNow()
        let url = self.url
        let source = file.text
        Task { @MainActor in
            let text = await Self.pageText(source, file: url)
            guard let page = try? await App.store.importMarkdown(text, fileName: url.lastPathComponent) else { return NSSound.beep() }
            let delegate = AppDelegate.shared
            if delegate.windows.isEmpty {
                delegate.newWindow(.page(page.id))
            } else {
                let wc = delegate.current
                wc.open(.page(page.id))
                wc.window?.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// The file as a page: bit's dialect, images beside it stored as attachments (they sync),
    /// links to other files as their text.
    private static func pageText(_ source: String, file: URL) async -> String {
        var lines = ForeignMarkdown.bitText(source, file: file).components(separatedBy: "\n")
        let doc = MarkdownDocument(lines.joined(separator: "\n"))
        for (n, line) in doc.lines.enumerated() where line.style.block == .image {
            guard let src = line.style.runs.first?.payload, let local = AttachmentServices.localFile(src),
                  FileManager.default.fileExists(atPath: local.path),
                  let stored = await AttachmentServices.lines(forFiles: [local]).first,
                  let blob = stored.range(of: "](blob:") else { continue }
            // The new source, the line's own name and width kept.
            let newSource = String(stored[stored.index(after: blob.lowerBound)...].dropFirst().dropLast())
            lines[n] = lines[n].replacingOccurrences(of: "(\(src))", with: "(\(newSource))")
        }
        return ForeignMarkdown.withoutFileLinks(lines.joined(separator: "\n"))
    }

    @objc func exportPDF(_ sender: Any?) { printOrExport(.export) }
    @objc func printPage(_ sender: Any?) { printOrExport(.print) }

    private func printOrExport(_ action: PDFExport.Action) {
        saveNow()
        let text = ForeignMarkdown.withoutFileLinks(isEditing ? readingText().0 : textView.string)
        PDFExport.run(action, pageId: nil, markdown: text, font: textView.theme.font,
                      fileName: url.deletingPathExtension().lastPathComponent + ".pdf", from: window)
    }

    @objc func showInFinder(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @objc private func openWithApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? URL else { return }
        saveNow()
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleEditing(_:)):
            item.title = isEditing ? "Done Editing" : "Edit File"
            return isEditing || canEdit
        case #selector(importIntoBit(_:)): return App.isOpen && !missing
        default: return true
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == .viewerEdit {
            item.label = isEditing ? "Done" : "Edit"
            item.toolTip = isEditing ? "Done Editing" : canEdit ? "Edit File" : "You can’t change this file"
            item.image = NSImage(systemSymbolName: isEditing ? "checkmark" : "pencil", accessibilityDescription: item.label)
            return isEditing || canEdit
        }
        if item.itemIdentifier == .viewerImport { return App.isOpen && !missing }
        return true
    }

    // MARK: - Window

    func windowDidBecomeKey(_ notification: Notification) {
        if missing { watcher?.rearm(); reload() }
    }

    func windowWillClose(_ notification: Notification) {
        saveNow(finishing: true)
        watcher?.stop()
        Self.all.removeAll { $0 === self }
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, .viewerEdit, .viewerImport, .viewerOpenWith, .viewerShare]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case .viewerEdit:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Edit"
            item.paletteLabel = "Edit"
            item.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleEditing(_:))
            return item
        case .viewerImport:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Import into bit"
            item.paletteLabel = "Import into bit"
            item.toolTip = "Import into bit"
            item.image = NSImage(systemSymbolName: "tray.and.arrow.down", accessibilityDescription: "Import into bit")
            item.isBordered = true
            item.target = self
            item.action = #selector(importIntoBit(_:))
            return item
        case .viewerOpenWith:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = "Open With"
            item.paletteLabel = "Open With"
            item.toolTip = "Open With"
            item.image = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: "Open With")
            let menu = NSMenu(title: "Open With")
            menu.delegate = self
            item.menu = menu
            return item
        case .viewerShare:
            let item = NSSharingServicePickerToolbarItem(itemIdentifier: id)
            item.label = "Share"
            item.delegate = self
            return item
        default:
            return nil
        }
    }

    func items(for pickerToolbarItem: NSSharingServicePickerToolbarItem) -> [Any] {
        saveNow()
        return [url]
    }

    /// Open With: the other apps that open the file, then Show in Finder.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        var seen: Set<String> = [Bundle.main.bundleIdentifier ?? ""]
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url).filter { app in
            seen.insert(Bundle(url: app)?.bundleIdentifier ?? app.path).inserted
        }
        let named = apps.map { (url: $0, name: FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")) }
        for app in named.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            let item = menu.addItem(withTitle: app.name, action: #selector(openWithApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app.url
            let icon = NSWorkspace.shared.icon(forFile: app.url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            item.preferredImageVisibility = .visible
        }
        if !named.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Show in Finder", action: #selector(showInFinder(_:)), keyEquivalent: "").target = self
    }
}

extension NSToolbarItem.Identifier {
    static let viewerEdit = NSToolbarItem.Identifier("viewerEdit")
    static let viewerImport = NSToolbarItem.Identifier("viewerImport")
    static let viewerOpenWith = NSToolbarItem.Identifier("viewerOpenWith")
    static let viewerShare = NSToolbarItem.Identifier("viewerShare")
}

/// The viewer's text: bit's editor in a scroll view, the front matter's
/// properties under the title, attachments in Quick Look.
final class MarkdownViewerViewController: NSViewController {
    let textView: BitTextView = {
        var theme = EditorTheme.mac
        theme.font = PageDefaults.font
        theme.width = PageDefaults.width
        return BitTextView(theme: theme)
    }()
    private let scrollView = NSScrollView()
    private let properties = NSTextField(labelWithString: "")
    var onOpenURL: ((URL) -> Bool)?
    var onTextChanged: (() -> Void)?
    private var previewItems: [URL] = []
    private var previewIndex = 0

    override func loadView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        textView.frame = NSRect(x: 0, y: 0, width: 860, height: 900)
        textView.minSize = .zero
        textView.isEditable = false
        textView.allowsUndo = true
        scrollView.documentView = textView
        view = scrollView

        properties.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        properties.textColor = .secondaryLabelColor
        properties.lineBreakMode = .byTruncatingTail
        textView.callbacks.openURL = { [weak self] url in self?.onOpenURL?(url) ?? false }
        textView.callbacks.textChanged = { [weak self] in self?.onTextChanged?() }
        textView.callbacks.openAttachment = { [weak self] src in self?.quickLook(src) }
    }

    /// Loads text; read-only text is selectable (Find, Copy) but never shows its markers.
    func show(_ text: String, editable: Bool) {
        _ = view
        textView.isEditable = editable
        textView.ownsUndo = editable
        textView.load(text)
    }

    func setProperties(_ line: String) {
        _ = view
        properties.stringValue = line
        properties.toolTip = line
        textView.titleAccessory = line.isEmpty ? nil : properties
        textView.titleAccessoryHeight = line.isEmpty ? 0 : 18
    }

    // MARK: - Reading position

    /// The heading of the section at the top of the view, and which of the headings with its text it is.
    func headingInView() -> (text: String, nth: Int)? {
        let top = textView.characterIndexForInsertion(at: NSPoint(x: textView.textContainerInset.width + 20, y: scrollView.contentView.bounds.minY + 60))
        let headings = PageHeadings.list(textView.string)
        guard let h = headings.last(where: { $0.location <= top }) else { return nil }
        let nth = headings.prefix { $0.location < h.location }.filter { $0.text == h.text }.count
        return (h.text, nth)
    }

    func reveal(_ anchor: (text: String, nth: Int)) {
        let same = PageHeadings.list(textView.string).filter { $0.text == anchor.text }
        guard !same.isEmpty else { return }
        textView.revealLine(same[min(anchor.nth, same.count - 1)].line)
    }

    // MARK: - Quick Look

    private func quickLook(_ src: String) {
        guard let panel = QLPreviewPanel.shared() else { return }
        let all = textView.attachmentSources().compactMap { s in AttachmentServices.namedFile(s).map { ($0, s) } }
        guard let index = all.firstIndex(where: { $0.1 == src }) else { return }
        previewItems = all.map(\.0)
        previewIndex = index
        view.window?.makeFirstResponder(textView)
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
            panel.reloadData()
            panel.currentPreviewItemIndex = previewIndex
        }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            panel.dataSource = nil
            previewItems = []
        }
    }
}

extension MarkdownViewerViewController: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { previewItems.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewItems.indices.contains(index) ? previewItems[index] as NSURL : nil
    }
}
