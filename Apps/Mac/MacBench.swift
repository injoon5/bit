import AppKit
import QuartzCore
import BitKit
@_spi(Checks) import BitTextKit

/// Measurements for the Mac editor. Run with `-BitBench open,scroll,caret,ime`
/// or Debug ▸ Run Editor Benchmarks. Prints one JSON report (`BITBENCH-BEGIN`).
final class MacBench {
    let wc: MainWindowController
    let report = BenchReport()
    var tv: BitTextView { wc.editor.textView }
    var scrollView: NSScrollView { wc.editor.scrollView }

    init(window: MainWindowController) { wc = window }

    /// What Debug ▸ Run Editor Benchmarks runs.
    static let menuSet: Set<String> = ["open", "scroll", "caret", "ime", "typing"]

    func run(_ which: Set<String>) async {
        report.set("font", tv.theme.font.rawValue)
        if which.contains("launch") { launchMark() }
        benchLog("start \(which.sorted())")
        await frames(10)
        benchLog("frames ok")
        if which.contains("ime") { await imeProtocol(); await imeRealKeyboard() }
        if which.contains("open") || which.contains("scroll") || which.contains("caret") { await openLong() }
        if which.contains("scroll") { await scrollSweep(); await jumps() }
        if which.contains("vsync") { await vsyncScroll() }
        if which.contains("caret") { await caretAccuracy() }
        if which.contains("typing") { await typing() }
        if which.contains("menus") { await writingToolsMenus() }
        if which.contains("scroll") { await fullLayoutVariant() }
        if which.contains("collection") { await collection() }
        if which.contains("journal") { await journal() }
        if which.contains("imagescroll") { await imageScroll() }
        await runAudit(which)
        report.set("textKit2", tv.isOnTextKit2)
        report.set("textKit1Fallbacks", BitTextView.fallbackCount)
        report.emit()
    }

    // MARK: - Open

    private func openLong() async {
        benchLog("openLong")
        let text = LongText.value
        let t0 = CACurrentMediaTime()
        wc.editor.loadDetached(LongText.value)
        let loadMs = (CACurrentMediaTime() - t0) * 1000
        await frames(2)
        let firstFrameMs = (CACurrentMediaTime() - t0) * 1000
        report.set("open", [
            "words": Fixture.Documents.wordCount(text),
            "utf16": (text as NSString).length,
            "lines": tv.document.lines.count,
            "loadMs": oneDecimal(loadMs),
            "fullParseMs": oneDecimal(tv.stats.lastParseMs),
            "fullStyleMs": oneDecimal(tv.stats.lastFullStyleMs),
            "toFirstFrameMs": oneDecimal(firstFrameMs),
            "estimatedHeightAtOpen": oneDecimal(tv.frame.height),
        ])
        // The whole document is laid out after open in idle chunks.
        var report: FullLayoutScheduler.Report?
        tv.fullLayout.onComplete = { [weak tv] r in report = r; tv?.needsLayout = true }
        let waitStart = CACurrentMediaTime()
        while report == nil, CACurrentMediaTime() - waitStart < 5 { await frames(1) }
        await frames(2)
        if let report {
            self.report.set("fullLayoutIdle", [
                "workMs": oneDecimal(report.totalMs), "chunks": report.chunks, "wallMs": oneDecimal(report.wallMs),
                "heightAfter": oneDecimal(tv.frame.height),
            ])
        }
    }

    // MARK: - A collection with many rows

