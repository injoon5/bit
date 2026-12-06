#if os(macOS)
import AppKit
#else
import UIKit
#endif
import BitKit

/// Page-level steps Undo takes back, on both apps (parity-2), named the way
/// the Edit menu names them: "Undo Move to Trash", "Undo Move Page"; nothing
/// asks "Undo / OK" first (TOP 30 item 12): the action happens, and undo is
/// one step away, as in Finder.
///
/// iPhone (shake, three-finger swipe, ⌘Z): they have their own undo manager,
/// which the page lists (Library, a collection's rows) answer with: the
/// window's also holds text steps of pages already closed, which must never
/// be undone from a list. Mac (Edit ▸ Undo, ⌘Z): the focused editor's (each
/// pane's text owns its undo, cleared when it opens a page), else the window's,
/// so the step is registered once the window has left a trashed page.
///
/// Each step is registered at once (an undo registered after an `await`
/// would land on the wrong stack); the store work follows.
@MainActor
enum PageUndo {
    static let manager: UndoManager = {
        let m = UndoManager()
        m.levelsOfUndo = 20
        return m
    }()

    /// Moves the page to the Trash; Undo restores it (and Redo trashes it again).
    static func trash(_ id: String, undoManager: UndoManager? = PageUndo.manager) {
        let step = Step()
        register(undoManager, step, name: "Move to Trash") { um in restore(id, undoManager: um) }
        Task { @MainActor in
            do { try await App.store.trash(id) } catch {
                undoManager?.removeAllActions(withTarget: step)
                failed()
            }
        }
    }

    private static func restore(_ id: String, undoManager: UndoManager) {
        register(undoManager, Step(), name: "Move to Trash") { um in trash(id, undoManager: um) }
        Task { try? await App.store.restore(id) }
    }

    /// Moves a page (Library or sidebar drag, Move To) and registers the move
    /// back to where it was. A refused move (into its own subpage) plays the
    /// error haptic (the Mac beeps) and ends false.
    @discardableResult
    static func move(_ id: String, toParent parent: String?, index: Int, undoManager: UndoManager? = PageUndo.manager) -> Task<Bool, Never> {
        let tree = PageTree(App.store.summaries())
        let oldParent = tree.all[id]?.parentId.flatMap { tree.all[$0] != nil ? $0 : nil }
        let siblings = oldParent.flatMap { tree.node($0)?.children } ?? tree.roots
        let oldIndex = siblings.firstIndex { $0.id == id } ?? 0
        let step = Step()
        register(undoManager, step, name: "Move Page") { um in move(id, toParent: oldParent, index: oldIndex, undoManager: um) }
        return Task { @MainActor in
            do {
                try await App.store.move(id, toParent: parent, index: index)
                return true
            } catch {
                undoManager?.removeAllActions(withTarget: step)
                failed()
                return false
            }
        }
    }

    private static func failed() {
        #if os(macOS)
        NSSound.beep()
        #else
        Haptics.error()
        #endif
    }

    /// One registration's target, so a failed action can take back just its step.
    private final class Step {}

    private static func register(_ undoManager: UndoManager?, _ step: Step, name: String,
                                 _ handler: @escaping @MainActor (UndoManager) -> Void) {
        guard let undoManager else { return }
        // The handler holds the step (an undo manager doesn't keep its targets).
        undoManager.registerUndo(withTarget: step) { [weak undoManager, step] _ in
            _ = step
            MainActor.assumeIsolated { if let undoManager { handler(undoManager) } }
        }
        undoManager.setActionName(name)
    }
}
