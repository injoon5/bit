import AppKit
import QuartzCore
import Darwin
import BitKit
@_spi(Checks) import BitTextKit

/// The optimization audit's Mac benchmarks (research/perf/plan.md), on scratch stores:
///
/// - `launch`: process start to the first window, and to its first drawn editor frame.
/// - `openpage` (`-BitSeed YES`, and `-BitSeedM7 YES` for the image page): opening the
///   20k-word page and a page of 48 images as the sidebar does (`open(id)`), to the first frame.
/// - `typingpage` (`-BitSeed YES`): the same keystrokes in a real (saved) page.
/// - `typingjournal` (`-BitSeedJournal N`), `typingembed` (`-BitSeedCollection 500`),
///   `typingimages` (`-BitSeedM7 YES`): per-keystroke cost (as `typing`) in a journal day,
///   on a page with a 500-row `bit-view` table, and on the 48-image page.
/// - `celledit` (`-BitSeedCollection N`): a property write on a row of the open
///   collection until the store's observation delivers it and the window has drawn.
/// - `vault` (`-BitSeedPages 5000`): search (Open Quickly per keystroke: Latin, Korean,
///   초성, `#tag`), a saved search refreshing after an edit, the tree observation after
///   one edit (and the sidebar's own part of a title edit, a new page and its trash),
///   the 200-backlink footer.
/// - `memory` (`-BitSeedPages N` or `-BitSeedExtra N`): physical footprint after opening 50 pages.
extension MacBench {

    func runAudit(_ which: Set<String>) async {
        if which.contains("launch") { await launchFrame() }
        if which.contains("openpage") { await openPages() }
        if which.contains("typingpage") { await typingPage() }
        if which.contains("typingjournal") { await typingJournal() }
        if which.contains("typingembed") { await typingEmbed() }
        if which.contains("typingimages") { await typingImages() }
        if which.contains("celledit") { await cellEdit() }
        if which.contains("vault") { await vault() }
        if which.contains("memory") { await memory() }
    }

    // MARK: - Launch

