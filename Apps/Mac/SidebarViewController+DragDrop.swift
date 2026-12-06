import AppKit
import BitKit
import UniformTypeIdentifiers

extension SidebarViewController {
    // MARK: - Drag and drop (reorder, nest)

    /// A page dragged: moved inside the tree (the private type), a Markdown
    /// file for Finder and Mail (a file promise), a link for a bit page (`.string`).
    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let i = item as? Item, i.kind == .page, let id = i.pageId, let s = i.summary, s.kind != .search else { return nil }
        let p = PageDragItem(fileType: (UTType("net.daringfireball.markdown") ?? .plainText).identifier, delegate: self)
        p.pageId = id
        // Pinned rows are the pinned list's, not the tree's: they drag out, but don't move in the tree.
        p.movable = !i.key.hasPrefix("pin:") && !isPinnedRow(i)
        p.link = PageLink.markdown(id: id, title: s.displayTitle)
        p.fileName = MarkdownExporter.fileName(s.displayTitle) + ".md"
        return p
    }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider as? PageDragItem)?.fileName ?? "Page.md"
    }

    /// The promise is kept on the main queue: the store and the exporter are main-actor code.
    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue { .main }

    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping ((any Error)?) -> Void) {
        let id = (provider as? PageDragItem)?.pageId ?? ""
        let file = MainActor.assumeIsolated { Export.markdownFile(id) }
        guard let file else { completionHandler(CocoaError(.fileWriteUnknown)); return }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: file, to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    /// Markdown and plain-text files from Finder.
    static func droppedTextFiles(_ info: any NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { url in UTType(filenameExtension: url.pathExtension).map { $0.conforms(to: .plainText) } ?? false }
    }

    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
                     proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        if info.draggingSource as? NSOutlineView !== outline, !Self.droppedTextFiles(info).isEmpty {
            // Files become pages: on a page (its subpages) or in Pages.
            guard let target = item as? Item, (target.kind == .section && target.key == "pages")
                    || (target.kind == .page && !target.key.hasPrefix("pin:") && target.summary?.kind != .search) else { return [] }
            return .copy
        }
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType),
              let target = item as? Item else { return [] }
        // Into the Pages section (top level) or onto/into a page of the tree.
        if target.kind == .section && target.key != "pages" { return [] }
        // Among the pinned rows at the top: the tree starts after them.
        if target.key == "pages", index >= 0, index < pinnedCount {
            outlineView.setDropItem(target, dropChildIndex: pinnedCount)
        }
        if target.kind == .page {
            guard !target.key.hasPrefix("pin:"), target.summary?.kind != .search, let tid = target.pageId else { return [] }
            if tid == id || tree.ancestors(of: tid).contains(where: { $0.id == id }) { return [] }
        } else if target.kind != .section {
            return []
        }
        return .move
    }

    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        if info.draggingSource as? NSOutlineView !== outline {
            let files = Self.droppedTextFiles(info)
            guard !files.isEmpty, let target = item as? Item else { return false }
            importFiles(files, parent: target.kind == .section ? nil : target.pageId)
            return true
        }
        guard let id = info.draggingPasteboard.string(forType: Self.pasteType), let target = item as? Item else { return false }
        let parent: String? = target.kind == .section ? nil : target.pageId
        // The rows shown are the tree's minus pinned pages (they lead Pages): place the page
        // before the shown row it was dropped above, among all its real siblings.
        let shown = target.children.filter { !isPinnedRow($0) }.compactMap(\.pageId)
        let shownAt = index < 0 ? shown.count : max(0, index - (target.key == "pages" ? pinnedCount : 0))
        var siblings = (parent.flatMap { tree.node($0)?.children } ?? tree.roots).map(\.id)
        var at = shownAt < shown.count ? (siblings.firstIndex(of: shown[shownAt]) ?? siblings.count) : siblings.count
        // The store indexes siblings without the moved page.
        if let old = siblings.firstIndex(of: id) {
            if old < at { at -= 1 }
            siblings.remove(at: old)
        }
        if parent != nil { setExpanded(target.key, true) }
        // Edit ▸ Undo moves it back.
        PageUndo.move(id, toParent: parent, index: at, undoManager: view.window?.undoManager)
        return true
    }

    /// Text files dropped on the tree: a page each: front matter
    /// becomes properties, `title:` or the file's name the title when the
    /// text has no heading first; into a collection, rows.
    func importFiles(_ urls: [URL], parent: String?) {
        Task { @MainActor in
            let ids = await MarkdownImport.run(urls, parent: parent)
            if let parent { expand(parent) }
            if let last = ids.last { onOpen?(.page(last)) }
        }
    }
}
