import UIKit
import BitKit

/// Reschedule on iPhone (TOP 30 item 13): the shared choices
/// (`Reschedule.choices`) as a submenu, swipes and a date sheet; the move is
/// `TaskMoves` (a task line's `@date`, or a row's date column; undoable).
@MainActor
enum TaskReschedule {
    static func reschedule(_ task: TaskItem, to due: TaskDue) {
        TaskMoves.move([task], to: due, undoManager: PageUndo.manager)
    }

    /// The Reschedule submenu (Tasks rows): Today, Tomorrow, Next Week, Pick Date…, Remove Date.
    static func menu(for task: TaskItem, from vc: UIViewController) -> UIMenu {
        var items: [UIMenuElement] = Reschedule.choices().filter { $0.iso != task.due }.map { c in
            UIAction(title: c.title, image: UIImage(systemName: c.symbol)) { _ in reschedule(task, to: .on(c.iso)) }
        }
        items.append(UIAction(title: "Pick Date…", image: UIImage(systemName: "calendar")) { [weak vc] _ in
            pickDate(for: task, from: vc)
        })
        if TaskDue.none.changes(task) {
            items.append(UIAction(title: "Remove Date", image: UIImage(systemName: "calendar.badge.minus")) { _ in reschedule(task, to: .none) })
        }
        return UIMenu(title: "Reschedule", image: UIImage(systemName: "calendar.badge.clock"), children: items)
    }

    static func pickDate(for task: TaskItem, from vc: UIViewController?) {
        let sheet = DateSheet(iso: task.due) { iso in
            guard let iso else { return }
            reschedule(task, to: .on(iso))
        }
        sheet.title = "Reschedule"
        sheet.clearsValue = false
        vc?.presentFitting(sheet)
    }
}
