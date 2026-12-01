import UIKit
import BitKit
@_spi(Checks) import BitTextKit

/// Checks for the design work (research/design-review), on a `-BitSeed YES -BitSeedElements YES` store.
///
/// - `-BitShow overlaps`: opens "Overlaps" (made once: chips, marks, bars, links, highlights and formulas beside
///   Latin and Korean at every size, in every block, and at line wraps) and "Markdown
///   elements". Every decoration the editor draws is measured against the ink of the glyphs
///   beside it and against its fragment's edge, as the page reads and with the caret on each
///   marker in turn (`BitTextView.checkDecorations`). Logs what touched or was cut
///   (`BITCHECK overlaps:`, on stderr and in `tmp/bitcheck.log`) and `PASS` or `FAIL n`.
/// - `-BitShow overlaps:before`: the same with chips drawing their padding without reserving
///   it, as they did before this work: the check must fail.
enum DesignShow {
    static let shows: Set<String> = ["overlaps", "overlaps:before", "overlaps:perrun", "links", "links:press", "linkclicks", "tasks:tick", "copylink", "copylink:copied", "copylink:toast", "gallery"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
        case "linkclicks":
            await linkClicks(library)
        case "links", "links:press":
            // "Links and highlights" (made once), opened: for screenshots (with `-BitCaretAfter`).
            // `:press`: its first web link held as under a finger.
            guard let id = await DesignSamples.linksPage() else { return }
            let editor = EditorViewController(pageId: id)
            library.navigationController?.pushViewController(editor, animated: false)
            await pause(900)
            if let needle = LaunchOptions.current.caretAfter {
                let found = (editor.textView.text as NSString).range(of: needle)
                if found.location != NSNotFound {
                    editor.textView.becomeFirstResponder()
                    editor.textView.selectedRange = NSRange(location: NSMaxRange(found), length: 0)
                }
            }
            if what.hasSuffix(":press") { log("links", "press \(editor.textView.checkPressFirstWebLink() ? "on" : "not found")") }
        case "copylink", "copylink:copied", "copylink:toast":
            // The link copy component, for screenshots: the Aa sheet's link capsule as for a shared
            // page (`:copied`: right after a tap), or the pill a menu's copy shows (`:toast`).
            guard let page = App.page(matching: "On writing") else { return }
            let editor = EditorViewController(pageId: page.id)
            library.navigationController?.pushViewController(editor, animated: false)
            await pause(900)
            if what.hasSuffix(":toast") {
                CopyToast.staysForChecks = true
                return CopyToast.show("Page Link Copied", in: editor.view.window)
            }
            let sheet = PageSettingsSheet(pageId: page.id, text: editor.textView.text)
            editor.presentFitting(sheet, keepsPageLive: true, opaque: true)
            await pause(900)
            sheet.showLinkForChecks(copied: what.hasSuffix(":copied"))
        case "gallery":
            // "Prints" (made once: rows with photos and rows with text only), opened: for the gallery
            // cards' screenshots, with `-BitCollectionKind gallery`.
            guard let id = await DesignSamples.printsShelf() else { return }
            library.navigationController?.pushViewController(PageRouter.controller(for: id), animated: false)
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
        default: await overlaps(library, before: what.hasSuffix(":before"), perRun: what.hasSuffix(":perrun"))
        }
    }

    private static func log(_ name: String, _ s: String) {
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

    private static func pause(_ ms: Int) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { c.resume() }
        }
    }

    /// `-BitShow linkclicks`: on "Links and highlights", a tap at the top, the middle and the
    /// bottom of a web link's and of a page link's line must open it (what the tap recognizer
    /// would open is asked at each point: a touch can't be made in-process). With the caret in
    /// the link, a tap in it opens nothing: it edits. The long-press menu has Edit Link.
    private static func linkClicks(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("linkclicks", s) }
        guard let id = await DesignSamples.linksPage() else { return log("no page (-BitSeed YES)") }
        let editor = EditorViewController(pageId: id)
        library.navigationController?.pushViewController(editor, animated: false)
        await pause(1500)
        let tv = editor.textView
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if !ok { failures += 1 }
            log("\(ok ? "ok" : "FAILED"): \(what)")
        }
        for needle in ["the TextKit notes", "the other page", "a link in a heading"] {
            let (rects, end) = tv.checkLinkRects(containing: needle)
            guard let rect = rects.first else { expect(false, "“\(needle)”: no link found"); continue }
            for (name, y) in [("top", rect.minY + 1), ("middle", rect.midY), ("bottom", rect.maxY - 1)] {
                let target = tv.checkTapTarget(at: CGPoint(x: rect.midX, y: y))
                expect(target != nil, "“\(needle)” tapped at the \(name) of its \(Int(rect.height)) pt line: opens \(target ?? "nothing")")
            }
            let titles = tv.checkLinkMenuTitles(at: CGPoint(x: rect.midX, y: rect.minY + 2)) ?? []
            expect(titles.last == "Edit Link", "“\(needle)” held: \(titles.joined(separator: ", "))")
            // The caret in the link: its source shows, and a tap in it edits.
            tv.becomeFirstResponder()
            tv.selectedRange = NSRange(location: end, length: 0)
            await pause(400)
            if let shown = tv.checkLinkRects(containing: needle).rects.first {
                let target = tv.checkTapTarget(at: CGPoint(x: shown.minX + 6, y: shown.midY))
                expect(target == nil, "“\(needle)” tapped while its source shows: opens \(target ?? "nothing")")
            }
            tv.selectedRange = NSRange(location: 0, length: 0)
            await pause(300)
        }
        log(failures == 0 ? "PASS" : "FAIL \(failures)")
    }

    private static func overlaps(_ library: LibraryViewController, before: Bool, perRun: Bool = false) async {
        func log(_ s: String) { Self.log("overlaps", s) }
        EditorMetrics.reservesChipRoom = !before
        EditorMetrics.pillsFollowInk = !before
        EditorMetrics.marksFollowLine = !before && !perRun
        if before { log("chips draw their padding without reserving it, measured from advances (as before)") }
        var pages: [(String, String)] = []
        if let id = await DesignSamples.overlapsPage() { pages.append(("Overlaps", id)) }
        if let id = App.page(matching: DesignSamples.elementsTitle)?.id { pages.append((DesignSamples.elementsTitle, id)) }
        if let id = await DesignSamples.linksPage() { pages.append(("Links and highlights", id)) }
        guard !pages.isEmpty else { return log("no pages (-BitSeed YES -BitSeedElements YES)") }
        var failures = 0, measured = 0
        var kinds: [String: Int] = [:]
        for (title, id) in pages {
            let editor = EditorViewController(pageId: id)
            library.navigationController?.pushViewController(editor, animated: false)
            await pause(1500)
            let report = editor.textView.checkDecorations()
            measured += report.measured
            for (kind, n) in report.kinds { kinds[kind, default: 0] += n }
            failures += report.failures.count
            for line in report.failures.prefix(before ? 12 : 60) { log("\(title): \(line)") }
            log("\(title): \(report.measured) measured, \(report.failures.count) touching or cut")
            if title != pages.last?.0 { library.navigationController?.popViewController(animated: false) }
        }
        log("measured " + kinds.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", "))
        log(failures == 0 ? "\(measured) decorations, none touching a glyph or cut: PASS" : "\(measured) decorations: FAIL \(failures)")
        EditorMetrics.reservesChipRoom = true
        EditorMetrics.pillsFollowInk = true
        EditorMetrics.marksFollowLine = true
    }
}
