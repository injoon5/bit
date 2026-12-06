import UIKit
import BitKit

/// Screens held still for screenshots of work in progress: `-BitShow tasks:tick` (Tasks, a task
/// added and one ticked) and `-BitShow copylink[:copied|:toast]` (the link copy component).
enum ScreenShow {
    static let shows: Set<String> = ["tasks:tick", "copylink", "copylink:copied", "copylink:toast"]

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
            let today = added.drop { !$0.hasPrefix("Today") }.prefix { !$0.hasPrefix("Upcoming") }
            let landed = today.contains { $0.contains("Typed in Tasks") }
            TaskLinger.duration = .seconds(60)
            tasks.checkTickFirst()
            await pause(600)
            let ticked = tasks.checkRowTitles()
            let stays = ticked.count == added.count && ticked.contains { $0.hasPrefix("[x]") }
            for row in ticked.prefix(10) { log("tasks", row) }
            log("tasks", "a typed task shows under Today: \(landed ? "yes" : "no"); a ticked task stays, ticked: \(stays ? "yes" : "no"): \(landed && stays ? "PASS" : "FAIL 1")")
        default: break
        }
    }
}
