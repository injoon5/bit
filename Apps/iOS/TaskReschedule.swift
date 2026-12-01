import UIKit
import BitKit

/// Reschedule on iPhone (TOP 30 item 13): the shared choices
/// (`Reschedule.choices`) as a submenu, swipes and a date sheet; the move is
/// `Store.reschedule` (a task line's `@date`, or a row's date column).
@MainActor
enum TaskReschedule {
    static func reschedule(_ task: TaskItem, to iso: String) async {
        do {
            try await App.store.reschedule(task, to: iso)
        } catch {
            Haptics.error()
        }
    }

    /// The Reschedule submenu (Tasks rows): Today, Tomorrow, Next Week, Pick Date….
    static func menu(for task: TaskItem, from vc: UIViewController) -> UIMenu {
        var items: [UIMenuElement] = Reschedule.choices().filter { $0.iso != task.due }.map { c in
            UIAction(title: c.title, image: UIImage(systemName: c.symbol)) { _ in Task { await reschedule(task, to: c.iso) } }
        }
        items.append(UIAction(title: "Pick Date…", image: UIImage(systemName: "calendar")) { [weak vc] _ in
            pickDate(for: task, from: vc)
        })
        return UIMenu(title: "Reschedule", image: UIImage(systemName: "calendar.badge.clock"), children: items)
    }

    static func pickDate(for task: TaskItem, from vc: UIViewController?) {
        let sheet = DateSheet(iso: task.due) { iso in
            guard let iso else { return }
            Task { await reschedule(task, to: iso) }
        }
        sheet.title = "Reschedule"
        sheet.clearsValue = false
        vc?.presentFitting(sheet)
    }
}
