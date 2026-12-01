import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// Checks for the design work (research/design-review), on scratch stores.
///
/// - `-BitShow overlaps` on a `-BitSeed YES -BitSeedElements YES` store: opens "Overlaps" (made
///   once: chips, marks, bars and formulas beside Latin and Korean at every size, in every
///   block, and at line wraps) and "Markdown elements", at the window's width and at a narrow
///   one. Every decoration the editor draws is measured against the ink of the glyphs beside
///   it and against its fragment's edge, as the page reads and with the caret on each marker
///   in turn (`BitTextView.checkDecorations`). Logs what touched or was cut (`BITCHECK overlaps:`)
///   and `PASS` or `FAIL n`.
/// - `-BitShow overlaps:before`: the same with chips drawing their padding without reserving
///   it, as they did before this work: the check must fail.
extension LaunchHooks {
    static func showDesign(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "overlaps", "overlaps:before":
            Task { @MainActor in await overlaps(in: wc, before: what.hasSuffix(":before")) }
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
        case "tasks:tick":
            Task { @MainActor in await tasksTick(in: wc) }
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

    private static func overlaps(in wc: MainWindowController, before: Bool) async {
        func log(_ s: String) { benchLog("BITCHECK overlaps: \(s)") }
        EditorMetrics.reservesChipRoom = !before
        if before { log("chips draw their padding without reserving it (as before)") }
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
                for line in report.failures.prefix(before ? 12 : 60) { log("\(title) at \(width) pt: \(line)") }
                log("\(title) at \(width) pt: \(report.measured) measured, \(report.failures.count) touching or cut")
            }
        }
        if let window = wc.window, let wide { window.setFrame(wide, display: true) }
        log("measured " + kinds.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", "))
        log(failures == 0 ? "\(measured) decorations, none touching a glyph or cut: PASS" : "\(measured) decorations: FAIL \(failures)")
        EditorMetrics.reservesChipRoom = true
        RenderChecks.finish(wc)
    }
}