    /// `-BitFixtureRows 500 -BitBench collection [-BitCollectionKind table|list|gallery|calendar]`:
    /// open time, a scroll sweep through the page, and sort + filter time.
    private func collection() async {
        benchLog("collection")
        guard let id = App.store.summaries().first(where: { $0.title == Fixture.Titles.bigCollection })?.id else { benchLog("no Big collection"); return }
        let rows = App.store.collectionRows(id)
        // `-BitBenchGrouped YES`: every view grouped by Status, with two filters matched by Any.
        let grouped = UserDefaults.standard.bool(forKey: "BitBenchGrouped")
        if grouped, let page = App.store.page(id), let schema = page.schema,
           let status = schema.first(where: { $0.name == "Status" }), let pages = schema.first(where: { $0.name == "Pages" }) {
            let views = CollectionView.Kind.allCases.map { kind in
                CollectionView(id: kind.rawValue, name: kind.title, kind: kind, filters: [.init(key: status.key, op: .isNot, value: "Gone"),
                                                                                       .init(key: pages.key, op: .greaterThan, value: "0")],
                               match: .any, group: status.key)
            }
            try? await App.store.setViews(id, views)
        }
        let t0 = CACurrentMediaTime()
        wc.open(id)
        // Until the pane has laid out its rows.
        // The calendar is six weeks tall whatever the row count; the other views grow with the rows.
        let kind = LaunchOptions.current.collectionKind
        while (scrollView.documentView?.frame.height ?? 0) < (kind == .calendar ? 900 : 2000), CACurrentMediaTime() - t0 < 5 { await frames(1) }
        await frames(2)
        let openMs = (CACurrentMediaTime() - t0) * 1000
        let clip = scrollView.contentView
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
        stats.intervals = await sweepSteps(from: 0, to: { maxY }, by: 40, yieldEvery: 8) { y in
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
        }
        // Sorting and filtering are a pure pass over the rows (CollectionQuery).
        let snap = CollectionSnapshot(page: App.store.page(id)!, rows: rows)
        let status = snap.schema.first { $0.name == "Status" }!, pages = snap.schema.first { $0.name == "Pages" }!
        let view = CollectionView(kind: .table, sort: .init(key: pages.key, descending: true), filters: [.init(key: status.key, op: .is, value: "Done")])
        let q0 = CACurrentMediaTime()
        var shown = 0
        for _ in 0..<20 { shown = CollectionQuery.apply(view, schema: snap.schema, rows: rows).count }
        let queryMs = (CACurrentMediaTime() - q0) * 1000 / 20
        // Grouping: a pure pass over the sorted rows.
        var groupView = view
        groupView.group = status.key
        let sorted = CollectionQuery.apply(CollectionView(kind: .table), schema: snap.schema, rows: rows)
        let g0 = CACurrentMediaTime()
        for _ in 0..<20 { _ = CollectionQuery.groups(groupView, schema: snap.schema, rows: sorted) }
        let groupMs = (CACurrentMediaTime() - g0) * 1000 / 20
        let r0 = CACurrentMediaTime()
        for _ in 0..<5 { _ = App.store.collectionRows(id) }
        let fetchMs = (CACurrentMediaTime() - r0) * 1000 / 5
        report.set("collection", [
            "rows": rows.count, "view": kind?.rawValue ?? "table",
            "openToLaidOutMs": oneDecimal(openMs), "documentHeight": oneDecimal(scrollView.documentView?.frame.height ?? 0),
            "scroll": stats.summary, "sortFilterMs": oneDecimal(queryMs), "matched": shown, "fetchRowsMs": oneDecimal(fetchMs),
            "groupMs": oneDecimal(groupMs), "grouped": grouped,
        ])
    }

    // MARK: - The journal stream

    /// `-BitFixtureDays 365 -BitBench journal`: open the stream, then a scroll
    /// sweep from today to the oldest day (each step lays out and draws).
    private func journal() async {
        benchLog("journal")
        let journal = wc.content.journal
        let t0 = CACurrentMediaTime()
        wc.open(.journal)
        while journal.benchState.rows < 2, CACurrentMediaTime() - t0 < 5 { await frames(1) }
        journal.view.window?.layoutIfNeeded()
        journal.view.window?.displayIfNeeded()
        let openMs = (CACurrentMediaTime() - t0) * 1000
        await frames(3)
        let sv = journal.benchState.scrollView
        let clip = sv.contentView
        var height: CGFloat { sv.documentView?.frame.height ?? 0 }
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        stats.intervals = await sweepSteps(from: 0, to: { max(0, height - clip.bounds.height) }, by: 40, yieldEvery: 8) { y in
            clip.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(clip)
            sv.window?.layoutIfNeeded()
            sv.window?.displayIfNeeded()
        }
        report.set("journal", [
            "days": journal.benchState.days,
            "openToDrawnMs": oneDecimal(openMs), "height": oneDecimal(height), "scroll": stats.summary,
        ])
    }

