import UIKit
import QuartzCore
import BitKit
@_spi(Checks) import BitTextKit

/// Measurements for the iPhone editor. Launch with
/// `-BitPage long -BitBench open,scroll,caret,ime`. Prints one JSON report.
final class IOSBench {
    private let editor: EditorViewController
    private let report = BenchReport()
    private var tv: BitTextView { editor.textView }

    init(editor: EditorViewController) { self.editor = editor }

    func run(_ which: Set<String>) async {
        report.set("font", tv.theme.font.rawValue)
        if which.contains("ime") { await imeProtocol() }
        if which.contains("pagescroll") { await pageScroll() }
        if which.contains("open") || which.contains("scroll") || which.contains("caret") { await openLong() }
        if which.contains("scroll") { await scrollSweep(); await jumps(); await fullLayoutVariant() }
        if which.contains("caret") { await caretAccuracy() }
        report.set("textKit2", tv.isOnTextKit2)
        report.set("textKit1Fallbacks", BitTextView.fallbackCount)
        report.emit()
    }

    private func openLong() async {
        let text = LongText.value
        let t0 = CACurrentMediaTime()
        tv.load(text)
        let loadMs = (CACurrentMediaTime() - t0) * 1000
        await frames(2)
        report.set("open", [
            "words": Fixture.Documents.wordCount(text),
            "lines": tv.document.lines.count,
            "loadMs": oneDecimal(loadMs),
            "fullParseMs": oneDecimal(tv.stats.lastParseMs),
            "fullStyleMs": oneDecimal(tv.stats.lastFullStyleMs),
            "toFirstFrameMs": oneDecimal((CACurrentMediaTime() - t0) * 1000),
            "estimatedHeightAtOpen": oneDecimal(tv.contentSize.height),
        ])
        // The whole document is laid out after open in idle chunks.
        var done: FullLayoutScheduler.Report?
        tv.fullLayout.onComplete = { [weak tv] r in done = r; tv?.setNeedsLayout() }
        let waitStart = CACurrentMediaTime()
        while done == nil, CACurrentMediaTime() - waitStart < 5 { await frames(1) }
        await frames(2)
        if let done {
            report.set("fullLayoutIdle", ["workMs": oneDecimal(done.totalMs), "chunks": done.chunks, "wallMs": oneDecimal(done.wallMs),
                                          "heightAfter": oneDecimal(tv.contentSize.height)])
        }
    }

