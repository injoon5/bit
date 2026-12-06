import UIKit
import BitKit
import BitTextKit

/// What a test launch does on the iPhone (benchmarks, the sample PDF export,
/// screenshots), decided in one place from `LaunchOptions`, once per process.
/// Every flag is documented in `LaunchOptions`.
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
        // `journal` measures the journal stream.
        if o.bench.contains("journal") {
            await JournalBench(library: library).run()
            return true
        }
        // `collection` measures the "Big collection" screen.
        if o.bench.contains("collection") {
            await CollectionBench(library: library).run()
            return true
        }
        // `editoropen` and `searchdismiss` time those two screens.
        if o.bench.contains("editoropen") {
            await ScreenBench.editorOpen(library: library)
            return true
        }
        if o.bench.contains("searchdismiss") {
            await ScreenBench.searchDismiss(library: library)
            return true
        }
        // `search` and `memory` on 5,000 pages; `launch` runs after the first screen.
        if o.bench.contains("search") {
            await AuditBench.search(library: library)
            return true
        }
        if o.bench.contains("memory") {
            await AuditBench.memory(library: library)
            return true
        }
        // `pagescroll` measures the page `-BitPage` names (after the usual
        // launch, see `afterLaunch`); the other benchmarks and the export use the
        // sample text, detached from today's page as on the Mac.
        guard (!o.bench.isEmpty && !o.bench.contains("pagescroll") && !o.bench.contains("launch")) || o.exportPDF != nil,
              let today = try? await App.store.dailyPage(DailyNotes.today()) else { return false }
        let editor = EditorViewController(pageId: today.id)
        library.navigationController?.pushViewController(editor, animated: false)
        editor.loadDetached(Fixture.Documents.editorSample)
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
        if o.bench.contains("launch") { return await AuditBench.launch(library: library) }
        if !o.bench.isEmpty, let editor = library.navigationController?.topViewController as? EditorViewController {
            runBench(on: editor)
        }
        // `-BitCaretAfter <text>` (as on the Mac): the caret after that text on the open page,
        // the keyboard up, for screenshots of what shows at the caret.
        if let needle = o.caretAfter, let editor = library.navigationController?.topViewController as? EditorViewController {
            try? await Task.sleep(for: .milliseconds(700))
            let found = (editor.textView.text as NSString).range(of: needle)
            if found.location != NSNotFound {
                let caret = NSRange(location: NSMaxRange(found), length: 0)
                editor.textView.becomeFirstResponder()
                editor.textView.selectedRange = caret
                editor.textView.scrollRangeToVisible(caret)
            }
        }
        guard let what = o.show else { return }
        if what == "propreorder" || what == "addproperty" {
            // The properties grid's sheets, for screenshots.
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
        case "undo": Task { await checkUndo(library) }
        case "collectionfind": Task { await checkCollectionFind(library) }
        case let w where CollectionShow.shows.contains(w): Task { await CollectionShow.run(w, library: library) }
        case let w where EditorShow.shows.contains(w): Task { await EditorShow.run(w, library: library) }
        case let w where HandoffShow.shows.contains(w): Task { await HandoffShow.run(w, library: library) }
        case let w where RenderShow.shows.contains(w): Task { await RenderShow.run(w, library: library) }
        case let w where SheetShow.handles(w): Task { await SheetShow.run(w, library: library) }
        case let w where ScreenShow.shows.contains(w): Task { await ScreenShow.run(w, library: library) }
        default: break
        }
    }

    /// `-BitShow collectionfind`: a collection page's ⋯ ▸ Find in Page, without
    /// gestures; logs whether the find navigator shows (`BITCHECK collectionfind:`).
    private static func checkCollectionFind(_ library: LibraryViewController) async {
        func log(_ s: String) { FileHandle.standardError.write(Data("BITCHECK collectionfind: \(s)\n".utf8)) }
        guard let c = App.store.summaries().first(where: { $0.kind == .collection }) else { return log("no collection") }
        let vc = CollectionViewController(collectionId: c.id)
        library.navigationController?.pushViewController(vc, animated: false)
        try? await Task.sleep(for: .milliseconds(800))
        vc.findInPage()
        try? await Task.sleep(for: .milliseconds(800))
        log("\(c.displayTitle): navigator visible \(vc.textView.findInteraction?.isFindNavigatorVisible ?? false)")
    }

    /// `-BitShow undo`: the Library's undo path without gestures. Trashes a
    /// sample page and moves another through `PageUndo`, then undoes both
    /// through the window's undo manager (what shake and ⌘Z reach) and logs
    /// the action names and whether the pages came back.
    private static func checkUndo(_ library: LibraryViewController) async {
        func log(_ s: String) { FileHandle.standardError.write(Data("BITCHECK undo: \(s)\n".utf8)) }
        guard let um = library.undoManager, let page = App.page(matching: Fixture.Titles.typography),
              let other = App.page(matching: Fixture.Titles.appKitNotes) else { return log("no pages") }
        log("first responder before \(library.isFirstResponder)")
        PageUndo.trash(page.id, undoManager: um)
        library.becomeFirstResponder()   // as a swipe's Trash does
        log("first responder after \(library.isFirstResponder)")
        try? await Task.sleep(for: .milliseconds(400))
        log("trashed \(App.store.page(page.id)?.trashedAt != nil), undo name “\(um.undoMenuItemTitle)”")
        um.undo()
        try? await Task.sleep(for: .milliseconds(400))
        log("restored \(App.store.page(page.id)?.trashedAt == nil), redo name “\(um.redoMenuItemTitle)”")
        let parent = other.parentId
        _ = await PageUndo.move(other.id, toParent: page.id, index: 0, undoManager: um).value
        log("moved \(App.store.page(other.id)?.parentId == page.id), undo name “\(um.undoMenuItemTitle)”")
        um.undo()
        try? await Task.sleep(for: .milliseconds(400))
        log("moved back \(App.store.page(other.id)?.parentId == parent)")
        // A named text step: Bold on a word of the sample page.
        guard let sample = App.page(matching: Fixture.Titles.sample) else { return }
        let editor = EditorViewController(pageId: sample.id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(600))
        let tv = editor.textView
        tv.becomeFirstResponder()
        tv.selectedRange = NSRange(location: 22, length: 5)
        tv.toggleBoldface(nil)
        try? await Task.sleep(for: .milliseconds(300))
        log("text undo name “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
        tv.startTaskAtEnd()
        try? await Task.sleep(for: .milliseconds(300))
        log("text undo name “\(tv.undoManager?.undoMenuItemTitle ?? "")”, ends with task \(tv.text.hasSuffix("- [ ] "))")
        tv.undoManager?.undo()
        try? await Task.sleep(for: .milliseconds(300))
        log("after undo ends with task \(tv.text.hasSuffix("- [ ] ")), next undo “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
    }

    /// `BITCHECK <name>: <line>` on stderr, and in `tmp/bitcheck.log` in the app's container (read it
    /// with `simctl get_app_container booted dev.ij5.bit data`; stderr is gone once a launch console closes).
    static func check(_ name: String, _ s: String) {
        let line = Data("BITCHECK \(name): \(s)\n".utf8)
        FileHandle.standardError.write(line)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bitcheck.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: url)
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
