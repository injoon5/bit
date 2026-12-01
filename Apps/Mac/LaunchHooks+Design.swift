import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// Checks for the design work (research/design-review), on scratch stores.
///
/// - `-BitShow overlaps` on a `-BitSeed YES -BitSeedElements YES` store: opens "Overlaps" (made
///   once: chips, marks, bars, links, highlights and formulas beside Latin and Korean at every size, in every
///   block, and at line wraps) and "Markdown elements", at the window's width and at a narrow
///   one. Every decoration the editor draws is measured against the ink of the glyphs beside
///   it and against its fragment's edge, as the page reads and with the caret on each marker
///   in turn (`BitTextView.checkDecorations`). Logs what touched or was cut (`BITCHECK overlaps:`)
///   and `PASS` or `FAIL n`.
/// - `-BitShow overlaps:before`: the same with chips drawing their padding without reserving
///   it, as they did before this work: the check must fail.
/// - `-BitShow overlaps:perrun`: the same with only the last fix off: a highlight or a pill takes
///   its height and baseline from the run it starts on (a highlight that begins with bold sat
///   lower than the one beside it): the check must fail.
extension LaunchHooks {
    static func showDesign(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "overlaps", "overlaps:before", "overlaps:perrun":
            Task { @MainActor in await overlaps(in: wc, before: what.hasSuffix(":before"), perRun: what.hasSuffix(":perrun")) }
            return true
        case "previewblur":
            // A page link's preview, of a page longer than the popover holds: its bottom blurs and fades (for screenshots).
            Task { @MainActor in
                guard let id = await DesignSamples.linksPage(), let target = App.page(matching: DesignSamples.elementsTitle) else { return }
                wc.open(id)
                await RenderChecks.settle(wc, 900)
                guard let rect = wc.editor.textView.checkLinkRects(containing: "the other page").first else { return }
                wc.editor.linkPreview.preview(HoveredLink(pageId: target.id, heading: nil, rect: rect))
            }
            return true
        case "links", "links:hover":
            // "Links and highlights" (made once), opened: for screenshots (with `-BitCaretAfter`).
            // `:hover`: its first web link as with the pointer on it.
            Task { @MainActor in
                guard let id = await DesignSamples.linksPage() else { return }
                wc.open(id)
                await RenderChecks.settle(wc, 600)
                if let needle = LaunchOptions.current.caretAfter { placeCaret(in: wc.editor, after: needle) }
                if what.hasSuffix(":hover") { benchLog("BITCHECK links: hover \(wc.editor.textView.checkHoverFirstWebLink() ? "on" : "not found")") }
            }
            return true
        case "nonwords":
            Task { @MainActor in await nonWords(in: wc) }
            return true
        case "linkclicks":
            Task { @MainActor in await linkClicks(in: wc) }
            return true
        case "tasks:tick":
            Task { @MainActor in await tasksTick(in: wc) }
            return true
        case "gallery", "gallery:hover":
            // "Prints" (made once: rows with photos and rows with text only), opened: for the gallery
            // cards' screenshots, with `-BitCollectionKind gallery`. `:hover`: its first card as under the pointer.
            Task { @MainActor in
                guard let id = await DesignSamples.printsShelf() else { return }
                wc.open(id)
                await RenderChecks.settle(wc, 1500)
                guard what.hasSuffix(":hover"), let root = wc.window?.contentView else { return }
                let hovered = OverlayChecks.all(MacCollectionPane.self, in: root).contains { $0.checkHoverFirstCard() }
                benchLog("BITCHECK gallery: hover \(hovered ? "on" : "no card")")
            }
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

    /// `-BitShow nonwords` on a `-BitSeed YES` store: opens "Not words" (made once), has the
    /// system check its spelling, as the page reads and with the caret on the image's line (its
    /// source shows), and reads the marks the view shows. The misspellings in prose must be
    /// marked; nothing that isn't prose may be (a URL, a `blob:` reference, a destination, code,
    /// math, a tag, a date, a page link, HTML). `BITCHECK nonwords:` and PASS or FAIL n.
    private static func nonWords(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK nonwords: \(s)") }
        guard let id = await DesignSamples.nonWordsPage() else { log("no page (-BitSeed YES)"); return RenderChecks.finish(wc) }
        RenderChecks.forgetFrame(wc)
        wc.open(id)
        await RenderChecks.settle(wc, 1200)
        let tv = wc.editor.textView
        guard tv.isContinuousSpellCheckingEnabled else { log("Check Spelling While Typing is off: nothing to check"); return RenderChecks.finish(wc) }
        tv.window?.makeFirstResponder(tv)
        let string = tv.string as NSString
        var failures = 0
        func measure(_ state: String) {
            let marks = tv.checkSpellingMarks
            func marked(_ word: String) -> [Int] {
                var hits: [Int] = [], from = 0
                while from < string.length {
                    let found = string.range(of: word, options: [], range: NSRange(location: from, length: string.length - from))
                    guard found.location != NSNotFound else { break }
                    if marks.intersects(integersIn: found.location..<NSMaxRange(found)) { hits.append(found.location) }
                    from = NSMaxRange(found)
                }
                return hits
            }
            for word in DesignSamples.misspelled where marked(word).isEmpty {
                failures += 1
                log("FAILED, \(state): “\(word)” in prose isn't marked")
            }
            for word in DesignSamples.nonWords {
                let hits = marked(word)
                guard !hits.isEmpty else { continue }
                failures += 1
                let line = string.substring(with: string.lineRange(for: NSRange(location: hits[0], length: 0))).trimmingCharacters(in: .newlines)
                log("FAILED, \(state): “\(word.prefix(16))” is marked, in “\(line.prefix(48))”")
            }
            log("\(state): \(marks.rangeView.count) marks")
        }
        tv.setSelectedRange(NSRange(location: 0, length: 0))
        tv.checkTextInDocument(nil)
        await RenderChecks.settle(wc, 2500)
        measure("as the page reads")
        // The caret on the image's own line: its source shows, as in the owner's screenshot.
        let image = string.range(of: "\n![p0.jpg](blob:")
        if image.location != NSNotFound {
            tv.setSelectedRange(NSRange(location: string.lineRange(for: NSRange(location: image.location + 1, length: 0)).upperBound - 1, length: 0))
            await RenderChecks.settle(wc, 300)
            tv.checkTextInDocument(nil)
            await RenderChecks.settle(wc, 2500)
            measure("with the caret on the image's line")
        }
        log(failures == 0 ? "PASS" : "FAIL \(failures)")
        RenderChecks.finish(wc)
    }

    /// `-BitShow linkclicks` on a `-BitSeed YES -BitSeedElements YES` store: on "Links and
    /// highlights", a web link and a page link are each clicked at the top, the middle and the
    /// bottom of their line (in-process events through the window, as a real click goes); each
    /// must open, through a test opener (nothing real opens). Then: an ⌥-click opens nothing
    /// and puts the caret in the link; a click in the link while its source shows moves the
    /// caret; a press that drags selects; the right-click menu starts Open Link, Edit Link,
    /// Copy Link; Edit Link puts the caret in the link. `BITCHECK linkclicks:` and PASS or FAIL n.
    private static func linkClicks(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK linkclicks: \(s)") }
        guard let id = await DesignSamples.linksPage() else { log("no page (-BitSeed YES)"); return RenderChecks.finish(wc) }
        RenderChecks.forgetFrame(wc)
        wc.open(id)
        await RenderChecks.settle(wc, 1200)
        let tv = wc.editor.textView
        guard let window = tv.window else { return RenderChecks.finish(wc) }
        window.makeKey()
        window.makeFirstResponder(tv)
        var opened: [String] = []
        BitTextView.checkOpener = { opened.append($0) }
        defer { BitTextView.checkOpener = nil }
        var failures = 0
        func expect(_ ok: Bool, _ what: String) {
            if !ok { failures += 1 }
            log("\(ok ? "ok" : "FAILED"): \(what)")
        }
        func events(_ types: [(NSEvent.EventType, NSPoint)], flags: NSEvent.ModifierFlags = []) -> [NSEvent] {
            types.compactMap { type, p in
                NSEvent.mouseEvent(with: type, location: tv.convert(p, to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            }
        }
        /// A press at `p`, moves through `path`, and a release. Returns who took the press.
        var taker = ""
        func press(_ p: NSPoint, through path: [NSPoint] = [], flags: NSEvent.ModifierFlags = []) async {
            let all = events([(.leftMouseDown, p)] + path.map { (.leftMouseDragged, $0) } + [(.leftMouseUp, path.last ?? p)], flags: flags)
            guard all.count == path.count + 2 else { return }
            taker = tv.checkPress(all)
            await RenderChecks.settle(wc, 250)
        }
        for needle in ["the TextKit notes", "the other page", "a link in a heading"] {
            guard let rect = tv.checkLinkRects(containing: needle).first else { expect(false, "“\(needle)”: no link found"); continue }
            tv.scrollToVisible(rect.insetBy(dx: 0, dy: -60))
            await RenderChecks.settle(wc, 200)
            guard let rect = tv.checkLinkRects(containing: needle).first else { continue }
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            let rested = tv.selectedRange()
            for (name, y) in [("top", rect.minY + 1), ("middle", rect.midY), ("bottom", rect.maxY - 1)] {
                opened = []
                await press(NSPoint(x: rect.midX, y: y))
                expect(opened.count == 1 && tv.selectedRange() == rested,
                       "“\(needle)” clicked at the \(name) of its \(Int(rect.height)) pt line: opened \(opened), taken by \(taker), caret \(tv.selectedRange().location)")
            }
            // ⌥-click: nothing opens, the caret is in the link.
            opened = []
            await press(NSPoint(x: rect.midX, y: rect.midY), flags: .option)
            let caret = tv.selectedRange()
            let inLink = tv.checkLinkRects(containing: needle).contains { $0.insetBy(dx: -2, dy: 0).contains(tv.rect(for: caret).map { NSPoint(x: $0.minX, y: $0.midY) } ?? .zero) }
            expect(opened.isEmpty && caret.length == 0 && caret.location > 0 && inLink, "“\(needle)” ⌥-clicked: taken by \(taker), opened \(opened), caret at \(caret.location)\(inLink ? ", in the link" : "")")
            // Its source shows now: a click in it moves the caret, and opens nothing.
            if let shown = tv.checkLinkRects(containing: needle).first {
                opened = []
                await press(NSPoint(x: shown.minX + 6, y: shown.midY))
                expect(opened.isEmpty && tv.selectedRange().location != caret.location, "“\(needle)” clicked while its source shows: opened \(opened), caret \(caret.location) to \(tv.selectedRange().location)")
            }
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            await RenderChecks.settle(wc, 150)
            guard let rect = tv.checkLinkRects(containing: needle).first else { continue }
            // A press that drags selects.
            opened = []
            let from = NSPoint(x: rect.minX + 4, y: rect.midY)
            await press(from, through: [6, 14, 24, 34, 44].map { NSPoint(x: from.x + $0, y: from.y) })
            expect(opened.isEmpty && tv.selectedRange().length > 0, "“\(needle)” pressed and dragged: taken by \(taker), opened \(opened), selected \(tv.selectedRange().length) characters")
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            await RenderChecks.settle(wc, 150)
            guard let rect = tv.checkLinkRects(containing: needle).first else { continue }
            // The right-click menu, and its Edit Link.
            let titles = tv.checkMenuTitles(at: NSPoint(x: rect.midX, y: rect.minY + 2))
            expect(Array(titles.prefix(4)) == ["Open Link", "Edit Link", "Copy Link", "-"] && titles.filter { $0.hasPrefix("Open Link") || $0.hasPrefix("Copy Link") }.count == 2,
                   "“\(needle)” right-clicked: \(titles.prefix(9).joined(separator: ", "))")
            let edited = tv.checkEditLink(at: NSPoint(x: rect.midX, y: rect.midY))
            expect(edited && tv.selectedRange().location > 0, "“\(needle)” Edit Link: caret at \(tv.selectedRange().location)")
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            await RenderChecks.settle(wc, 150)
        }
        log(failures == 0 ? "PASS" : "FAIL \(failures)")
        RenderChecks.finish(wc)
    }

    private static func overlaps(in wc: MainWindowController, before: Bool, perRun: Bool = false) async {
        func log(_ s: String) { benchLog("BITCHECK overlaps: \(s)") }
        EditorMetrics.reservesChipRoom = !before
        EditorMetrics.pillsFollowInk = !before
        EditorMetrics.marksFollowLine = !before && !perRun
        if perRun { log("highlights and pills take their height from the run they start on (as before the last fix)") }
        if before { log("chips draw their padding without reserving it, measured from advances (as before)") }
        var pages: [(String, String)] = []
        if let id = await DesignSamples.overlapsPage() { pages.append(("Overlaps", id)) }
        if let id = App.page(matching: DesignSamples.elementsTitle)?.id { pages.append((DesignSamples.elementsTitle, id)) }
        if let id = await DesignSamples.linksPage() { pages.append(("Links and highlights", id)) }
        guard !pages.isEmpty else { log("no pages (-BitSeed YES -BitSeedElements YES)"); return RenderChecks.finish(wc) }
        RenderChecks.forgetFrame(wc)
        var failures = 0, measured = 0
        var kinds: [String: Int] = [:]
        let wide = wc.window?.frame
        for narrow in [false, true] {
            if narrow, let window = wc.window, let wide {
                window.setFrame(NSRect(x: wide.minX, y: wide.minY, width: 760, height: wide.height), display: true)
            }
            for (title, id) in pages {
                wc.open(id)
                await RenderChecks.settle(wc, 1200)
                let report = wc.editor.textView.checkDecorations()
                measured += report.measured
                for (kind, n) in report.kinds { kinds[kind, default: 0] += n }
                failures += report.failures.count
                let width = Int(wc.editor.textView.bounds.width)
                for line in report.failures.prefix(before ? 12 : perRun ? 6 : 60) { log("\(title) at \(width) pt: \(line)") }
                log("\(title) at \(width) pt: \(report.measured) measured, \(report.failures.count) touching or cut")
            }
        }
        if let window = wc.window, let wide { window.setFrame(wide, display: true) }
        log("measured " + kinds.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", "))
        log(failures == 0 ? "\(measured) decorations, none touching a glyph or cut: PASS" : "\(measured) decorations: FAIL \(failures)")
        EditorMetrics.reservesChipRoom = true
        EditorMetrics.pillsFollowInk = true
        EditorMetrics.marksFollowLine = true
        RenderChecks.finish(wc)
    }
}
