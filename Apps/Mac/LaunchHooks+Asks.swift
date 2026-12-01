import AppKit
import BitKit

extension LaunchHooks {
    /// `-BitShow quicksave` (asks-1): Open Quickly never saves a search by accident.
    /// A query with no match, then ↩: no saved search is made and the panel stays.
    /// A query with a match, then ↩: the page opens. ↑ onto Save Search, then ↩:
    /// one is made. Logged as `BITCHECK quicksave:` ending in `PASS` or `FAIL n`, then quits.
    static func quickSaveCheck(_ wc: MainWindowController) {
        let qo = QuickOpenController.shared
        func log(_ s: String) { benchLog("BITCHECK quicksave: \(s)") }
        func saved() -> Int { App.store.summaries().filter { $0.kind == .search }.count }
        func query(_ q: String) async {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                qo.searchCompleted = { qo.searchCompleted = nil; done.resume() }
                qo.setQueryForBench(q)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
        func settle() async { try? await Task.sleep(for: .milliseconds(600)) }
        Task { @MainActor in
            await settle()
            var failures = 0
            let before = saved()
            log("saved searches before \(before)")

            // 1. No match: only Save Search is listed, nothing is selected, ↩ does nothing.
            qo.show(for: wc)
            await query("zqxj nothing matches this")
            log("no match: selected \(qo.selectionForCheck)")
            if !qo.selectionForCheck.hasPrefix("none") { failures += 1 }
            qo.sendCommandForCheck(#selector(NSResponder.insertNewline(_:)))
            await settle()
            log("no match, return: saved searches \(saved() - before) new, panel shown \(qo.isShownForCheck)")
            if saved() != before { failures += 1 }
            if !qo.isShownForCheck { failures += 1 }

            // 2. A title match: the page is selected and ↩ opens it.
            let target = App.store.summaries().first { $0.title == SampleDocuments.Titles.typography }
            if let target {
                await query(target.displayTitle)
                log("match \"\(target.displayTitle)\": selected \(qo.selectionForCheck)")
                if !qo.selectionForCheck.hasPrefix("page:") { failures += 1 }
                qo.sendCommandForCheck(#selector(NSResponder.insertNewline(_:)))
                await settle()
                let opened = wc.pageId.flatMap { App.store.summary($0)?.displayTitle } ?? "-"
                log("match, return: opened \"\(opened)\", saved searches \(saved() - before) new")
                if saved() != before || opened != target.displayTitle { failures += 1 }
            } else {
                log("no sample page to match"); failures += 1
            }

            // 3. ↑ from no selection reaches Save Search (the last row); ↩ then saves.
            qo.show(for: wc)
            await query("zqxj nothing matches this")
            qo.sendCommandForCheck(#selector(NSResponder.moveUp(_:)))
            log("up: selected \(qo.selectionForCheck)")
            if !qo.selectionForCheck.hasPrefix("save") { failures += 1 }
            qo.sendCommandForCheck(#selector(NSResponder.insertNewline(_:)))
            await settle()
            log("save row, return: saved searches \(saved() - before) new")
            if saved() != before + 1 { failures += 1 }

            log(failures == 0 ? "PASS" : "FAIL \(failures)")
            NSApp.terminate(nil)
        }
    }
}
