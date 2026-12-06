import AppKit
import BitKit

/// Parity checks on a `-BitSeed` store (no clicks, no system events), logged as `BITCHECK parity:`.
extension LaunchHooks {
    /// `-BitShow subpages`: the open page's subpage rows, then the first row with subpages opened in place.
    /// `-BitShow trashundo`: trashes a subpage of the open page, then the open page itself; after each,
    /// Edit ▸ Undo's title and what Undo brings back.
    /// `-BitShow newtask`: File ▸ New Task; the open page, its last line and Undo's title.
    /// `-BitShow pagemenu`: the page menu a subpage row and a saved search's row show.
    static func showParity(_ what: String, in wc: MainWindowController) -> Bool {
        func log(_ s: String) { benchLog("BITCHECK parity: \(s)") }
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
        default:
            return false
        }
    }
}
