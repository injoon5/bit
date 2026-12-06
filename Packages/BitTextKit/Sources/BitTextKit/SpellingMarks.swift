import Foundation
import QuartzCore
import BitKit

/// bit's Korean spelling marks where the platform has no way to add results
/// to its own checker (iPhone). Results are cached by line text: the
/// styler underlines a line only when its exact text was checked, so a line
/// being typed shows no stale marks, and the idle pass fills the cache for
/// the lines that changed.
final class SpellingMarks {

    /// Says whether a flagged string was learned or ignored.
    var accepted: (String) -> Bool = { _ in false }
    /// Set on iPhone: misspelled Latin words in a line (the system checker is off there,
    /// because its marks can't be filtered and it flags correct Korean).
    var latinIssues: ((String) -> [KoreanCheck.Issue])?

    /// Results by line text; the least recently used line is dropped when full, so a long page
    /// never loses every mark at once.
    private var cache = BoundedCache<String, [KoreanCheck.Issue]>(limit: 4000)
    /// Text changed since the last pass (new-text coordinates).
    private(set) var dirty: Range<Int>? = nil

    /// Cached issues for a line, or nil if it hasn't been checked yet.
    func issues(forLine text: String) -> [KoreanCheck.Issue]? { cache.get(text) }

    func markAllDirty(length: Int) { dirty = 0..<length }

    /// An edit replaced `old` with `new` (`delta` longer); `lines` is the
    /// range of whole lines it touched, in new-text coordinates.
    func textChanged(old: Range<Int>, new: Range<Int>, delta: Int, lines: Range<Int>) {
        guard let d = dirty else { dirty = lines; return }
        let shift: (Int) -> Int = { $0 >= old.upperBound ? $0 + delta : min($0, new.upperBound) }
        dirty = min(shift(d.lowerBound), lines.lowerBound)..<max(shift(d.upperBound), lines.upperBound)
    }

    /// Takes up to `maxLines` lines of text that changed since the last pass;
    /// the rest stays for the next one.
    func takeDirtyLines(of document: MarkdownDocument, length: Int, maxLines: Int) -> Range<Int>? {
        guard let d = dirty, !document.lines.isEmpty else { return nil }
        let r = document.lineIndices(touching: min(d.lowerBound, length)..<min(d.upperBound, length))
        let end = min(r.upperBound + 1, r.lowerBound + maxLines)
        if end <= r.upperBound {
            dirty = document.lines[end].start..<min(d.upperBound, length)
        } else {
            dirty = nil
        }
        return r.lowerBound..<end
    }

    /// Checks `lines` of the engine's document. Returns the indices whose
    /// marks changed (they need a restyle).
    func check(_ engine: EditorEngine, lines: Range<Int>) -> [Int] {
        let t0 = CACurrentMediaTime()
        let doc = engine.document
        let text = engine.storage.string as NSString
        var changed: [Int] = []
        for i in lines where i < doc.lines.count && engine.isProseLine(i) {
            let line = doc.lines[i]
            let s = text.substring(with: NSRange(location: line.start, length: line.length))
            if cache.get(s) != nil { continue }
            var found = engine.koreanIssues(line: i, text: s, accepted: accepted)
            if let latinIssues {
                found += latinIssues(s).filter { issue in
                    engine.isProse(line: i, issue.range) && !accepted(issue.text)
                        && SpellingFilter.keepsSystemMark(issue.text, inLine: s)
                        && !found.contains { $0.range.overlaps(issue.range) }
                }
            }
            cache.set(s, found)
            if !found.isEmpty { changed.append(i) }
        }
        KoreanCheckStats.shared.record(ms: (CACurrentMediaTime() - t0) * 1000, lines: lines.count)
        return changed
    }

    /// Forgets cached results (after Learn / Ignore), so the next pass rechecks.
    func invalidate(_ text: String? = nil) {
        if let text { cache.removeAll { $0.contains(text) } } else { cache.removeAll() }
    }
}
