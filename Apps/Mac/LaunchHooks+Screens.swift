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
        let today = added.drop { !$0.hasPrefix("Today") }.prefix { !$0.hasPrefix("Upcoming") }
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
