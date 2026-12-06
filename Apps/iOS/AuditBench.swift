import UIKit
import QuartzCore
import Darwin
import BitKit
import BitTextKit

/// The optimization audit's iPhone benches, each run
/// alone from a launch on a scratch store:
///
/// - `-BitBench launch [-BitPage long|sample]`: process start (the kernel's
///   start time, so dyld and `main` count) to the first frame of the first
///   screen (the page's editor, or the Library), and the footprint then.
/// - `-BitFixturePages 5000 -BitBench search`: the Library search on the vault:
///   activating the field (the page tree is read then), then per query (Latin,
///   a short Latin term, two words, Korean, Korean without its spaces, 초성,
///   `#tag`) the store's search, with the title fuzzy match, and the results
///   list's whole update (search, snapshot, layout); then a word typed key by key.
/// - `-BitFixture YES -BitFixturePages 5000 -BitBench memory`: the footprint at launch,
///   then after opening the 50 longest pages one after another (pushed, drawn,
///   popped), and after a 3 s settle.
@MainActor
enum AuditBench {
    // MARK: - Launch

    static func launch(library: LibraryViewController) async {
        let report = BenchReport()
        let nav = library.navigationController
        let top = nav?.topViewController
        let t0 = CACurrentMediaTime()
        while top?.viewIfLoaded?.window == nil, CACurrentMediaTime() - t0 < 5 { await frames(1) }
        await frames(1)
        let now = Date().timeIntervalSince1970
        let ms = (now - processStart()) * 1000
        var screen = top.map { String(describing: type(of: $0)) } ?? "none"
        if let editor = top as? EditorViewController { screen += " (\((editor.textView.text as NSString).length) chars)" }
        report.set("launch", ["screen": screen, "processStartToFirstFrameMs": oneDecimal(ms), "footprintMB": oneDecimal(footprintMB())])
        benchLog("launch: \(screen) first frame \(oneDecimal(ms)) ms after process start")
        report.emit()
    }

    // MARK: - Search

    static func search(library: LibraryViewController) async {
        let report = BenchReport()
        try? await Task.sleep(for: .seconds(1))
        let pages = App.store.summaries().count
        guard let search = library.navigationItem.searchController,
              let results = search.searchResultsController as? SearchResultsViewController else { benchLog("no search"); return }
        try? await Task.sleep(for: .milliseconds(500))
        // Activating reads the page tree (every summary) once.
        let a0 = CACurrentMediaTime()
        search.isActive = true
        let activateCallMs = (CACurrentMediaTime() - a0) * 1000
        await frames(1)
        let activateFrameMs = (CACurrentMediaTime() - a0) * 1000
        try? await Task.sleep(for: .milliseconds(800))
        let s0 = CACurrentMediaTime()
        let summaries = App.store.summaries()
        let summariesMs = (CACurrentMediaTime() - s0) * 1000
        let tree = PageTree(summaries)
        let treeMs = (CACurrentMediaTime() - s0) * 1000
        // The vault's terms (`Fixture.Options.pages`): one in seven pages has "lantern" / "등불".
        let queries: [(String, String)] = [("latin", "lantern"), ("latinShort", "le"), ("latinTwoWords", "lantern notes"),
                                           ("korean", "등불"), ("koreanNoSpaces", "커피를마시고"), ("choseong", "ㄷㅂ"), ("tag", "#travel")]
        var rows: [[String: Any]] = []
        for (name, q) in queries {
            search.searchBar.text = q
            try? await Task.sleep(for: .milliseconds(400))
            var storeMs: [Double] = [], fullMs: [Double] = [], uiMs: [Double] = [], allMs: [Double] = []
            var count = 0
            for _ in 0..<5 {
                let t0 = CACurrentMediaTime()
                count = App.store.search(q).count
                storeMs.append((CACurrentMediaTime() - t0) * 1000)
                let t1 = CACurrentMediaTime()
                _ = PageSearch.results(query: q, tree: tree) { [] }
                fullMs.append((CACurrentMediaTime() - t1) * 1000)
                // listUpdateMs: the main thread's part; toAllResultsMs: until the full-text hits are shown too.
                let t2 = CACurrentMediaTime()
                var done = false
                results.run(q) { done = true }
                results.collectionView.layoutIfNeeded()
                CATransaction.flush()
                uiMs.append((CACurrentMediaTime() - t2) * 1000)
                while !done, CACurrentMediaTime() - t2 < 2 { try? await Task.sleep(for: .milliseconds(1)) }
                results.collectionView.layoutIfNeeded()
                CATransaction.flush()
                allMs.append((CACurrentMediaTime() - t2) * 1000)
            }
            rows.append(["name": name, "query": q, "storeResults": count, "storeSearchMs": spread(storeMs),
                         "withTitleFuzzyMs": spread(fullMs), "listUpdateMs": spread(uiMs), "toAllResultsMs": spread(allMs)])
            benchLog("search \(name) “\(q)”: list update \(spread(uiMs)["median"] ?? 0) ms, \(count) store results")
        }
        // Typing a word: each key updates the field (the full search waits for a pause, 0.12 s).
        search.searchBar.text = ""
        try? await Task.sleep(for: .milliseconds(400))
        var keyMs: [Double] = []
        for prefix in ["l", "la", "lan", "lant", "lante", "lanter", "lantern"] {
            let t0 = CACurrentMediaTime()
            search.searchBar.text = prefix
            results.updateSearchResults(for: search)
            keyMs.append((CACurrentMediaTime() - t0) * 1000)
            await frames(1)
        }
        search.isActive = false
        report.set("search", ["pages": pages, "activateCallMs": oneDecimal(activateCallMs),
                              "activateToFrameMs": oneDecimal(activateFrameMs), "summariesMs": oneDecimal(summariesMs), "pageTreeMs": oneDecimal(treeMs),
                              "queries": rows, "keystrokeMs": keyMs.map(oneDecimal)])
        report.emit()
    }

