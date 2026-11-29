import AppKit
import QuartzCore
import BitKit
import BitTextKit

/// M0 measurements for the Mac editor. Run with `-BitBench open,scroll,caret,ime`
/// or Debug ▸ Run Editor Benchmarks. Prints one JSON report (`BITBENCH-BEGIN`).
final class MacBench {
    private let wc: MainWindowController
    private let report = BenchReport()
    private var tv: BitTextView { wc.editor.textView }
    private var scrollView: NSScrollView { wc.editor.scrollView }

    init(window: MainWindowController) { wc = window }

    func run(_ which: Set<String>) async {
        report.set("platform", "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        report.set("font", tv.engine.theme.font.rawValue)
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
            "words": SampleDocuments.wordCount(text),
            "utf16": (text as NSString).length,
            "lines": tv.engine.document.lines.count,
            "loadMs": round1(loadMs),
            "fullParseMs": round1(tv.engine.stats.lastParseMs),
            "fullStyleMs": round1(tv.engine.stats.lastFullStyleMs),
            "toFirstFrameMs": round1(firstFrameMs),
            "estimatedHeightAtOpen": round1(tv.frame.height),
        ])
        // M1: the whole document is laid out after open in idle chunks (M0-4).
        var report: FullLayoutScheduler.Report?
        tv.fullLayout.onComplete = { [weak tv] r in report = r; tv?.needsLayout = true }
        let waitStart = CACurrentMediaTime()
        while report == nil, CACurrentMediaTime() - waitStart < 5 { await frames(1) }
        await frames(2)
        if let report {
            self.report.set("fullLayoutIdle", [
                "workMs": round1(report.totalMs), "chunks": report.chunks, "wallMs": round1(report.wallMs),
                "heightAfter": round1(tv.frame.height),
            ])
        }
    }

    // MARK: - A collection with many rows (M4)

    /// `-BitSeedCollection 500 -BitBench collection [-BitCollectionKind table|list|gallery|calendar]`:
    /// open time, a scroll sweep through the page, and sort + filter time.
    private func collection() async {
        benchLog("collection")
        guard let id = App.store.summaries().first(where: { $0.title == "Big collection" })?.id else { benchLog("no Big collection"); return }
        let rows = App.store.collectionRows(id)
        let t0 = CACurrentMediaTime()
        wc.open(id)
        // Until the pane has laid out its rows.
        // The calendar is six weeks tall whatever the row count; the other views grow with the rows.
        let calendar = UserDefaults.standard.string(forKey: "BitCollectionKind") == "calendar"
        while (scrollView.documentView?.frame.height ?? 0) < (calendar ? 900 : 2000), CACurrentMediaTime() - t0 < 5 { await frames(1) }
        await frames(2)
        let openMs = (CACurrentMediaTime() - t0) * 1000
        let clip = scrollView.contentView
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        var y: CGFloat = 0
        let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
        var i = 0
        while y < maxY {
            y = min(maxY, y + 40)
            let s0 = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            stats.intervals.append(CACurrentMediaTime() - s0)
            i += 1
            if i % 8 == 0 { await Task.yield() }
        }
        // Sorting and filtering are a pure pass over the rows (CollectionQuery).
        let snap = CollectionSnapshot(page: App.store.page(id)!, rows: rows)
        let status = snap.schema.first { $0.name == "Status" }!, pages = snap.schema.first { $0.name == "Pages" }!
        let view = CollectionView(kind: .table, sort: .init(key: pages.key, descending: true), filters: [.init(key: status.key, op: .is, value: "Done")])
        let q0 = CACurrentMediaTime()
        var shown = 0
        for _ in 0..<20 { shown = CollectionQuery.apply(view, schema: snap.schema, rows: rows).count }
        let queryMs = (CACurrentMediaTime() - q0) * 1000 / 20
        let r0 = CACurrentMediaTime()
        for _ in 0..<5 { _ = App.store.collectionRows(id) }
        let fetchMs = (CACurrentMediaTime() - r0) * 1000 / 5
        report.set("collection", [
            "rows": rows.count, "view": UserDefaults.standard.string(forKey: "BitCollectionKind") ?? "table",
            "openToLaidOutMs": round1(openMs), "documentHeight": round1(scrollView.documentView?.frame.height ?? 0),
            "scroll": stats.summary, "sortFilterMs": round1(queryMs), "matched": shown, "fetchRowsMs": round1(fetchMs),
        ])
    }

    // MARK: - The journal stream (M5)

    /// `-BitSeedJournal 365 -BitBench journal`: open the stream, then a scroll
    /// sweep from today to the oldest day (each step lays out and draws).
    private func journal() async {
        benchLog("journal")
        let journal = wc.content.journal
        let t0 = CACurrentMediaTime()
        wc.open(ContentController.journalId)
        while journal.table.numberOfRows < 2, CACurrentMediaTime() - t0 < 5 { await frames(1) }
        journal.view.window?.layoutIfNeeded()
        journal.view.window?.displayIfNeeded()
        let openMs = (CACurrentMediaTime() - t0) * 1000
        await frames(3)
        let sv = journal.scrollView
        let clip = sv.contentView
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        var y: CGFloat = 0
        var i = 0
        while true {
            let maxY = max(0, journal.table.frame.height - clip.bounds.height)
            guard y < maxY else { break }
            y = min(maxY, y + 40)
            let s0 = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(clip)
            sv.window?.layoutIfNeeded()
            sv.window?.displayIfNeeded()
            stats.intervals.append(CACurrentMediaTime() - s0)
            i += 1
            if i % 8 == 0 { await Task.yield() }
        }
        report.set("journal", [
            "days": journal.rows.filter { if case .day = $0 { true } else { false } }.count,
            "openToDrawnMs": round1(openMs), "height": round1(journal.table.frame.height), "scroll": stats.summary,
        ])
    }

    // MARK: - Scrolling

    private func scrollSweep(key: String = "scrollSweep") async {
        benchLog(key)
        tv.scrollToBeginningOfDocument(nil)
        await frames(3)
        // Each step scrolls, then forces layout + display synchronously and
        // times the main-thread work. No vsync needed (works with the screen
        // locked); a step slower than the frame budget is a dropped frame.
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        var heights: [CGFloat] = []
        var knobBackwards = 0
        var lastKnob: CGFloat = 0
        let step: CGFloat = 40   // ≈ 4,800 pt/s at 120 Hz: a brisk trackpad scroll
        let clip = scrollView.contentView
        var y: CGFloat = 0
        var i = 0
        while true {
            let height = tv.frame.height
            heights.append(height)
            let maxY = max(0, height - clip.bounds.height)
            let knob = maxY > 0 ? y / maxY : 0
            if knob + 0.0005 < lastKnob { knobBackwards += 1 }
            lastKnob = knob
            if y >= maxY { break }
            y = min(maxY, y + step)
            let t0 = CACurrentMediaTime()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(clip)
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            stats.intervals.append(CACurrentMediaTime() - t0)
            i += 1
            if i % 8 == 0 { await Task.yield() }
        }
        var changes = 0
        var maxJump: CGFloat = 0
        for i in 1..<max(1, heights.count) where heights[i] != heights[i - 1] {
            changes += 1
            maxJump = max(maxJump, abs(heights[i] - heights[i - 1]))
        }
        report.set(key, stats.summary.merging([
            "method": "per-step main-thread work (scroll + layout + display), budget 8.33 ms",
            "stepPt": step,
            "heightChanges": changes,
            "maxHeightJumpPt": round1(maxJump),
            "heightMin": round1(heights.min() ?? 0),
            "heightMax": round1(heights.max() ?? 0),
            "heightAtEnd": round1(heights.last ?? 0),
            "knobMovedBackwardFrames": knobBackwards,
        ]) { a, _ in a })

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
            "gapBelowLastLinePt": round1(gap),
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
            if got == index { clickExact += 1; clickEquivalent += 1 } else if onlyHiddenBetween(got, index) {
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

    /// True when every character between a and b is a collapsed (zero-width) marker.
    private func onlyHiddenBetween(_ a: Int, _ b: Int) -> Bool {
        let lo = min(a, b), hi = max(a, b)
        guard let storage = tv.textStorage, hi <= storage.length else { return false }
        for i in lo..<hi {
            let f = storage.attribute(.font, at: i, effectiveRange: nil) as? NSFont
            if (f?.pointSize ?? 10) >= 1 { return false }
        }
        return true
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
        report.set("fullLayoutOnOpen", ["ensureLayoutMs": round1(ms), "heightBefore": round1(before),
                                        "heightAfter": round1(tv.frame.height)])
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
        let lineIdx = tv.engine.document.lineIndex(containing: target)
        let line = tv.engine.document.lines[(lineIdx..<tv.engine.document.lines.count).first {
            if case .paragraph = tv.engine.document.lines[$0].style.block { return tv.engine.document.lines[$0].length > 40 }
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
            return ["p50": round1(s[s.count / 2]), "p95": round1(s[min(s.count - 1, Int(Double(s.count) * 0.95))]), "max": round1(s.last ?? 0)]
        }
        report.set("typingAt90pct", ["latinKeystrokeMs": stats(latin), "koreanCompositionStepMs": stats(korean),
                                     "structuralEditMs": stats(structural), "budgetMs": 8.33,
                                     "lastParseMs": round1(tv.engine.stats.lastParseMs)])
    }

    // MARK: - Writing Tools menus

    /// Research §4 left open whether `writingToolsBehavior = .none` also removes
    /// Writing Tools from the Edit menu and the context menu.
    private func writingToolsMenus() async {
        benchLog("menus")
        wc.editor.loadDetached(SampleDocuments.editorSample)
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
        wc.editor.loadDetached(SampleDocuments.editorSample)
        await frames(2)
        // 2-Set typing "한글": every jamo updates the marked syllable; a new syllable commits the previous one.
        let twoSet: [Step] = [.mark("ㅎ"), .mark("하"), .mark("한"), .commit("한"), .mark("ㄱ"), .mark("그"), .mark("글"), .commit("글")]
        // 3-Set typing "한글": final consonants come from their own keys; same protocol, different marked strings.
        let threeSet: [Step] = [.mark("ㅎ"), .mark("하"), .mark("한"), .commit("한"), .mark("ㄱ"), .mark("그"), .mark("글"), .commit("글")]
        // Backspace during composition: 한 → 하 → ㅎ → cancelled, then retype.
        let backspace: [Step] = [.mark("ㄷ"), .mark("다"), .mark("닫"), .mark("다"), .mark("ㄷ"), .mark(""), .mark("ㅇ"), .mark("어"), .commit("어")]

        let s = tv.string as NSString
        func after(_ needle: String) -> Int { NSMaxRange(s.range(of: needle)) }
        func before(_ needle: String) -> Int { s.range(of: needle).location }
        let scenarios: [(String, Int, [Step], String)] = [
            ("after closing ** (bold)", after("**quiet**"), twoSet, "한글"),
            ("inside bold", before("iet**."), twoSet, "한글"),
            ("before [[ link", before("[[Craft"), twoSet, "한글"),
            ("after ]] link (|p:id hidden)", after("|p:01JD8Y2K]]"), threeSet, "한글"),
            ("after @date chip", after("@2026-11-29"), twoSet, "한글"),
            ("task start (hidden - [ ])", after("- [ ] "), twoSet, "한글"),
            ("heading start (hanging ##)", after("## What"), backspace, "어"),
            ("inside *italic*", before("조용하다*"), twoSet, "한글"),
        ]
        var results: [[String: Any]] = []
        for (name, location, steps, expected) in scenarios {
            results.append(await runIME(name: name, at: location, steps: steps, expected: expected))
            wc.editor.loadDetached(SampleDocuments.editorSample)
            await frames(1)
        }
        report.set("imeProtocol", results)
    }

    enum Step { case mark(String), commit(String) }

    private func runIME(name: String, at location: Int, steps: [Step], expected: String) async -> [String: Any] {
        tv.setSelectedRange(NSRange(location: location, length: 0))
        await frames(1)
        let before = tv.engine.stats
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
        let after = tv.engine.stats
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
        wc.editor.loadDetached(SampleDocuments.editorSample)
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
        let s = tv.string as NSString
        let spots: [(String, Int)] = [
            ("after closing ** (bold)", NSMaxRange(s.range(of: "**quiet**"))),
            ("before [[ link", s.range(of: "[[Craft").location),
            ("after @date", NSMaxRange(s.range(of: "@2026-11-29"))),
            ("task start", NSMaxRange(s.range(of: "- [ ] "))),
        ]
        // g k s r m f → ㅎ ㅏ ㄴ ㄱ ㅡ ㄹ = 한글, then space commits.
        let keys: [(UInt16, String)] = [(5, "g"), (40, "k"), (1, "s"), (15, "r"), (46, "m"), (3, "f"), (49, " ")]
        for (name, location) in spots {
            wc.editor.loadDetached(SampleDocuments.editorSample)
            await frames(2)
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: location, length: 0))
            await frames(2)
            let before = tv.engine.stats
            var sawMarked = false
            for (code, chars) in keys {
                send(key: code, chars: chars)
                try? await Task.sleep(for: .milliseconds(60))
                if tv.hasMarkedText() { sawMarked = true }
            }
            try? await Task.sleep(for: .milliseconds(150))
            let after = tv.engine.stats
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
    private func frames(_ n: Int) async {
        for _ in 0..<n {
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    private func round1(_ v: Double) -> Double { (v * 10).rounded() / 10 }
    private func round1(_ v: CGFloat) -> Double { (Double(v) * 10).rounded() / 10 }
}

/// Calls a closure on every display refresh until it returns false.
final class FrameDriver: NSObject {
    private weak var view: NSView?
    private var link: CADisplayLink?
    private var body: ((CFTimeInterval) -> Bool)?
    private var done: CheckedContinuation<Void, Never>?

    init(view: NSView) { self.view = view }

    func run(_ body: @escaping (CFTimeInterval) -> Bool) async {
        guard let view else { return }
        self.body = body
        await withCheckedContinuation { c in
            done = c
            link = view.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        if body?(link.timestamp) != true {
            link.invalidate()
            self.link = nil
            body = nil
            done?.resume()
            done = nil
        }
    }
}


/// The 20k-word benchmark document, built once.
enum LongText {
    static let value = SampleDocuments.longDocument()
}
