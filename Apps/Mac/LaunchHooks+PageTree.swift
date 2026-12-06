import AppKit
import BitKit

/// Page tree checks on a `-BitFixture` store (no clicks, no system events), logged as `BITCHECK pagetree:`.
extension LaunchHooks {
    /// `-BitShow subpages`: the open page's subpage rows, then the first row with subpages opened in place.
    /// `-BitShow trashundo`: trashes a subpage of the open page, then the open page itself; after each,
    /// Edit ▸ Undo's title and what Undo brings back.
    /// `-BitShow newtask`: File ▸ New Task; the open page, its last line and Undo's title.
    /// `-BitShow pagemenu`: the page menu a subpage row and a saved search's row show.
    /// `-BitShow sidebartree`: tree changes through the store (a rename, a new page, a reorder, a pin,
    /// moves out of, into and between open rows, a new page under a closed row, a trash),
    /// each followed by whether the sidebar's rows match its model under every open row,
    /// whether the rows it had open are still open and what is selected (`BITCHECK sidebartree:`).
    static func showPageTree(_ what: String, in wc: MainWindowController) -> Bool {
        func log(_ s: String) { benchLog("BITCHECK pagetree: \(s)") }
        func settle() async { try? await Task.sleep(for: .milliseconds(600)) }
        switch what {
        case "subpages":
            Task { @MainActor in
                await settle()
                log("subpages \(wc.editor.subpagesReport)")
                wc.editor.expandFirstSubpage()
                await settle()
                log("expanded \(wc.editor.subpagesReport)")
            }
            return true
        case "trashundo":
            Task { @MainActor in
                await settle()
                guard let open = wc.pageId, let child = App.store.summaries().first(where: { $0.parentId == open }) else {
                    return log("no subpage to trash")
                }
                wc.trash(child.id)
                await settle()
                log("trashed subpage \(child.displayTitle): trashed=\(App.store.page(child.id)?.trashedAt != nil) undo=\(wc.window?.undoManager?.undoMenuItemTitle ?? "-") rows=\(wc.editor.subpagesReport)")
                wc.window?.undoManager?.undo()
                await settle()
                log("after undo: trashed=\(App.store.page(child.id)?.trashedAt != nil) redo=\(wc.window?.undoManager?.redoMenuItemTitle ?? "-") rows=\(wc.editor.subpagesReport)")
                wc.trash(open)
                await settle()
                log("trashed open page: trashed=\(App.store.page(open)?.trashedAt != nil) now=\(wc.pageId.flatMap { App.store.summary($0)?.displayTitle } ?? "-") undo=\(wc.window?.undoManager?.undoMenuItemTitle ?? "-")")
                wc.window?.undoManager?.undo()
                await settle()
                log("after undo: trashed=\(App.store.page(open)?.trashedAt != nil)")
            }
            return true
        case "newtask":
            Task { @MainActor in
                await settle()
                wc.newTask(nil)
                await settle()
                let text = wc.editor.textView.string
                log("new task: page=\(wc.pageId.flatMap { App.store.summary($0)?.displayTitle } ?? "-") last line=\(text.components(separatedBy: "\n").last ?? "") caret=\(wc.editor.textView.selectedRange().location)/\((text as NSString).length) undo=\(wc.editor.textView.undoManager?.undoMenuItemTitle ?? "-")")
            }
            return true
        case "pagemenu":
            Task { @MainActor in
                await settle()
                guard let open = wc.pageId, let child = App.store.summaries().first(where: { $0.parentId == open }) else { return log("no subpage") }
                log("subpage menu: \(wc.sidebar.pageMenu(for: child.id)?.items.map { $0.isSeparatorItem ? "|" : $0.title } ?? [])")
                wc.sidebar.pageMenuClosed()
            }
            return true
        case "sidebartree":
            Task { @MainActor in await sidebarTree(in: wc) }
            return true
        default:
            return false
        }
    }

    private static func sidebarTree(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK sidebartree: \(s)") }
        let store = App.store
        let sidebar = wc.sidebar
        guard let a = try? await store.createPage(title: "Tree A"),
              let a1 = try? await store.createPage(title: "A1", parentId: a.id),
              let a2 = try? await store.createPage(title: "A2", parentId: a.id),
              let b = try? await store.createPage(title: "Tree B"),
              (try? await store.createPage(title: "B1", parentId: b.id)) != nil,
              let c = try? await store.createPage(title: "Tree C"),
              let c1 = try? await store.createPage(title: "C1", parentId: c.id) else { return log("couldn't make pages") }
        try? await Task.sleep(for: .milliseconds(400))
        // A and C open (A by selecting A1), B closed.
        sidebar.reveal(.page(c.id))
        sidebar.outlineView.expandItem(sidebar.outlineView.item(atRow: sidebar.outlineView.selectedRow))
        sidebar.reveal(.page(a1.id))
        try? await Task.sleep(for: .milliseconds(300))
        func report(_ step: String) async {
            try? await Task.sleep(for: .milliseconds(400))
            let rows = sidebar.visibleRowTitles()
            let pages = rows.drop { !$0.hasSuffix("Pages") }.dropFirst().filter { !$0.contains("notes") }
            let selected = sidebar.outlineView.selectedRow
            let title = selected >= 0 ? rows[selected].trimmingCharacters(in: .whitespaces) : "none"
            log("\(step): rows match the model \(sidebar.outlineMismatch() ?? "yes"); selected \(title); rows \(pages.joined(separator: " | "))")
        }
        await report("start")
        _ = try? await store.updateBody(a1.id, body: "# A1 renamed\n")
        await report("rename A1")
        let a3 = try? await store.createPage(title: "A3", parentId: a.id)
        await report("new A3 under A")
        if let a3 { try? await store.move(a3.id, toParent: a.id, index: 0) }
        await report("A3 first in A")
        try? await store.move(a2.id, toParent: nil, index: 0)
        await report("A2 to the top level")
        try? await store.move(b.id, toParent: a.id, index: 1)
        await report("B (closed) into A")
        _ = try? await store.createPage(title: "B2", parentId: b.id)
        await report("new B2 under closed B")
        if let a3 { try? await store.trash(a3.id) }
        await report("A3 to the Trash")
        try? await store.move(a.id, toParent: c.id, index: 0)
        await report("A (open, its child selected) into C")
        // Pinned pages lead Pages and aren't repeated in the tree; unpinned, they're back in place.
        try? await store.setPinned(c1.id, true)
        await report("C1 pinned (first, gone from C)")
        try? await store.setPinned(c1.id, false)
        await report("C1 unpinned (back in C)")
        log("done")
        NSApp.terminate(nil)
    }
}