    // MARK: - Scrolling

    func scrollSweep(key: String = "scrollSweep") async {
        benchLog(key)
        tv.scrollToBeginningOfDocument(nil)
        await frames(3)
        // Each step scrolls, then forces layout + display synchronously and
        // times the main-thread work. No vsync needed (works with the screen
        // locked); a step slower than the frame budget is a dropped frame.
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        var track = SweepTrack()
        let step: CGFloat = 40   // ≈ 4,800 pt/s at 120 Hz: a brisk trackpad scroll
        let clip = scrollView.contentView
        var y: CGFloat = 0
        stats.intervals = await sweepSteps(from: 0, to: {
            let height = tv.frame.height
            let maxY = max(0, height - clip.bounds.height)
            track.record(height: height, y: y, maxY: maxY)
            return maxY
        }, by: step, yieldEvery: 8) { next in
            y = next
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
        }
        report.set(key, stats.summary.merging(track.summary.merging([
            "method": "per-step main-thread work (scroll + layout + display), budget 8.33 ms",
            "stepPt": step,
            "heightAtEnd": oneDecimal(track.heights.last ?? 0),
        ]) { a, _ in a }) { a, _ in a })
    }

    /// `-BitFixture YES -BitBench imagescroll`: a page of 30 sections, each with an image at a
    /// width and its caption and a captioned gallery of three; a first sweep (decodes arrive) and a
    /// second one (warm), like the long-note sweep.
    private func imageScroll() async {
        benchLog("imagescroll")
        let lines = (App.store.page(App.store.summaries().first { $0.title == Fixture.Titles.trip }?.id ?? "")?.body ?? "")
            .components(separatedBy: "\n").filter { $0.hasPrefix("![") }
        guard lines.count >= 4 else { benchLog("imagescroll: no trip images (-BitFixture YES)"); return }
        let plain = lines.map { $0.replacing(/\|[0-9]+\]/, with: "]") }
        var text = "# Many images"
        for k in 0..<30 {
            let widths = [240, 340, 480, 680]
            let one = plain[k % 4].replacingOccurrences(of: "](", with: "|" + String(widths[k % 4]) + "](")
            text += "\n## Section \(k + 1)\nA paragraph before the picture, long enough to wrap once in the column at the standard width.\n"
            text += one + "\n*Caption \(k + 1), centered under its image*\nText between.\n"
            text += plain[(k + 1) % 4] + "\n" + plain[(k + 2) % 4] + "\n" + plain[(k + 3) % 4] + "\n*A gallery caption*"
        }
        // `-BitBenchNoCaptions YES`: the same page without captions (to tell their cost apart).
        if UserDefaults.standard.bool(forKey: "BitBenchNoCaptions") { text = text.replacing(/\n\*[^\n]*\*/, with: "") }
        wc.editor.loadDetached(text)
        var done = false
        tv.fullLayout.onComplete = { [weak tv] _ in done = true; tv?.needsLayout = true }
        let start = CACurrentMediaTime()
        while !done, CACurrentMediaTime() - start < 5 { await frames(1) }
        await frames(3)
        await scrollSweep(key: "imageScrollFirst")
        await frames(10)
        await scrollSweep(key: "imageScroll")
    }

    private func jumps() async {
        benchLog("jumps")
        // Fresh layout state: reload, then ⌘↓ (moveToEndOfDocument) and check the caret is on screen.
        wc.editor.loadDetached(LongText.value)
        await frames(3)
        tv.moveToEndOfDocument(nil)
        await frames(3)
        let endCaret = caretVisible()
        let gap = lastLineGap()
        tv.moveToBeginningOfDocument(nil)
        await frames(3)
        let startCaret = caretVisible()
        // Jump to the end with the scroller (no caret move): scrollToEndOfDocument.
        tv.scrollToEndOfDocument(nil)
        await frames(3)
        let clip = scrollView.contentView
        // The document is the text plus the page footer.
        let atBottom = abs(clip.bounds.maxY - (scrollView.documentView?.frame.height ?? tv.frame.height)) < 2
        let lastVisible = lastLineVisible()
        report.set("jumps", [
            "cmdDownCaretVisible": endCaret,
            "cmdUpCaretVisible": startCaret,
            "scrollToEndAtBottom": atBottom,
            "scrollToEndLastLineVisible": lastVisible,
            "gapBelowLastLinePt": oneDecimal(gap),
        ])
    }

    private func caretVisible() -> Bool {
        let sel = tv.selectedRange()
        guard let rect = segmentRect(sel.location, length: 0) else { return false }
        return scrollView.contentView.bounds.intersects(rect.insetBy(dx: -1, dy: -1))
    }

    private func lastLineVisible() -> Bool {
        guard let rect = segmentRect(max(0, tv.string.utf16.count - 1), length: 1) else { return false }
        return scrollView.contentView.bounds.intersects(rect)
    }

    private func lastLineGap() -> CGFloat {
        guard let rect = segmentRect(max(0, tv.string.utf16.count - 1), length: 1) else { return -1 }
        return tv.frame.height - rect.maxY
    }

    /// The frame of a character range in text view coordinates (TextKit 2 segments).
    private func segmentRect(_ location: Int, length: Int) -> CGRect? {
        guard let tlm = tv.textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: location),
              let end = cm.location(start, offsetBy: length),
              let range = NSTextRange(location: start, end: end) else { return nil }
        var result: CGRect?
        tlm.enumerateTextSegments(in: range, type: length == 0 ? .selection : .standard, options: []) { _, frame, _, _ in
            result = result.map { $0.union(frame) } ?? frame
            return true
        }
        let origin = tv.textContainerOrigin
        return result?.offsetBy(dx: origin.x, dy: origin.y)
    }

    // MARK: - Tap to caret

    private func caretAccuracy() async {
        benchLog("caretAccuracy")
        var results: [[String: Any]] = []
        for fraction in [0.5, 0.9, 0.99] {
            wc.editor.loadDetached(LongText.value)           // fresh, mostly estimated layout
            await frames(3)
            let clip = scrollView.contentView
            let target = (tv.frame.height - clip.bounds.height) * fraction
            clip.scroll(to: NSPoint(x: 0, y: target))
            scrollView.reflectScrolledClipView(clip)
            await frames(3)
            results.append(await clickTest(label: "\(Int(fraction * 100))%", samples: 24))
        }
        report.set("tapToCaret", results)
    }

    private func clickTest(label: String, samples: Int) async -> [String: Any] {
        guard let window = tv.window else { return [:] }
        var rng = SystemRandomNumberGenerator()
        var apiExact = 0, clickExact = 0, clickEquivalent = 0, tested = 0
        var worstChars = 0
        var worstExample = ""
        let storage = tv.textStorage!
        for _ in 0..<samples {
            // Pick a visible, non-hidden character.
            let visible = scrollView.contentView.bounds.insetBy(dx: 0, dy: 60)
            guard let range = visibleCharacterRange(in: visible) else { continue }
            var index = -1
            for _ in 0..<50 {
                let i = Int.random(in: range, using: &rng)
                let ch = (storage.string as NSString).character(at: i)
                if ch == 10 || ch == 32 { continue }
                if let f = storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont, f.pointSize < 1 { continue }
                if let c = storage.attribute(.foregroundColor, at: i, effectiveRange: nil) as? NSColor, c.alphaComponent == 0 { continue }
                index = i
                break
            }
            guard index >= 0, let rect = segmentRect(index, length: 1), visible.contains(CGPoint(x: rect.midX, y: rect.midY)) else { continue }
            let point = CGPoint(x: rect.minX + rect.width * 0.25, y: rect.midY)
            tested += 1

            // (a) API: what a click would resolve to.
            let api = tv.characterIndexForInsertion(at: point)
            if api == index { apiExact += 1 }

            // (b) A synthesized click through the window.
            let windowPoint = tv.convert(point, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: windowPoint, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    window.sendEvent(e)
                }
            }
            await frames(2)
            let got = tv.selectedRange().location
            if got == index { clickExact += 1; clickEquivalent += 1 } else if let storage = tv.textStorage, onlyHiddenMarkers(between: got, index, in: storage) {
                clickEquivalent += 1
            } else {
                let d = abs(got - index)
                if d > worstChars {
                    worstChars = d
                    worstExample = "expected \(index) got \(got)"
                }
            }
        }
        return ["at": label, "tested": tested, "apiExact": apiExact, "clickExact": clickExact,
                "clickVisuallyCorrect": clickEquivalent, "worstMissChars": worstChars, "worstExample": worstExample]
    }

    private func visibleCharacterRange(in rect: CGRect) -> ClosedRange<Int>? {
        let origin = tv.textContainerOrigin
        let top = CGPoint(x: rect.minX - origin.x + 100, y: rect.minY - origin.y)
        let bottom = CGPoint(x: rect.maxX - origin.x - 100, y: rect.maxY - origin.y)
        guard let tlm = tv.textLayoutManager, let cm = tlm.textContentManager,
              let f1 = tlm.textLayoutFragment(for: top), let f2 = tlm.textLayoutFragment(for: bottom) else { return nil }
        let a = cm.offset(from: cm.documentRange.location, to: f1.rangeInElement.location)
        let b = cm.offset(from: cm.documentRange.location, to: f2.rangeInElement.endLocation) - 1
        return a < b ? a...b : nil
    }

    // MARK: - Full layout variant (the escape hatch)

    /// The escape hatch from research §3: lay out the whole document on open,
    /// so the height is exact. Measures its cost and re-runs the sweep.
    private func fullLayoutVariant() async {
        benchLog("fullLayoutVariant")
        wc.editor.loadDetached(LongText.value)
        let before = tv.frame.height
        let t0 = CACurrentMediaTime()
        if let tlm = tv.textLayoutManager { tlm.ensureLayout(for: tlm.documentRange) }
        let ms = (CACurrentMediaTime() - t0) * 1000
        await frames(2)
        report.set("fullLayoutOnOpen", ["ensureLayoutMs": oneDecimal(ms), "heightBefore": oneDecimal(before),
                                        "heightAfter": oneDecimal(tv.frame.height)])
        await scrollSweep(key: "scrollSweepAfterFullLayout")
    }

    // MARK: - Real vsync (needs an unlocked, visible screen)

    /// Scrolls the long note one step per display refresh (CADisplayLink) and
    /// records the intervals between frames: real frame pacing, not main-thread work.
    private func vsyncScroll() async {
        benchLog("vsyncScroll")
        if tv.string != LongText.value { wc.editor.loadDetached(LongText.value) }
        var done = tv.fullLayout.isComplete
        tv.fullLayout.onComplete = { [weak tv] _ in done = true; tv?.needsLayout = true }
        let t0 = CACurrentMediaTime()
        while !done, CACurrentMediaTime() - t0 < 5 { await frames(1) }
        tv.scrollToBeginningOfDocument(nil)
        await frames(3)
        let clip = scrollView.contentView
        var y: CGFloat = 0
        var last: CFTimeInterval = 0
        var stats = FrameStats()
        var heights = Set<CGFloat>()
        let step: CGFloat = 24
        let driver = FrameDriver(view: tv)
        await driver.run { [weak self] ts in
            guard let self else { return false }
            if last > 0 { stats.intervals.append(ts - last) }
            last = ts
            heights.insert(tv.frame.height)
            let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
            guard y < maxY, stats.intervals.count < 1_800 else { return false }
            y = min(maxY, y + step)
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            return true
        }
        let refresh = NSScreen.main?.maximumFramesPerSecond ?? 60
        stats.expected = 1.0 / Double(refresh)
        report.set("vsyncScroll", stats.summary.merging([
            "method": "CADisplayLink-paced scroll, \(Int(step)) pt per frame, after the idle full layout",
            "displayHz": refresh,
            "distinctHeights": heights.count,
        ]) { a, _ in a })
    }

    // MARK: - Typing deep in a long note

    /// Per-keystroke cost 90% into the 20k-word note: insert + incremental parse +
    /// restyle + layout + display, measured synchronously.
    private func typing() async {
        benchLog("typing")
        wc.editor.loadDetached(LongText.value)
        await frames(2)
        let ns = tv.string as NSString
        // A plain paragraph line about 90% in.
        let target = Int(Double(ns.length) * 0.9)
        let lineIdx = tv.document.lineIndex(containing: target)
        let line = tv.document.lines[(lineIdx..<tv.document.lines.count).first {
            if case .paragraph = tv.document.lines[$0].style.block { return tv.document.lines[$0].length > 40 }
            return false
        } ?? lineIdx]
        tv.window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: line.start + 20, length: 0))
        tv.scrollRangeToVisible(tv.selectedRange())
        await frames(3)

        func time(_ body: () -> Void) -> Double {
            let t0 = CACurrentMediaTime()
            body()
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            return (CACurrentMediaTime() - t0) * 1000
        }
        var latin: [Double] = [], korean: [Double] = [], structural: [Double] = []
        for ch in "quiet tools stay out of the way while you write ".map(String.init) {
            latin.append(time { tv.insertText(ch, replacementRange: tv.selectedRange()) })
            await Task.yield()
        }
        for _ in 0..<8 {
            for step in ["ㅎ", "하", "한"] {
                korean.append(time { tv.setMarkedText(step, selectedRange: NSRange(location: 1, length: 0),
                                                      replacementRange: tv.hasMarkedText() ? tv.markedRange() : tv.selectedRange()) })
            }
            korean.append(time { tv.insertText("한", replacementRange: tv.markedRange()) })
        }
        // Edits that change structure: newline (splits a line), ** (restyles a span), ``` (opens a fence → cascades).
        for s in ["\n", "**", "x", "**", "\n"] {
            structural.append(time { tv.insertText(s, replacementRange: tv.selectedRange()) })
        }
        structural.append(time { tv.insertText("```\n", replacementRange: tv.selectedRange()) })
        structural.append(time { tv.insertText("```\n", replacementRange: tv.selectedRange()) })
        func stats(_ a: [Double]) -> [String: Double] {
            let s = a.sorted()
            return ["p50": oneDecimal(s[s.count / 2]), "p95": oneDecimal(s[min(s.count - 1, Int(Double(s.count) * 0.95))]), "max": oneDecimal(s.last ?? 0)]
        }
        report.set("typingAt90pct", ["latinKeystrokeMs": stats(latin), "koreanCompositionStepMs": stats(korean),
                                     "structuralEditMs": stats(structural), "budgetMs": 8.33,
                                     "lastParseMs": oneDecimal(tv.stats.lastParseMs)])
    }

    // MARK: - Writing Tools menus

    /// Research §4 left open whether `writingToolsBehavior = .none` also removes
    /// Writing Tools from the Edit menu and the context menu.
    private func writingToolsMenus() async {
        benchLog("menus")
        wc.editor.loadDetached(Fixture.Documents.editorSample)
        tv.window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: 40, length: 10))
        await frames(2)
        func titles(_ menu: NSMenu?) -> [String] {
            guard let menu else { return [] }
            menu.update()
            return menu.items.flatMap { [$0.title] + titles($0.submenu) }
        }
        let edit = NSApp.mainMenu?.items.first { $0.title == "Edit" }?.submenu
        if let edit {
            let actions = edit.items.flatMap { [$0] + ($0.submenu?.items ?? []) }.compactMap { $0.action.map(NSStringFromSelector) }
            benchLog("edit menu actions: \(actions)")
        }
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: tv.convert(NSPoint(x: 200, y: 120), to: nil), modifierFlags: [],
                                       timestamp: 0, windowNumber: tv.window?.windowNumber ?? 0, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 1)
        let context = event.flatMap { tv.menu(for: $0) }
        let words = ["Writing Tools", "Proofread", "Rewrite", "Summarize", "Apple Intelligence", "Grammar"]
        func hits(_ t: [String]) -> [String] { t.filter { title in words.contains { title.localizedCaseInsensitiveContains($0) } } }
        report.set("writingToolsMenus", [
            "editMenuHits": hits(titles(edit)),
            "contextMenuHits": hits(titles(context)),
            "editMenuItems": titles(edit).filter { !$0.isEmpty },
            "contextMenuItems": titles(context).filter { !$0.isEmpty },
            "writingToolsBehavior": tv.writingToolsBehavior == .none ? "none" : "other",
            "grammarChecking": tv.isGrammarCheckingEnabled,
        ])
    }

    // MARK: - Korean IME

    /// Protocol-level: replays the exact NSTextInputClient calls the 2-Set and
    /// 3-Set Korean input methods make, next to hidden markers.
    private func imeProtocol() async {
        benchLog("imeProtocol")
        wc.editor.loadDetached(Fixture.Documents.editorSample)
        await frames(2)
        // 2-Set typing "한글": every jamo updates the marked syllable; a new syllable commits the previous one.
        let twoSet: [Step] = [.mark("ㅎ"), .mark("하"), .mark("한"), .commit("한"), .mark("ㄱ"), .mark("그"), .mark("글"), .commit("글")]
        // 3-Set typing "한글": final consonants come from their own keys, but the marked strings are the same.
        let threeSet = twoSet
        // Backspace during composition: 닫 → 다 → ㄷ → cancelled, then retype.
        let backspace: [Step] = [.mark("ㄷ"), .mark("다"), .mark("닫"), .mark("다"), .mark("ㄷ"), .mark(""), .mark("ㅇ"), .mark("어"), .commit("어")]

        let s = tv.string as NSString
        func after(_ needle: String) -> Int { NSMaxRange(s.range(of: needle)) }
        func before(_ needle: String) -> Int { s.range(of: needle).location }
        let scenarios: [(String, Int, [Step], String)] = [
            ("after closing ** (bold)", after("**quiet**"), twoSet, "한글"),
            ("inside bold", before("iet**."), twoSet, "한글"),
            ("before [[ link", before("[[Craft"), twoSet, "한글"),
            ("after ]] link (|p:id hidden)", after("|p:\(Fixture.Documents.linkId)]]"), threeSet, "한글"),
            ("after @date chip", after("@2026-11-29"), twoSet, "한글"),
            ("task start (hidden - [ ])", after("- [ ] "), twoSet, "한글"),
            ("heading start (hanging ##)", after("## What"), backspace, "어"),
            ("inside *italic*", before("조용하다*"), twoSet, "한글"),
        ]
        var results: [[String: Any]] = []
        for (name, location, steps, expected) in scenarios {
            results.append(await runIME(name: name, at: location, steps: steps, expected: expected))
            wc.editor.loadDetached(Fixture.Documents.editorSample)
            await frames(1)
        }
        report.set("imeProtocol", results)
    }

    enum Step { case mark(String), commit(String) }

    private func runIME(name: String, at location: Int, steps: [Step], expected: String) async -> [String: Any] {
        tv.setSelectedRange(NSRange(location: location, length: 0))
        await frames(1)
        let before = tv.stats
        var invisibleMarked = 0
        var markedSamples = 0
        for step in steps {
            switch step {
            case .mark(let s):
                let r = tv.hasMarkedText() ? tv.markedRange() : tv.selectedRange()
                tv.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: r)
                if tv.hasMarkedText() {
                    let m = tv.markedRange()
                    if m.length > 0 {
                        markedSamples += 1
                        let a = tv.textStorage!.attributes(at: m.location, effectiveRange: nil)
                        let size = (a[.font] as? NSFont)?.pointSize ?? 0
                        let alpha = (a[.foregroundColor] as? NSColor)?.alphaComponent ?? 1
                        if size < 1 || alpha == 0 { invisibleMarked += 1 }
                    }
                }
            case .commit(let s):
                tv.insertText(s, replacementRange: tv.hasMarkedText() ? tv.markedRange() : tv.selectedRange())
            }
            await frames(1)
        }
        let after = tv.stats
        let text = tv.string as NSString
        let inserted = text.substring(with: NSRange(location: location, length: min((expected as NSString).length, text.length - location)))
        // After commit the inserted text must be visible and styled.
        let a = tv.textStorage!.attributes(at: location, effectiveRange: nil)
        let visibleAfter = ((a[.font] as? NSFont)?.pointSize ?? 0) >= 1
        return [
            "scenario": name,
            "textCorrect": inserted == expected,
            "restylesWhileComposing": after.restylesWhileComposing - before.restylesWhileComposing,
            "deferredFlushes": after.deferredWhileComposing - before.deferredWhileComposing,
            "markedTextInvisibleSamples": invisibleMarked,
            "markedSamples": markedSamples,
            "visibleAfterCommit": visibleAfter,
            "fontAfterCommit": (a[.font] as? NSFont)?.fontName ?? "?",
        ]
    }

    /// Real input method: switch this text view's input context to Korean 2-Set
    /// and send key events through the window, so the actual IME composes.
    private func imeRealKeyboard() async {
        benchLog("imeRealKeyboard")
        wc.editor.loadDetached(Fixture.Documents.editorSample)
        await frames(2)
        guard let ctx = tv.inputContext else { return }
        let id = "com.apple.inputmethod.Korean.2SetKorean"
        guard ctx.keyboardInputSources?.contains(id) == true else {
            report.set("imeReal", ["skipped": "Korean 2-Set not enabled"])
            return
        }
        let previous = ctx.selectedKeyboardInputSource
        ctx.selectedKeyboardInputSource = id
        await frames(5)
        var results: [[String: Any]] = []
        let spots = imeSpots(in: tv.string)
        // g k s r m f → ㅎ ㅏ ㄴ ㄱ ㅡ ㄹ = 한글, then space commits.
        let keys: [(UInt16, String)] = [(5, "g"), (40, "k"), (1, "s"), (15, "r"), (46, "m"), (3, "f"), (49, " ")]
        for (name, location) in spots {
            wc.editor.loadDetached(Fixture.Documents.editorSample)
            await frames(2)
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: location, length: 0))
            await frames(2)
            let before = tv.stats
            var sawMarked = false
            for (code, chars) in keys {
                send(key: code, chars: chars)
                try? await Task.sleep(for: .milliseconds(60))
                if tv.hasMarkedText() { sawMarked = true }
            }
            try? await Task.sleep(for: .milliseconds(150))
            let after = tv.stats
            let text = tv.string as NSString
            let got = text.substring(with: NSRange(location: location, length: min(3, text.length - location)))
            results.append([
                "scenario": name,
                "typed": got,
                "textCorrect": got == "한글 ",
                "imeComposed": sawMarked,
                "restylesWhileComposing": after.restylesWhileComposing - before.restylesWhileComposing,
                "deferredFlushes": after.deferredWhileComposing - before.deferredWhileComposing,
            ])
        }
        ctx.selectedKeyboardInputSource = previous
        report.set("imeReal", results)
    }

    private func send(key: UInt16, chars: String) {
        guard let window = tv.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                        windowNumber: window.windowNumber, context: nil, characters: chars,
                                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: key) {
                window.sendEvent(e)
            }
        }
    }

    // MARK: - Helpers

    /// Lets n "frames" pass: forced layout + display, then a short sleep for the run loop.
    func frames(_ n: Int) async {
        for _ in 0..<n {
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(12))
        }
    }
}

extension MainWindowController {
    /// Debug ▸ Run Editor Benchmarks.
    @objc func runBenchmarks(_ sender: Any?) {
        Task { await MacBench(window: self).run(MacBench.menuSet) }
    }
}
