import UIKit
import QuartzCore
import BitKit
@_spi(Checks) import BitTextKit

/// M0 measurements for the iPhone editor. Launch with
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
            "words": SampleDocuments.wordCount(text),
            "lines": tv.document.lines.count,
            "loadMs": round1(loadMs),
            "fullParseMs": round1(tv.stats.lastParseMs),
            "fullStyleMs": round1(tv.stats.lastFullStyleMs),
            "toFirstFrameMs": round1((CACurrentMediaTime() - t0) * 1000),
            "estimatedHeightAtOpen": round1(tv.contentSize.height),
        ])
        // M1: the whole document is laid out after open in idle chunks (M0-4).
        var done: FullLayoutScheduler.Report?
        tv.fullLayout.onComplete = { [weak tv] r in done = r; tv?.setNeedsLayout() }
        let waitStart = CACurrentMediaTime()
        while done == nil, CACurrentMediaTime() - waitStart < 5 { await frames(1) }
        await frames(2)
        if let done {
            report.set("fullLayoutIdle", ["workMs": round1(done.totalMs), "chunks": done.chunks, "wallMs": round1(done.wallMs),
                                          "heightAfter": round1(tv.contentSize.height)])
        }
    }

    /// The page opened with `-BitPage`, swept down and up three times: each
    /// step's main-thread work (scroll, layout, and the drawing Core Animation
    /// commits), the way a frame pays for it. For pages with photos.
    private func pageScroll() async {
        try? await Task.sleep(for: .seconds(2))          // images decoded and laid out first
        var stats = FrameStats()
        stats.expected = 1.0 / 120
        let maxY = max(0, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
        let top = -tv.adjustedContentInset.top
        for _ in 0..<3 {
            for down in [true, false] {
                stats.intervals += await sweepSteps(from: down ? top : maxY, to: { down ? maxY : top }, by: down ? 24 : -24) { y in
                    tv.contentOffset = CGPoint(x: 0, y: y)
                    tv.layoutIfNeeded()
                    CATransaction.flush()
                }
            }
        }
        report.set("pageScroll", stats.summary.merging(["contentHeight": Int(tv.contentSize.height)]) { a, _ in a })
    }

    private func scrollSweep(key: String = "scrollSweep") async {
        tv.setContentOffset(CGPoint(x: 0, y: -tv.adjustedContentInset.top), animated: false)
        await frames(3)
        var stats = FrameStats()
        stats.expected = 1.0 / Double(tv.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        var heights: [CGFloat] = []
        var knobBack = 0
        var lastKnob: CGFloat = 0
        var y: CGFloat = -tv.adjustedContentInset.top
        var last: CFTimeInterval = 0
        let step: CGFloat = 40
        await FrameDriver().run { ts in
            if last > 0 { stats.intervals.append(ts - last) }
            last = ts
            let h = self.tv.contentSize.height
            heights.append(h)
            let maxY = max(0, h - self.tv.bounds.height + self.tv.adjustedContentInset.bottom)
            let knob = maxY > 0 ? y / maxY : 0
            if knob + 0.0005 < lastKnob { knobBack += 1 }
            lastKnob = knob
            if y >= maxY { return false }
            y = min(maxY, y + step)
            self.tv.contentOffset = CGPoint(x: 0, y: y)
            return true
        }
        var changes = 0
        var maxJump: CGFloat = 0
        for i in 1..<max(1, heights.count) where heights[i] != heights[i - 1] {
            changes += 1
            maxJump = max(maxJump, abs(heights[i] - heights[i - 1]))
        }
        report.set(key, stats.summary.merging([
            "stepPt": step, "heightChanges": changes, "maxHeightJumpPt": round1(maxJump),
            "heightMin": round1(heights.min() ?? 0), "heightMax": round1(heights.max() ?? 0),
            "knobMovedBackwardFrames": knobBack,
        ]) { a, _ in a })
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
        report.set("fullLayoutOnOpen", ["ensureLayoutMs": round1(ms), "heightBefore": round1(before), "heightAfter": round1(tv.contentSize.height)])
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
                                            "offsetAtStart": round1(tv.contentOffset.y)])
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
        report.set("jumps", ["endCaretVisible": caretEnd, "startCaretVisible": caretVisible(), "offsetAtStart": round1(tv.contentOffset.y)])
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
                if got == index { exact += 1; equivalent += 1 } else if onlyHidden(got, index) { equivalent += 1 } else {
                    worst = max(worst, abs(got - index))
                }
            }
            results.append(["at": "\(Int(fraction * 100))%", "tested": tested, "apiExact": exact,
                            "apiVisuallyCorrect": equivalent, "worstMissChars": worst])
        }
        report.set("tapToCaret", results)
    }

    private func onlyHidden(_ a: Int, _ b: Int) -> Bool {
        let lo = min(a, b), hi = max(a, b)
        for i in lo..<hi {
            let f = tv.textStorage.attribute(.font, at: i, effectiveRange: nil) as? UIFont
            if (f?.pointSize ?? 10) >= 1 { return false }
        }
        return true
    }

    private func imeProtocol() async {
        enum Step { case mark(String), commit(String) }
        let twoSet: [Step] = [.mark("ㅎ"), .mark("하"), .mark("한"), .commit("한"), .mark("ㄱ"), .mark("그"), .mark("글"), .commit("글")]
        let s = SampleDocuments.editorSample as NSString
        let spots: [(String, Int)] = [
            ("after closing ** (bold)", NSMaxRange(s.range(of: "**quiet**"))),
            ("before [[ link", s.range(of: "[[Craft").location),
            ("after @date", NSMaxRange(s.range(of: "@2026-11-29"))),
            ("task start", NSMaxRange(s.range(of: "- [ ] "))),
        ]
        var results: [[String: Any]] = []
        for (name, location) in spots {
            tv.load(SampleDocuments.editorSample)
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

    private func frames(_ n: Int) async {
        var c = 0
        await FrameDriver().run { _ in c += 1; return c < n }
    }
}

/// A collection with many rows (M4): `-BitSeedCollection 500 -BitBench collection
/// [-BitCollectionKind table|list|gallery|calendar]`. Open time (push to the
/// screen on the window), then the relayout after the page's text grows a line.
final class CollectionBench {
    private let library: LibraryViewController
    private let report = BenchReport()

    init(library: LibraryViewController) { self.library = library }

    func run() async {
        try? await Task.sleep(for: .seconds(1))
        guard let id = App.page(matching: SampleDocuments.Titles.bigCollection)?.id else { benchLog("no Big collection"); return }
        let rows = App.store.collectionRows(id).count
        let view = LaunchOptions.current.collectionKind?.rawValue ?? "table"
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
        report.set("collection", ["rows": rows, "view": view, "openToAppearedMs": round1(openMs), "textHeightRelayoutMs": round1(relayoutMs)])
        report.emit()
    }

    private func frames(_ n: Int) async {
        var c = 0
        await FrameDriver().run { _ in c += 1; return c < n }
    }
}

/// The journal stream (5-1): `-BitSeedJournal 365 -BitBench journal`.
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
                            "toFirstLayoutMs": round1(firstLayout ?? -1), "toFirstFrameMs": round1(firstFrame),
                            "visibleDays": cv.visibleCells.count])
        benchLog("journal open \(round1(firstLayout ?? -1)) ms, \(days.count) days")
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

    private func frames(_ n: Int) async {
        var c = 0
        await FrameDriver().run { _ in c += 1; return c < n }
    }
}