    /// The page opened with `-BitPage`, swept down and up three times: each
    /// step's main-thread work (scroll, layout, and the drawing Core Animation
    /// commits), the way a frame pays for it. For pages with photos.
    private func pageScroll() async {
        // Images decoded and laid out first (`-BitBenchFirstScroll YES`: the first sweep starts
        // right after the page opens, as a reader's first scroll does, audit).
        let firstScroll = UserDefaults.standard.bool(forKey: "BitBenchFirstScroll")
        try? await Task.sleep(for: firstScroll ? .milliseconds(300) : .seconds(2))
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        let maxY = max(0, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
        let top = -tv.adjustedContentInset.top
        var firstSweep = SweepTrack()
        var firstSweepStats = FrameStats()
        firstSweepStats.expected = 1.0 / 120
        for pass in 0..<3 {
            for down in [true, false] {
                let steps = await sweepSteps(from: down ? top : maxY, to: { down ? maxY : top }, by: down ? 24 : -24) { y in
                    tv.contentOffset = CGPoint(x: 0, y: y)
                    tv.layoutIfNeeded()
                    CATransaction.flush()
                    if pass == 0, down { firstSweep.record(height: tv.contentSize.height, y: y, maxY: maxY) }
                }
                stats.intervals += steps
                if pass == 0, down { firstSweepStats.intervals = steps }
            }
        }
        var summary = stats.summary
        summary["contentHeight"] = Int(tv.contentSize.height)
        summary["over8msSteps"] = stats.intervals.filter { $0 > 1.0 / 120 }.count
        report.set("pageScroll", summary)
        report.set("firstSweepDown", firstSweepStats.summary.merging(firstSweep.summary) { a, _ in a }
            .merging(["afterOpenMs": firstScroll ? 300 : 2000]) { a, _ in a })
    }

    private func scrollSweep(key: String = "scrollSweep") async {
        tv.setContentOffset(CGPoint(x: 0, y: -tv.adjustedContentInset.top), animated: false)
        await frames(3)
        var stats = FrameStats()
        stats.expected = 1.0 / Double(tv.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        var track = SweepTrack()
        var y: CGFloat = -tv.adjustedContentInset.top
        var last: CFTimeInterval = 0
        let step: CGFloat = 40
        await FrameDriver().run { ts in
            if last > 0 { stats.intervals.append(ts - last) }
            last = ts
            let h = self.tv.contentSize.height
            let maxY = max(0, h - self.tv.bounds.height + self.tv.adjustedContentInset.bottom)
            track.record(height: h, y: y, maxY: maxY)
            if y >= maxY { return false }
            y = min(maxY, y + step)
            self.tv.contentOffset = CGPoint(x: 0, y: y)
            return true
        }
        report.set(key, stats.summary.merging(track.summary.merging(["stepPt": step]) { a, _ in a }) { a, _ in a })
    }

    /// The escape hatch: full layout on open, then the same sweep and jumps.
    private func fullLayoutVariant() async {
        tv.load(LongText.value)
        await frames(2)
        let before = tv.contentSize.height
        let t0 = CACurrentMediaTime()
        if let tlm = tv.textLayoutManager { tlm.ensureLayout(for: tlm.documentRange) }
        let ms = (CACurrentMediaTime() - t0) * 1000
        await frames(2)
        report.set("fullLayoutOnOpen", ["ensureLayoutMs": oneDecimal(ms), "heightBefore": oneDecimal(before), "heightAfter": oneDecimal(tv.contentSize.height)])
        await scrollSweep(key: "scrollSweepAfterFullLayout")
        let end = (tv.text as NSString).length
        tv.selectedRange = NSRange(location: end, length: 0)
        tv.scrollRangeToVisible(tv.selectedRange)
        await frames(3)
        let caretEnd = caretVisible()
        tv.selectedRange = NSRange(location: 0, length: 0)
        tv.scrollRangeToVisible(tv.selectedRange)
        await frames(3)
        report.set("jumpsAfterFullLayout", ["endCaretVisible": caretEnd, "startCaretVisible": caretVisible(),
                                            "offsetAtStart": oneDecimal(tv.contentOffset.y)])
    }

    private func jumps() async {
        tv.load(LongText.value)
        await frames(3)
        let end = (tv.text as NSString).length
        tv.selectedRange = NSRange(location: end, length: 0)
        tv.scrollRangeToVisible(tv.selectedRange)
        await frames(3)
        let caretEnd = caretVisible()
        tv.selectedRange = NSRange(location: 0, length: 0)
        tv.scrollRangeToVisible(tv.selectedRange)
        await frames(3)
        report.set("jumps", ["endCaretVisible": caretEnd, "startCaretVisible": caretVisible(), "offsetAtStart": oneDecimal(tv.contentOffset.y)])
    }

    private func caretVisible() -> Bool {
        guard let range = tv.selectedTextRange else { return false }
        let rect = tv.caretRect(for: range.start)
        let visible = CGRect(origin: tv.contentOffset, size: tv.bounds.size)
        return visible.intersects(rect)
    }

    private func caretAccuracy() async {
        var results: [[String: Any]] = []
        for fraction in [0.5, 0.9, 0.99] {
            tv.load(LongText.value)
            await frames(3)
            let maxY = tv.contentSize.height - tv.bounds.height
            tv.contentOffset = CGPoint(x: 0, y: maxY * fraction)
            await frames(3)
            var rng = SystemRandomNumberGenerator()
            var tested = 0, exact = 0, equivalent = 0, worst = 0
            let storage = tv.textStorage
            for _ in 0..<24 {
                let visible = CGRect(origin: tv.contentOffset, size: tv.bounds.size).insetBy(dx: 30, dy: 80)
                guard let a = tv.closestPosition(to: CGPoint(x: visible.minX, y: visible.minY)),
                      let b = tv.closestPosition(to: CGPoint(x: visible.maxX, y: visible.maxY)) else { continue }
                let lo = tv.offset(from: tv.beginningOfDocument, to: a)
                let hi = tv.offset(from: tv.beginningOfDocument, to: b)
                guard lo < hi else { continue }
                var index = -1
                for _ in 0..<50 {
                    let i = Int.random(in: lo..<hi, using: &rng)
                    let ch = (storage.string as NSString).character(at: i)
                    if ch == 10 || ch == 32 { continue }
                    if let f = storage.attribute(.font, at: i, effectiveRange: nil) as? UIFont, f.pointSize < 1 { continue }
                    index = i
                    break
                }
                guard index >= 0, let start = tv.position(from: tv.beginningOfDocument, offset: index),
                      let end = tv.position(from: start, offset: 1), let range = tv.textRange(from: start, to: end) else { continue }
                let rect = tv.firstRect(for: range)
                guard !rect.isNull, rect.width > 0 else { continue }
                let point = CGPoint(x: rect.minX + rect.width * 0.25, y: rect.midY)
                tested += 1
                guard let pos = tv.closestPosition(to: point) else { continue }
                let got = tv.offset(from: tv.beginningOfDocument, to: pos)
                if got == index { exact += 1; equivalent += 1 } else if onlyHiddenMarkers(between: got, index, in: tv.textStorage) { equivalent += 1 } else {
                    worst = max(worst, abs(got - index))
                }
            }
            results.append(["at": "\(Int(fraction * 100))%", "tested": tested, "apiExact": exact,
                            "apiVisuallyCorrect": equivalent, "worstMissChars": worst])
        }
        report.set("tapToCaret", results)
    }

    private func imeProtocol() async {
        enum Step { case mark(String), commit(String) }
        let twoSet: [Step] = [.mark("ㅎ"), .mark("하"), .mark("한"), .commit("한"), .mark("ㄱ"), .mark("그"), .mark("글"), .commit("글")]
        let spots = imeSpots(in: Fixture.Documents.editorSample)
        var results: [[String: Any]] = []
        for (name, location) in spots {
            tv.load(Fixture.Documents.editorSample)
            tv.becomeFirstResponder()
            tv.selectedRange = NSRange(location: location, length: 0)
            await frames(2)
            let before = tv.stats
            var invisible = 0
            for step in twoSet {
                switch step {
                case .mark(let m):
                    tv.setMarkedText(m, selectedRange: NSRange(location: (m as NSString).length, length: 0))
                    if let mr = tv.markedTextRange {
                        let o = tv.offset(from: tv.beginningOfDocument, to: mr.start)
                        let f = tv.textStorage.attribute(.font, at: o, effectiveRange: nil) as? UIFont
                        if (f?.pointSize ?? 0) < 1 { invisible += 1 }
                    }
                case .commit:
                    tv.unmarkText()
                }
                await frames(1)
            }
            let after = tv.stats
            let got = (tv.text as NSString).substring(with: NSRange(location: location, length: 2))
            results.append(["scenario": name, "textCorrect": got == "한글",
                            "restylesWhileComposing": after.restylesWhileComposing - before.restylesWhileComposing,
                            "deferredFlushes": after.deferredWhileComposing - before.deferredWhileComposing,
                            "markedTextInvisibleSamples": invisible])
        }
        tv.resignFirstResponder()
        report.set("imeProtocol", results)
    }
}

/// A collection with many rows: `-BitFixtureRows 500 -BitBench collection
/// [-BitCollectionKind table|list|gallery|calendar] [-BitCollectionGroup Status]`.
/// Open time (push to the screen on the window), then the relayout after the
/// page's text grows a line. The view is grouped by the named column, or not grouped.
final class CollectionBench {
    private let library: LibraryViewController
    private let report = BenchReport()

    init(library: LibraryViewController) { self.library = library }

    func run() async {
        try? await Task.sleep(for: .seconds(1))
        guard let id = App.page(matching: Fixture.Titles.bigCollection)?.id else { benchLog("no Big collection"); return }
        let rows = App.store.collectionRows(id).count
        let view = LaunchOptions.current.collectionKind?.rawValue ?? "table"
        // Grouped or not, as asked (the store keeps the last run's views).
        if let page = App.store.page(id) {
            let kind = LaunchOptions.current.collectionKind ?? .table
            let key = LaunchOptions.current.collectionGroup.flatMap { name in page.schema?.first { $0.name.lowercased() == name.lowercased() }?.key }
            var views = CollectionView.complete(page.views)
            // `-BitBenchFiltered YES` (audit): two filters matched by Any, as the Mac's grouped bench.
            let filters: [CollectionView.Filter] = !UserDefaults.standard.bool(forKey: "BitBenchFiltered") ? [] : [
                page.schema?.first { $0.name == "Status" }.map { .init(key: $0.key, op: .isNot, value: "Gone") },
                page.schema?.first { $0.name == "Pages" }.map { .init(key: $0.key, op: .greaterThan, value: "0") },
            ].compactMap { $0 }
            if let i = views.firstIndex(where: { $0.kind == kind }), views[i].group != key || views[i].filters != filters {
                views[i].group = key
                views[i].filters = filters
                views[i].match = .any
                try? await App.store.setViews(id, views)
            }
        }
        let grouped = LaunchOptions.current.collectionGroup
        let filtered = UserDefaults.standard.bool(forKey: "BitBenchFiltered")
        let t0 = CACurrentMediaTime()
        let vc = CollectionViewController(collectionId: id)
        library.navigationController?.pushViewController(vc, animated: false)
        while vc.viewIfLoaded?.window == nil, CACurrentMediaTime() - t0 < 5 { await frames(1) }
        vc.collectionView.layoutIfNeeded()
        let openMs = (CACurrentMediaTime() - t0) * 1000
        benchLog("collection \(rows) rows, \(view): open to appeared \(Int(openMs)) ms")
        await frames(3)
        // A line more of text: the rows below it move down.
        let tv = vc.textView
        let end = (tv.text as NSString).length
        tv.selectedRange = NSRange(location: end, length: 0)
        let line = "\nA line that makes the text taller."
        tv.insertText(line)
        let r0 = CACurrentMediaTime()
        vc.collectionView.layoutIfNeeded()
        let relayoutMs = (CACurrentMediaTime() - r0) * 1000
        benchLog("collection text height change, \(rows) rows, \(view): relayout \(String(format: "%.1f", relayoutMs)) ms")
        tv.selectedRange = NSRange(location: end, length: (line as NSString).length)
        tv.deleteBackward()
        tv.resignFirstResponder()
        try? await Task.sleep(for: .milliseconds(500))

        // Audit: the main-thread work per 40 pt step down the whole view (rows made, laid out, drawn).
        let cv: UICollectionView = vc.collectionView
        cv.contentOffset.y = -cv.adjustedContentInset.top
        cv.layoutIfNeeded()
        var work = FrameStats()
        work.expected = 1.0 / 120
        let bottom = { max(-cv.adjustedContentInset.top, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom) }
        work.intervals = await sweepSteps(from: cv.contentOffset.y, to: { bottom() }, by: 40, yieldEvery: 8) { y in
            cv.contentOffset = CGPoint(x: cv.contentOffset.x, y: y)
            cv.layoutIfNeeded()
            CATransaction.flush()
        }
        var sweep = work.summary
        sweep["over8msSteps"] = work.intervals.filter { $0 > 1.0 / 120 }.count
        sweep["contentHeight"] = Int(cv.contentSize.height)
        cv.contentOffset.y = -cv.adjustedContentInset.top
        try? await Task.sleep(for: .milliseconds(500))

        // Audit: a cell edit's round trip, a row's Author written to the store until the screen has
        // applied the refresh and drawn it (three edits).
        var edits: [[String: Any]] = []
        if let rowId = App.store.collectionRows(id).first?.id,
           let author = App.store.page(id)?.schema?.first(where: { $0.name == "Author" })?.key {
            for n in 0..<3 {
                var applied: CFTimeInterval?
                vc.onApply = { applied = CACurrentMediaTime() }
                let e0 = CACurrentMediaTime()
                try? await App.store.setProp(rowId, key: author, .text("Edited author \(n)"))
                let storeMs = (CACurrentMediaTime() - e0) * 1000
                while applied == nil, CACurrentMediaTime() - e0 < 3 { await frames(1) }
                let appliedMs = ((applied ?? CACurrentMediaTime()) - e0) * 1000
                await frames(1)
                edits.append(["storeMs": oneDecimal(storeMs), "toAppliedMs": oneDecimal(appliedMs), "toFrameMs": oneDecimal((CACurrentMediaTime() - e0) * 1000)])
                vc.onApply = nil
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        report.set("collection", ["rows": rows, "view": view, "groupedBy": grouped ?? "none", "filtered": filtered,
                                  "openToAppearedMs": oneDecimal(openMs), "textHeightRelayoutMs": oneDecimal(relayoutMs),
                                  "sweepStepWork": sweep, "cellEdit": edits])
        report.emit()
    }
}

/// The journal stream: `-BitFixtureDays 365 -BitBench journal`.
/// Open time (push to the first laid-out days), then a sweep down the whole
/// stream and back up: per frame from the display link, and per step the
/// main-thread work a frame pays (scroll, cells, text layout, the commit).
final class JournalBench {
    private let library: LibraryViewController
    private let report = BenchReport()

    init(library: LibraryViewController) { self.library = library }

    func run() async {
        try? await Task.sleep(for: .seconds(1))
        let days = App.store.journalDays()
        let t0 = CACurrentMediaTime()
        let vc = JournalViewController()
        var firstLayout: Double?
        var stream: UICollectionView?
        vc.onFirstLayout = { cv in firstLayout = (CACurrentMediaTime() - t0) * 1000; stream = cv }
        library.navigationController?.pushViewController(vc, animated: false)
        let start = CACurrentMediaTime()
        while firstLayout == nil, CACurrentMediaTime() - start < 5 { await frames(1) }
        await frames(1)
        let firstFrame = (CACurrentMediaTime() - t0) * 1000
        guard let cv = stream else { benchLog("journal: no first layout"); return }
        report.set("open", ["days": days.count, "blankDays": days.filter(\.isBlank).count,
                            "toFirstLayoutMs": oneDecimal(firstLayout ?? -1), "toFirstFrameMs": oneDecimal(firstFrame),
                            "visibleDays": cv.visibleCells.count])
        benchLog("journal open \(oneDecimal(firstLayout ?? -1)) ms, \(days.count) days")
        try? await Task.sleep(for: .milliseconds(500))

        // Display-link sweep: 40 pt a frame (a brisk flick), down then up.
        var stats = FrameStats()
        stats.expected = 1.0 / Double(cv.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        var last: CFTimeInterval = 0
        var down = true
        var y = cv.contentOffset.y
        var steps = 0
        await FrameDriver().run { ts in
            if last > 0 { stats.intervals.append(ts - last) }
            last = ts
            let top = -cv.adjustedContentInset.top
            let maxY = max(top, cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom)
            if down && y >= maxY { down = false }
            if !down && y <= top { return false }
            y = down ? min(maxY, y + 40) : max(top, y - 40)
            cv.contentOffset = CGPoint(x: 0, y: y)
            steps += 1
            return steps < 20000
        }
        report.set("sweep", stats.summary.merging(["stepPt": 40, "contentHeight": Int(cv.contentSize.height)]) { a, _ in a })

        // Main-thread work per step (the Simulator's display link isn't a phone's).
        var work = FrameStats()
        work.expected = 1.0 / 120
        cv.contentOffset.y = -cv.adjustedContentInset.top
        cv.layoutIfNeeded()
        for downward in [true, false] {
            let top = { -cv.adjustedContentInset.top }
            let maxY = { max(top(), cv.contentSize.height - cv.bounds.height + cv.adjustedContentInset.bottom) }
            work.intervals += await sweepSteps(from: cv.contentOffset.y, to: { downward ? maxY() : top() }, by: downward ? 24 : -24) { y in
                cv.contentOffset = CGPoint(x: 0, y: y)
                cv.layoutIfNeeded()
                CATransaction.flush()
            }
        }
        var summary = work.summary
        summary["stepPt"] = 24
        summary["over8msSteps"] = work.intervals.filter { $0 > 1.0 / 120 }.count
        report.set("stepWork", summary)
        report.emit()
        benchLog("journal done")
    }
}

/// Waits `n` display refreshes.
private func frames(_ n: Int) async {
    var c = 0
    await FrameDriver().run { _ in c += 1; return c < n }
}
