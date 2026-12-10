import UIKit
import BitKit

/// Screens held still for screenshots of work in progress: `-BitShow tasks:tick` (Tasks, a task
/// added and one ticked) and `-BitShow copylink[:copied|:toast]` (the link copy component).
enum ScreenShow {
    static let shows: Set<String> = ["tasks:tick", "tasks:drag", "copylink", "copylink:copied", "copylink:toast"]

    static func run(_ what: String, library: LibraryViewController) async {
        func log(_ name: String, _ s: String) { LaunchHooks.check(name, s) }
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        switch what {
        case "copylink", "copylink:copied", "copylink:toast":
            // The link copy component, for screenshots: the Aa sheet's link capsule as for a shared
            // page (`:copied`: right after a tap), or the pill a menu's copy shows (`:toast`).
            guard let page = App.page(matching: Fixture.Titles.sample) else { return }
            let editor = EditorViewController(pageId: page.id)
            library.navigationController?.pushViewController(editor, animated: false)
            await pause(900)
            if what.hasSuffix(":toast") {
                CopyToast.staysForChecks = true
                return CopyToast.show("Page Link Copied", in: editor.view.window)
            }
            let sheet = PageSettingsSheet(pageId: page.id, text: editor.textView.text)
            editor.presentFitting(sheet, keepsPageLive: true)
            await pause(900)
            sheet.showLinkForChecks(copied: what.hasSuffix(":copied"))
        case "tasks:tick":
            // Tasks opened; a task added as its New Task row adds one must show under Today; the
            // first open task is ticked and stays, ticked, for the capture (`BITCHECK tasks:`).
            library.openTasks(animated: false)
            await pause(900)
            guard let tasks = library.navigationController?.topViewController as? TasksViewController else { return log("tasks", "Tasks didn't open: FAIL 1") }
            _ = try? await App.store.addTask("Typed in Tasks")
            await pause(800)
            let added = tasks.checkRowTitles()
            let today = added.drop { !$0.hasPrefix("Today") }.dropFirst().prefix { $0.hasPrefix("[") }
            let landed = today.contains { $0.contains("Typed in Tasks") }
            TaskLinger.duration = .seconds(60)
            tasks.checkTickFirst()
            await pause(600)
            let ticked = tasks.checkRowTitles()
            let stays = ticked.count == added.count && ticked.contains { $0.hasPrefix("[x]") }
            for row in ticked.prefix(10) { log("tasks", row) }
            log("tasks", "a typed task shows under Today: \(landed ? "yes" : "no"); a ticked task stays, ticked: \(stays ? "yes" : "no"): \(landed && stays ? "PASS" : "FAIL 1")")
        case "tasks:drag":
            // While a drag is on, every day of the coming week shows; a task dropped on Tomorrow
            // shows under Tomorrow, and Undo takes it back. The drag's look stays for the capture.
            library.openTasks(animated: false)
            await pause(900)
            guard let tasks = library.navigationController?.topViewController as? TasksViewController else { return log("drag", "Tasks didn't open: FAIL 1") }
            let today = DailyNotes.today()
            let tomorrow = TaskSection.day(DailyNotes.adding(days: 1, to: today))
            let name = TaskWording.title(tomorrow, today: today)
            func under(_ title: String) -> Bool {
                tasks.checkRowTitles().drop { !$0.hasPrefix(name + " ") }.dropFirst().prefix { $0.hasPrefix("[") }.contains { $0.hasPrefix("[ ] \(title) |") }
            }
            tasks.checkDragState(true)
            await pause(500)
            let days = (1...TaskSection.daysAhead).map { TaskWording.title(.day(DailyNotes.adding(days: $0, to: today)), today: today) }
            let allDays = days.allSatisfy { d in tasks.checkRowTitles().contains { $0.hasPrefix(d + " ") } }
            let moved = tasks.checkDropFirst(on: tomorrow)
            await pause(900)
            let landed = moved.map(under) ?? false
            PageUndo.manager.undo()
            await pause(900)
            let undone = moved.map { !under($0) } ?? false
            tasks.checkScroll(to: tomorrow)
            await pause(400)
            for row in tasks.checkRowTitles().prefix(12) { log("drag", row) }
            let ok = allDays && landed && undone
            log("drag", "every coming day shows while dragging: \(allDays ? "yes" : "no"); \(moved ?? "nothing") dropped on Tomorrow lands there: \(landed ? "yes" : "no"); undo takes it back: \(undone ? "yes" : "no"): \(ok ? "PASS" : "FAIL 1")")
        default: break
        }
    }
}
