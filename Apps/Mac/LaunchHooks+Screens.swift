import AppKit
import BitKit

/// Screens held still for screenshots of work in progress: `-BitShow tasks:tick` (Tasks, a task
/// added and one ticked) and `-BitShow copylink[:copied|:toast]` (the link copy component).
extension LaunchHooks {
    static func showScreen(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "tasks:tick":
            Task { @MainActor in await tasksTick(in: wc) }
            return true
        case "tasks:drag":
            Task { @MainActor in await tasksDrag(in: wc) }
            return true
        case "tasks:linger":
            Task { @MainActor in await tasksLinger(in: wc) }
            return true
        case "copylink", "copylink:copied", "copylink:toast":
            // The link copy component, for screenshots: the Aa popover's link capsule as for a shared
            // page (`:copied`: right after a click), or the pill a menu's Copy Page Link shows (`:toast`).
            Task { @MainActor in
                await RenderChecks.settle(wc, 500)
                if what.hasSuffix(":toast") {
                    CopyToast.staysForChecks = true
                    return wc.copyPageLink(nil)
                }
                wc.showPageSettings(nil)
                await RenderChecks.settle(wc, 600)
                wc.editor.pageSettingsForChecks?.showLinkForChecks(copied: what.hasSuffix(":copied"))
            }
            return true
        default:
            return false
        }
    }

    /// `-BitShow tasks:linger` (for a screen recording): Tasks opened, three tasks ticked half a
    /// second apart; they stay, ticked, until the pause after the last tick ends, then leave
    /// together (`BITCHECK linger:` logs the rows over time).
    private static func tasksLinger(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK linger: \(s)") }
        wc.open(.tasks)
        await RenderChecks.settle(wc, 2500)
        let tasks = wc.content.tasks
        let start = ContinuousClock.now
        func ticked() -> Int { tasks.checkRowTitles().filter { $0.hasPrefix("[x]") }.count }
        for _ in 0..<3 {
            tasks.checkTickFirst()
            await RenderChecks.settle(wc, 500)
            log("t=\(start.duration(to: .now)) ticked rows shown: \(ticked())")
        }
        for _ in 0..<8 {
            await RenderChecks.settle(wc, 500)
            log("t=\(start.duration(to: .now)) ticked rows shown: \(ticked())")
        }
        RenderChecks.finish(wc)
    }

    /// `-BitShow tasks:drag`: Tasks opened; while a drag is on, every day of the coming week shows
    /// (an empty one with room to drop); a task dropped on Tomorrow's header shows under Tomorrow,
    /// and Undo takes it back. The drag's look stays for the capture, Tomorrow lit (`BITCHECK drag:`).
    private static func tasksDrag(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK drag: \(s)") }
        wc.open(.tasks)
        await RenderChecks.settle(wc, 1200)
        let tasks = wc.content.tasks
        let today = DailyNotes.today()
        let tomorrow = TaskSection.day(DailyNotes.adding(days: 1, to: today))
        let headers = { tasks.checkRowTitles().filter { !$0.hasPrefix("[") && $0 != "+" && $0 != "-" } }
        let before = headers()
        tasks.checkDragState(true)
        await RenderChecks.settle(wc, 500)
        let during = headers()
        let days = (1...TaskSection.daysAhead).map { TaskWording.title(.day(DailyNotes.adding(days: $0, to: today)), today: today) }
        let allDays = days.allSatisfy { d in during.contains { $0.hasPrefix(d + " ") } }
        func under(_ title: String) -> Bool {
            let rows = tasks.checkRowTitles()
            let name = TaskWording.title(tomorrow, today: today)
            return rows.drop { !$0.hasPrefix(name + " ") }.dropFirst().prefix { $0.hasPrefix("[") || $0 == "-" }.contains { $0.hasPrefix("[ ] \(title) |") }
        }
        let moved = tasks.checkDropFirst(on: tomorrow)
        await RenderChecks.settle(wc, 900)
        let landed = moved.map(under) ?? false
        wc.window?.undoManager?.undo()
        await RenderChecks.settle(wc, 900)
        let undone = moved.map { !under($0) } ?? false
        tasks.checkDragState(false)
        await RenderChecks.settle(wc, 500)
        let after = headers()
        tasks.checkDragState(true, lit: tomorrow)
        await RenderChecks.settle(wc, 500)
        for row in tasks.checkRowTitles().prefix(30) { log(row) }
        log("headers before \(before), dragging \(during), after \(after)")
        let ok = allDays && landed && undone && after == before
        log("every coming day shows while dragging: \(allDays ? "yes" : "no"); \(moved ?? "nothing") dropped on Tomorrow lands there: \(landed ? "yes" : "no"); undo takes it back: \(undone ? "yes" : "no"); the empty days leave after: \(after == before ? "yes" : "no"): \(ok ? "PASS" : "FAIL 1")")
        RenderChecks.finish(wc)
    }

    /// `-BitShow tasks:tick`: Tasks opened; a task is added as its New Task row adds one and must
    /// show under Today; the first open task is ticked and stays, ticked, for the capture
    /// (`BITCHECK tasks:`).
    private static func tasksTick(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK tasks: \(s)") }
        wc.open(.tasks)
        await RenderChecks.settle(wc, 800)
        let tasks = wc.content.tasks
        let before = tasks.checkRowTitles()
        _ = try? await App.store.addTask("Typed in Tasks")
        await RenderChecks.settle(wc, 700)
        let added = tasks.checkRowTitles()
        let today = added.drop { !$0.hasPrefix("Today") }.dropFirst().prefix { $0.hasPrefix("[") }
        let landed = today.contains { $0.contains("Typed in Tasks") } && added.count == before.count + 1 + (before.contains { $0.hasPrefix("Today") } ? 0 : 1)
        TaskLinger.duration = .seconds(60)
        tasks.checkTickFirst()
        await RenderChecks.settle(wc, 600)
        let ticked = tasks.checkRowTitles()
        let stays = ticked.count == added.count && ticked.contains { $0.hasPrefix("[x]") }
        for row in ticked.prefix(12) { log(row) }
        log("a typed task shows under Today: \(landed ? "yes" : "no"); a ticked task stays, ticked: \(stays ? "yes" : "no"): \(landed && stays ? "PASS" : "FAIL 1")")
        RenderChecks.finish(wc)
    }
}