    /// Milliseconds since this process started (kinfo_proc's start time).
    static func msSinceProcessStart() -> Double {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return -1 }
        let start = info.kp_proc.p_un.__p_starttime
        let startS = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        return (Date().timeIntervalSince1970 - startS) * 1000
    }

    /// Before the bench's first frames: the window is up (LaunchHooks.run).
    func launchMark() {
        report.set("launchToWindowMs", round1(Self.msSinceProcessStart()))
    }

    private func launchFrame() async {
        // The first frame drawn with the page: layout + display, once.
        tv.window?.layoutIfNeeded()
        tv.window?.displayIfNeeded()
        let firstFrame = round1(Self.msSinceProcessStart())
        // A daily note: today's agenda arrives after the page; the frame that draws it (asks-2).
        let t0 = CACurrentMediaTime()
        while !wc.editor.footerHasAgenda, CACurrentMediaTime() - t0 < 10 { await frames(1) }
        tv.window?.layoutIfNeeded()
        tv.window?.displayIfNeeded()
        report.set("launch", ["pages": App.store.summaries().count, "toFirstEditorFrameMs": firstFrame,
                              "toAgendaFrameMs": wc.editor.footerHasAgenda ? round1(Self.msSinceProcessStart()) : -1,
                              "note": "measured after the bench's 10 settle frames; launchToWindowMs is before them"])
    }

    // MARK: - Opening pages as the sidebar does

    private func timeOpen(_ id: String) async -> [String: Any] {
        wc.open(.tasks)       // somewhere else first, so open(id) loads it
        await frames(3)
        let t0 = CACurrentMediaTime()
        wc.open(id)
        let openMs = (CACurrentMediaTime() - t0) * 1000
        tv.window?.layoutIfNeeded()
        tv.window?.displayIfNeeded()
        let firstFrameMs = (CACurrentMediaTime() - t0) * 1000
        return ["openCallMs": round1(openMs), "toFirstFrameMs": round1(firstFrameMs), "utf16": (tv.string as NSString).length]
    }

    /// The 48-image page (made once): 12 sections of a captioned image at a width and a gallery of three.
    private func imagePageId() async -> String? {
        let title = "Forty-eight images"
        if let s = App.store.summaries().first(where: { $0.title == title }) { return s.id }
        let lines = (App.store.page(App.store.summaries().first { $0.title == Store.M7Titles.trip }?.id ?? "")?.body ?? "")
            .components(separatedBy: "\n").filter { $0.hasPrefix("![") }
        guard lines.count >= 4 else { benchLog("no M7 images (-BitSeedM7 YES)"); return nil }
        let plain = lines.map { $0.replacing(/\|[0-9]+\]/, with: "]") }
        var text = "# \(title)\n"
        for k in 0..<12 {
            let widths = [240, 340, 480, 680]
            text += "## Section \(k + 1)\nA paragraph before the picture, long enough to wrap once in the column at the standard width.\n"
            text += plain[k % 4].replacingOccurrences(of: "](", with: "|" + String(widths[k % 4]) + "](") + "\n*Caption \(k + 1)*\nText between.\n"
            text += plain[(k + 1) % 4] + "\n" + plain[(k + 2) % 4] + "\n" + plain[(k + 3) % 4] + "\n*A gallery caption*\n"
        }
        return try? await App.store.createPage(body: text).id
    }

    private func openPages() async {
        benchLog("openpage")
        var out: [String: Any] = [:]
        if let long = App.store.summaries().first(where: { $0.title == SampleDocuments.Titles.long }) {
            out["long20k"] = await timeOpen(long.id)
        }
        if let images = await imagePageId() {
            var r = await timeOpen(images)
            // Until every image has decoded (didLoad), redrawn.
            var arrived = 0
            let o = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { _ in arrived += 1 }
            let t0 = CACurrentMediaTime()
            while CACurrentMediaTime() - t0 < 3 { await frames(1); if arrived > 0, CACurrentMediaTime() - t0 > 0.5 { break } }
            NotificationCenter.default.removeObserver(o)
            r["decodesArrived"] = arrived
            out["images48"] = r
        }
        report.set("openPage", out)
    }

    // MARK: - Typing elsewhere

    /// The `typing` keystrokes (Latin, Korean composition, structural) into `view` at `location`.
    func typeKeystrokes(_ view: BitTextView, at location: Int) async -> [String: Any] {
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: location, length: 0))
        view.scrollRangeToVisible(view.selectedRange())
        await frames(3)
        func time(_ body: () -> Void) -> Double {
            let t0 = CACurrentMediaTime()
            body()
            view.window?.layoutIfNeeded()
            view.window?.displayIfNeeded()
            return (CACurrentMediaTime() - t0) * 1000
        }
        var latin: [Double] = [], korean: [Double] = [], structural: [Double] = []
        let wall0 = CACurrentMediaTime()
        for ch in "quiet tools stay out of the way while you write ".map(String.init) {
            latin.append(time { view.insertText(ch, replacementRange: view.selectedRange()) })
            await Task.yield()
        }
        let latinWall = (CACurrentMediaTime() - wall0) * 1000 / 48
        for _ in 0..<8 {
            for step in ["ㅎ", "하", "한"] {
                korean.append(time { view.setMarkedText(step, selectedRange: NSRange(location: 1, length: 0),
                                                        replacementRange: view.hasMarkedText() ? view.markedRange() : view.selectedRange()) })
            }
            korean.append(time { view.insertText("한", replacementRange: view.markedRange()) })
        }
        for s in ["\n", "**", "x", "**", "\n"] {
            structural.append(time { view.insertText(s, replacementRange: view.selectedRange()) })
        }
        // What follows a keystroke asynchronously (save, observations, a journal row's height): a second of frames.
        let settle0 = CACurrentMediaTime()
        await frames(10)
        // The save lands 0.5 s after typing stops: the longest the main thread stayed busy in the next 1.5 s.
        let stall = await maxMainThreadStall(seconds: 1.5)
        func stats(_ a: [Double]) -> [String: Double] {
            let s = a.sorted()
            return ["p50": round1(s[s.count / 2]), "p95": round1(s[min(s.count - 1, Int(Double(s.count) * 0.95))]), "max": round1(s.last ?? 0)]
        }
        return ["afterSaveMaxStallMs": round1(stall), "latinKeystrokeMs": stats(latin), "koreanCompositionStepMs": stats(korean), "structuralEditMs": stats(structural),
                "latinWallPerKeyMs": round1(latinWall), "tenFramesAfterMs": round1((CACurrentMediaTime() - settle0) * 1000)]
    }

    /// A real page (its session saves each change), for comparison with the detached `typing`.
    private func typingPage() async {
        benchLog("typingpage")
        guard let page = App.store.summaries().first(where: { $0.title == SampleDocuments.Titles.sample }) else { return }
        wc.open(page.id)
        await frames(5)
        report.set("typingPage", await typeKeystrokes(tv, at: (tv.string as NSString).length))
    }

    /// The longest gap between 4 ms timer wakeups on the main thread over `seconds`, minus the 4 ms: a hitch detector.
    func maxMainThreadStall(seconds: Double) async -> Double {
        let t0 = CACurrentMediaTime()
        var last = t0, worst = 0.0
        while last - t0 < seconds {
            try? await Task.sleep(for: .milliseconds(4))
            tv.window?.displayIfNeeded()
            let now = CACurrentMediaTime()
            worst = max(worst, (now - last) * 1000 - 4)
            last = now
        }
        return worst
    }

    private func typingJournal() async {
        benchLog("typingjournal")
        wc.open(.journal)
        await frames(10)
        let journal = wc.content.journal.view
        // Today's day, focused by the journal; else the first day on screen.
        let views = OverlayChecks.all(BitTextView.self, in: journal)
        guard let day = (journal.window?.firstResponder as? BitTextView).flatMap({ v in views.contains(v) ? v : nil }) ?? views.first else {
            benchLog("typingjournal: no day"); return
        }
        report.set("typingJournal", await typeKeystrokes(day, at: (day.string as NSString).length))
    }

    private func typingEmbed() async {
        benchLog("typingembed")
        guard let page = App.store.summaries().first(where: { $0.title == "Big embeds" }) else { benchLog("no Big embeds (-BitSeedCollection)"); return }
        wc.open(page.id)
        await frames(10)
        let at = (tv.string as NSString).range(of: "The end.").location
        guard at != NSNotFound else { return }
        report.set("typingEmbed", await typeKeystrokes(tv, at: at + 4))
    }

    private func typingImages() async {
        benchLog("typingimages")
        guard let id = await imagePageId() else { return }
        wc.open(id)
        await frames(30)
        // In the text between, about two thirds down.
        let ns = tv.string as NSString
        var at = 0
        var search = NSRange(location: 0, length: ns.length)
        for _ in 0..<8 {
            let r = ns.range(of: "Text between.", range: search)
            guard r.location != NSNotFound else { break }
            at = NSMaxRange(r)
            search = NSRange(location: NSMaxRange(r), length: ns.length - NSMaxRange(r))
        }
        report.set("typingImages", await typeKeystrokes(tv, at: at))
    }

    // MARK: - A cell edit's round trip

    private func cellEdit() async {
        benchLog("celledit")
        guard let id = App.store.summaries().first(where: { $0.title == SampleDocuments.Titles.bigCollection })?.id,
              let schema = App.store.page(id)?.schema, let pages = schema.first(where: { $0.name == "Pages" }) else { benchLog("no Big collection"); return }
        wc.open(id)
        await frames(10)
        let rows = App.store.collectionRows(id)
        var delivered = 0
        let observation = App.store.observeCollection(id) { _ in delivered += 1 }
        await frames(3)
        var writes: [Double] = [], roundTrips: [Double] = []
        for k in 0..<10 {
            let row = rows[(k * 37) % rows.count]
            let before = delivered
            let t0 = CACurrentMediaTime()
            try? await App.store.setProp(row.id, key: pages.key, .number(Double(1000 + k)))
            writes.append((CACurrentMediaTime() - t0) * 1000)
            while delivered == before, CACurrentMediaTime() - t0 < 3 { await Task.yield() }
            // The pane's own observation lands in the same turn or the next: let it apply and draw.
            try? await Task.sleep(for: .milliseconds(1))
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            roundTrips.append((CACurrentMediaTime() - t0) * 1000)
            await frames(2)
        }
        observation.cancel()
        func p50(_ a: [Double]) -> Double { round1(a.sorted()[a.count / 2]) }
        report.set("cellEdit", ["rows": rows.count, "view": LaunchOptions.current.collectionKind?.rawValue ?? "table",
                                "writeMsP50": p50(writes), "roundTripMsP50": p50(roundTrips), "roundTripMsMax": round1(roundTrips.max() ?? 0)])
    }

    // MARK: - A 5,000-page vault

    private func vault() async {
        benchLog("vault")
        let summaries = App.store.summaries()
        guard let hub = summaries.first(where: { $0.title == SampleDocuments.Titles.vaultHub }) else { benchLog("no vault (-BitSeedPages)"); return }
        var out: [String: Any] = ["pages": summaries.count]

        // Store calls alone.
        func timed(_ n: Int, _ body: () -> Void) -> Double {
            let t0 = CACurrentMediaTime()
            for _ in 0..<n { body() }
            return round1((CACurrentMediaTime() - t0) * 1000 / Double(n))
        }
        out["summariesFetchMs"] = timed(5) { _ = App.store.summaries() }
        var storeSearch: [String: Any] = [:]
        for q in ["lantern", "등불", "ㄷㅂ", "#travel", "la", "notes 12"] {
            var n = 0
            storeSearch[q] = ["ms": timed(5) { n = App.store.search(q).count }, "results": n]
        }
        out["storeSearch"] = storeSearch

        // Open Quickly, one keystroke at a time (what the field does on each change).
        QuickOpenController.shared.show(for: wc, query: "")
        await frames(3)
        var quickOpen: [String: Any] = [:]
        // perKeyMs: the main thread's part (the title matches shown); toAllResultsMs: until the
        // full-text hits are shown too (the store's search runs off the main thread).
        var completed = false
        QuickOpenController.shared.searchCompleted = { completed = true }
        for q in ["lantern", "등불", "ㄷㅂ", "#travel"] {
            var perKey: [Double] = [], toAll: [Double] = []
            for end in 1...q.count {
                completed = false
                let t0 = CACurrentMediaTime()
                QuickOpenController.shared.setQueryForBench(String(q.prefix(end)))
                NSApp.windows.forEach { $0.displayIfNeeded() }
                perKey.append((CACurrentMediaTime() - t0) * 1000)
                while !completed, CACurrentMediaTime() - t0 < 2 { try? await Task.sleep(for: .milliseconds(1)) }
                NSApp.windows.forEach { $0.displayIfNeeded() }
                toAll.append((CACurrentMediaTime() - t0) * 1000)
                await Task.yield()
            }
            quickOpen[q] = ["perKeyMs": perKey.map(round1), "maxMs": round1(perKey.max() ?? 0),
                            "toAllResultsMs": toAll.map(round1), "toAllResultsMaxMs": round1(toAll.max() ?? 0)]
        }
        QuickOpenController.shared.searchCompleted = nil
        let s0 = CACurrentMediaTime()
        QuickOpenController.shared.show(for: wc, query: "")
        out["quickOpenShowMs"] = round1((CACurrentMediaTime() - s0) * 1000)
        QuickOpenController.shared.close()
        out["quickOpen"] = quickOpen

        // The tree after one title edit: the store's observation of every summary delivers, and the
        // sidebar (observing the same) rebuilds; measured until the window has drawn.
        var trees = 0
        let treeObs = App.store.observeSummaries { _ in trees += 1 }
        await frames(3)
        let some = summaries.first { $0.title.hasPrefix("River notes") } ?? summaries[summaries.count / 2]
        var treeMs: [Double] = []
        // The sidebar's own part of it (rebuilding its rows and updating the outline).
        var sidebarMs: [String: [Double]] = [:]
        // The edited page's row on screen (its ancestors open), so the change lands in shown rows.
        wc.sidebar.reveal(.page(some.id))
        for k in 0..<5 {
            let before = trees
            let t0 = CACurrentMediaTime()
            _ = try? await App.store.updateBody(some.id, body: "# \(some.title) \(k)\nA title change: the sidebar rebuilds.\n")
            while trees == before, CACurrentMediaTime() - t0 < 3 { await Task.yield() }
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            treeMs.append((CACurrentMediaTime() - t0) * 1000)
            await frames(1)
            sidebarMs["titleEdit", default: []].append(wc.sidebar.lastReloadMs)
            await frames(1)
        }
        // A new page next to it, then into the Trash (an insertion and a removal in shown rows).
        for _ in 0..<5 {
            var before = trees
            var t1 = CACurrentMediaTime()
            guard let made = try? await App.store.createPage(title: "Sidebar bench page", parentId: some.parentId) else { break }
            while trees == before, CACurrentMediaTime() - t1 < 3 { await Task.yield() }
            await frames(1)
            sidebarMs["newPage", default: []].append(wc.sidebar.lastReloadMs)
            await frames(2)
            before = trees
            t1 = CACurrentMediaTime()
            try? await App.store.trash(made.id)
            while trees == before, CACurrentMediaTime() - t1 < 3 { await Task.yield() }
            await frames(1)
            sidebarMs["trash", default: []].append(wc.sidebar.lastReloadMs)
            await frames(2)
        }
        treeObs.cancel()
        out["treeAfterEditMs"] = treeMs.map(round1)
        out["sidebarTreeChangeMs"] = sidebarMs.mapValues { $0.map(round1) }

        // A saved search refreshing after an edit makes a page match.
        if let search = try? await App.store.createSearch(name: "Bench search", query: "quietmatch") {
            var results = 0
            let obs = App.store.observeSearchResults("quietmatch") { r in results = r.count }
            await frames(3)
            var refresh: [Double] = []
            for k in 0..<5 {
                let target = summaries[(k * 811) % summaries.count]
                let t0 = CACurrentMediaTime()
                _ = try? await App.store.updateBody(target.id, body: "# \(target.title)\nquietmatch \(k)\n")
                while results < k + 1, CACurrentMediaTime() - t0 < 3 { await Task.yield() }
                refresh.append((CACurrentMediaTime() - t0) * 1000)
                await frames(2)
            }
            obs.cancel()
            out["savedSearchRefreshMs"] = refresh.map(round1)
            try? await App.store.trash(search.id)
        }

        // The hub's footer: 200 backlinks and the mentions.
        out["backlinksFetchMs"] = timed(5) { _ = App.store.backlinks(hub.id) }
        out["mentionsFetchMs"] = timed(3) { _ = App.store.unlinkedMentions(of: hub.id) }
        wc.open(.tasks)
        await frames(3)
        let t0 = CACurrentMediaTime()
        wc.open(hub.id)
        var footerMs = -1.0
        while CACurrentMediaTime() - t0 < 5 {
            tv.window?.layoutIfNeeded()
            tv.window?.displayIfNeeded()
            if let f = OverlayChecks.all(PageFooterView.self, in: wc.editor.view).first, !f.isEmpty { footerMs = (CACurrentMediaTime() - t0) * 1000; break }
            await Task.yield()
        }
        out["hubOpenToFooterMs"] = round1(footerMs)
        out["backlinks"] = App.store.backlinks(hub.id).count

        // Typing in a page of the vault (a real page: each change saves, and the tree observes it).
        if let page = summaries.first(where: { $0.title.hasPrefix("Garden notes") }) {
            wc.open(page.id)
            await frames(5)
            out["typingInVault"] = await typeKeystrokes(tv, at: (tv.string as NSString).length)
        }
        report.set("vault", out)
    }

    // MARK: - Memory after 50 pages

    static func physFootprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? round1(Double(info.phys_footprint) / 1_048_576) : -1
    }

    private func memory() async {
        benchLog("memory")
        let before = Self.physFootprintMB()
        let pages = App.store.summaries().filter { $0.kind == .note }.prefix(50)
        for p in pages {
            wc.open(p.id)
            await frames(2)
        }
        await frames(20)
        report.set("memory", ["pagesOpened": pages.count, "footprintBeforeMB": before, "footprintAfterMB": Self.physFootprintMB()])
    }
}
