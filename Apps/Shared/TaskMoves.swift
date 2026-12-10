import Foundation
import BitKit
#if canImport(UIKit)
import UIKit
#endif

/// Tasks' date changes, one path for both apps: Reschedule (menus, swipes,
/// the date picker), a drop on a day, Remove Date and Overdue's Move to Today.
/// Every write goes through one queue, in order (an undo never lands before
/// the move it undoes). Each change is undoable ("Undo Reschedule"): a task
/// line gets back exactly the text it had (`Store.revert`, which leaves a line
/// alone that was edited since), a collection row its date.
@MainActor
enum TaskMoves {
    /// Moves `items` to `due`, skipping any that has it already or can't take it (`TaskDue.changes`).
    static func move(_ items: [TaskItem], to due: TaskDue, undoManager: UndoManager?) {
        let moving = items.filter(due.changes)
        guard !moving.isEmpty else { return }
        let done = Steps()
        enqueue {
            for item in moving {
                do {
                    if item.isRow {
                        try await App.store.reschedule(item, to: due.iso)
                        var moved = item
                        moved.due = due.iso
                        done.list.append(.row(moved, back: item.due))
                    } else if let edit = try await App.store.reschedule(item, to: due.iso) {
                        done.list.append(.line(edit))
                    }
                } catch {
                    failed()
                }
            }
        }
        registerUndo(of: done, undoManager)
    }

    /// Whether moving `items` to `due` would change any of them (a menu item's or a drop's validation).
    static func canMove(_ items: [TaskItem], to due: TaskDue) -> Bool { items.contains(where: due.changes) }

    // MARK: - Undo

    /// A change as written: a line's exact edit, or a row moved (and the date it had).
    private enum Step {
        case line(TaskLineEdit)
        case row(TaskItem, back: String?)
    }

    /// The steps of one move, filled in as its writes land (after the undo is registered).
    private final class Steps {
        var list: [Step] = []
    }

    /// Undo (and Redo, the undo of an undo): takes each step back, last first, once the writes before it landed.
    private static func registerUndo(of done: Steps, _ undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: App.store) { _ in
            MainActor.assumeIsolated {
                let redo = Steps()
                enqueue {
                    for step in done.list.reversed() {
                        do {
                            switch step {
                            case .line(let edit):
                                if let back = try await App.store.revert(edit) { redo.list.append(.line(back)) }
                            case .row(let item, let back):
                                try await App.store.reschedule(item, to: back)
                                var moved = item
                                moved.due = back
                                redo.list.append(.row(moved, back: item.due))
                            }
                        } catch {
                            failed()
                        }
                    }
                }
                registerUndo(of: redo, undoManager)
            }
        }
        undoManager.setActionName("Reschedule")
    }

    // MARK: - The queue

    private static var lastWrite: Task<Void, Never>?

    private static func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            await work()
        }
    }

    private static func failed() {
        #if os(iOS)
        Haptics.error()
        #endif
    }
}