    // MARK: - Memory

    static func memory(library: LibraryViewController) async {
        let report = BenchReport()
        try? await Task.sleep(for: .seconds(2))
        guard let nav = library.navigationController else { return }
        let atLaunch = footprintMB()
        // Pages with text, the longest first (the long note and the samples on a `-BitFixture` store).
        let pages = App.store.summaries().filter { $0.kind == .note }
            .sorted { (App.store.page($0.id)?.body.count ?? 0) > (App.store.page($1.id)?.body.count ?? 0) }.prefix(50)
        var steps: [[String: Any]] = []
        for (i, s) in pages.enumerated() {
            let vc = PageRouter.controller(for: s.id)
            nav.pushViewController(vc, animated: false)
            await frames(3)
            try? await Task.sleep(for: .milliseconds(150))
            nav.popViewController(animated: false)
            await frames(1)
            if (i + 1) % 10 == 0 { steps.append(["opened": i + 1, "footprintMB": oneDecimal(footprintMB())]) }
        }
        let afterOpening = footprintMB()
        try? await Task.sleep(for: .seconds(3))
        report.set("memory", ["pages": pages.count, "atLaunchMB": oneDecimal(atLaunch), "afterOpeningMB": oneDecimal(afterOpening),
                              "afterSettleMB": oneDecimal(footprintMB()), "steps": steps])
        benchLog("memory: \(oneDecimal(atLaunch)) → \(oneDecimal(footprintMB())) MB after \(pages.count) pages")
        report.emit()
    }

    // MARK: - Helpers

    /// When the kernel started this process (seconds since 1970).
    static func processStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let t = info.kp_proc.p_un.__p_starttime
        return Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000
    }

    /// The physical footprint (what Xcode's memory gauge and `vmmap` show), in MB.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func spread(_ ms: [Double]) -> [String: Double] {
        let s = ms.sorted()
        return ["median": oneDecimal(s[s.count / 2]), "min": oneDecimal(s.first ?? 0), "max": oneDecimal(s.last ?? 0)]
    }

    static func frames(_ n: Int) async {
        var c = 0
        await FrameDriver().run { _ in c += 1; return c < n }
    }
}
