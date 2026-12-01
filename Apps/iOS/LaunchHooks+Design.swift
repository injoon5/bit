import UIKit
import BitKit
@_spi(Checks) import BitTextKit

/// Checks for the design work (research/design-review), on a `-BitSeed YES -BitSeedElements YES` store.
///
/// - `-BitShow overlaps`: opens "Overlaps" (made once: chips, marks, bars and formulas beside
///   Latin and Korean at every size, in every block, and at line wraps) and "Markdown
///   elements". Every decoration the editor draws is measured against the ink of the glyphs
///   beside it and against its fragment's edge, as the page reads and with the caret on each
///   marker in turn (`BitTextView.checkDecorations`). Logs what touched or was cut
///   (`BITCHECK overlaps:`, on stderr and in `tmp/bitcheck.log`) and `PASS` or `FAIL n`.
/// - `-BitShow overlaps:before`: the same with chips drawing their padding without reserving
///   it, as they did before this work: the check must fail.
enum DesignShow {
    static let shows: Set<String> = ["overlaps", "overlaps:before", "links", "links:press"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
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
        default: await overlaps(library, before: what.hasSuffix(":before"))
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

    private static func overlaps(_ library: LibraryViewController, before: Bool) async {
        func log(_ s: String) { Self.log("overlaps", s) }
        EditorMetrics.reservesChipRoom = !before
        if before { log("chips draw their padding without reserving it (as before)") }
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
    }
}
