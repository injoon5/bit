import UIKit
import BitKit
import BitTextKit

/// What a test launch does on the iPhone (benchmarks, the sample PDF export,
/// screenshots), decided in one place from `LaunchOptions`, once per process.
/// Every flag is in tools/README.md.
enum LaunchHooks {
    private static var options: LaunchOptions { .current }
    private static var started = false
    private static var shown = false

    /// Before the usual first screen. True when a benchmark or the export
    /// takes the launch over (the usual first screen then doesn't open).
    static func start(library: LibraryViewController) async -> Bool {
        guard !started else { return false }
        started = true
        let o = options
        if o.startsSync, let arg = o.sharePage { LaunchShare.run(arg) }
        // `journal` measures the journal stream (5-1).
        if o.bench.contains("journal") {
            await JournalBench(library: library).run()
            return true
        }
        // `collection` measures the "Big collection" screen (M4).
        if o.bench.contains("collection") {
            await CollectionBench(library: library).run()
            return true
        }
        // `editoropen` and `searchdismiss` time those two screens (design pass).
        if o.bench.contains("editoropen") {
            await ScreenBench.editorOpen(library: library)
            return true
        }
        if o.bench.contains("searchdismiss") {
            await ScreenBench.searchDismiss(library: library)
            return true
        }
        // `pagescroll` measures the page `-BitPage` names (after the usual
        // launch, see `afterLaunch`); the other benchmarks and the export use the
        // sample text, detached from today's page as on the Mac.
        guard (!o.bench.isEmpty && !o.bench.contains("pagescroll")) || o.exportPDF != nil,
              let today = try? await App.store.dailyPage(DailyNotes.today()) else { return false }
        let editor = EditorViewController(pageId: today.id)
        library.navigationController?.pushViewController(editor, animated: false)
        editor.loadDetached(SampleDocuments.editorSample)
        if let path = o.exportPDF {
            Task { await SamplePDFs.export(to: path, template: o.template, font: o.font ?? .newYork) }
        }
        if !o.bench.isEmpty { runBench(on: editor) }
        return true
    }

    /// Every editor, once its page is loaded: `-BitFont` until the page's own
    /// settings change.
    static func configure(_ editor: EditorViewController) {
        if let font = options.font { editor.setFont(font) }
    }

    /// After the usual first screen opened: `-BitBench pagescroll` on that
    /// page, then `-BitShow`.
    static func afterLaunch(library: LibraryViewController, window: UIWindow) async {
        guard !shown else { return }
        shown = true
        let o = options
        if !o.bench.isEmpty, let editor = library.navigationController?.topViewController as? EditorViewController {
            runBench(on: editor)
        }
        guard let what = o.show else { return }
        if what == "propreorder" || what == "addproperty" {
            // The properties grid's sheets (M5, 3-1 / 3-2), for screenshots.
            try? await Task.sleep(for: .milliseconds(900))
            func find(_ v: UIView) -> PropertiesGridView? {
                if let g = v as? PropertiesGridView { return g }
                for s in v.subviews { if let f = find(s) { return f } }
                return nil
            }
            guard let grid = window.rootViewController.flatMap({ find($0.view) }) else { return }
            if what == "propreorder" { grid.presentReorder() } else { grid.presentAddSheet(typing: "Ta") }
        } else {
            try? await Task.sleep(for: .milliseconds(700))
            show(what, library: library)
        }
    }

    /// `-BitShow search|journal|tasks` for screenshots.
    private static func show(_ what: String, library: LibraryViewController) {
        switch what {
        case "search":
            library.navigationItem.searchController?.isActive = true
            library.navigationItem.searchController?.searchBar.text = options.query ?? "sync"
        case "journal": library.openJournal(animated: false)
        case "tasks": library.openTasks(animated: false)
        default: break
        }
    }

    /// Benchmarks start once the editor has settled. The app keeps running
    /// afterwards (`-BitQuitAfterBench` is the Mac's).
    private static func runBench(on editor: EditorViewController) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            await IOSBench(editor: editor).run(options.bench)
        }
    }
}
