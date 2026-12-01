import UIKit
import QuartzCore
import BitKit

/// Screen-level timings for the design pass (each runs alone, from a launch):
///
/// - `-BitSeed YES -BitBench editoropen`: the first editor of the process,
///   pushed without animation: push to `viewDidLoad` done, to appeared, to
///   the first frame, then the first focus (the keyboard and the formatting
///   bar), and a second editor for comparison.
/// - `-BitSeed YES -BitBench searchdismiss`: the Library's search with a
///   query, then closed: the frames of the dismiss animation (the hitch you
///   saw on the phone shows as long frames here).
@MainActor
enum ScreenBench {
    static func editorOpen(library: LibraryViewController) async {
        let report = BenchReport()
        try? await Task.sleep(for: .seconds(1))
        // The sample page, or the one `-BitPage` names (M6-9: a page with two big embeds).
        // `-BitPage today`: today's note (its agenda, asks-2).
        let today = LaunchOptions.current.page == "today" ? try? await App.store.dailyPage(DailyNotes.today()).id : nil
        guard let id = today ?? App.page(matching: LaunchOptions.current.page ?? SampleDocuments.Titles.sample)?.id,
              let nav = library.navigationController else { benchLog("no sample page"); return }
        var runs: [[String: Any]] = []
        for run in 0..<2 {
            let t0 = CACurrentMediaTime()
            let editor = EditorViewController(pageId: id)
            editor.loadViewIfNeeded()
            let loaded = (CACurrentMediaTime() - t0) * 1000
            nav.pushViewController(editor, animated: false)
            while editor.viewIfLoaded?.window == nil, CACurrentMediaTime() - t0 < 5 { await frames(1) }
            let appeared = (CACurrentMediaTime() - t0) * 1000
            await frames(1)
            let firstFrame = (CACurrentMediaTime() - t0) * 1000
            // A daily note: the frame that draws today's agenda, which arrives after the page.
            var agendaFrame = -1.0
            if App.store.page(id)?.kind == .daily {
                while !editor.footerHasAgenda, CACurrentMediaTime() - t0 < 10 { await frames(1) }
                editor.view.layoutIfNeeded()
                await frames(1)
                if editor.footerHasAgenda { agendaFrame = (CACurrentMediaTime() - t0) * 1000 }
            }
            try? await Task.sleep(for: .milliseconds(400))
            // The first edit: the keyboard comes up and the bar shows.
            let f0 = CACurrentMediaTime()
            editor.textView.becomeFirstResponder()
            let focusMs = (CACurrentMediaTime() - f0) * 1000
            await frames(1)
            let focusFrame = (CACurrentMediaTime() - f0) * 1000
            try? await Task.sleep(for: .milliseconds(800))
            editor.textView.resignFirstResponder()
            try? await Task.sleep(for: .milliseconds(500))
            runs.append(["run": run + 1, "viewDidLoadMs": round1(loaded), "toAppearedMs": round1(appeared),
                         "toFirstFrameMs": round1(firstFrame), "toAgendaFrameMs": round1(agendaFrame),
                         "focusMs": round1(focusMs), "focusToFrameMs": round1(focusFrame)])
            benchLog("editor open \(run + 1): load \(round1(loaded)), first frame \(round1(firstFrame)), focus \(round1(focusFrame)) ms")
            nav.popViewController(animated: false)
            try? await Task.sleep(for: .milliseconds(500))
        }
        report.set("editorOpen", runs)
        report.emit()
    }

    static func searchDismiss(library: LibraryViewController) async {
        let report = BenchReport()
        try? await Task.sleep(for: .seconds(1))
        guard let search = library.navigationItem.searchController else { return }
        var runs: [[String: Any]] = []
        for run in 0..<3 {
            search.isActive = true
            try? await Task.sleep(for: .milliseconds(700))
            search.searchBar.text = LaunchOptions.current.query ?? "sync"
            try? await Task.sleep(for: .milliseconds(900))
            var stats = FrameStats()
            stats.expected = 1.0 / Double(library.view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            var last: CFTimeInterval = 0
            let t0 = CACurrentMediaTime()
            search.isActive = false
            let callMs = (CACurrentMediaTime() - t0) * 1000
            await FrameDriver().run { ts in
                if last > 0 { stats.intervals.append(ts - last) }
                last = ts
                return CACurrentMediaTime() - t0 < 0.7
            }
            var s = stats.summary
            s["run"] = run + 1
            s["deactivateCallMs"] = round1(callMs)
            runs.append(s)
            try? await Task.sleep(for: .milliseconds(500))
        }
        report.set("searchDismiss", runs)
        report.emit()
    }

    private static func frames(_ n: Int) async {
        var c = 0
        await FrameDriver().run { _ in c += 1; return c < n }
    }
}
