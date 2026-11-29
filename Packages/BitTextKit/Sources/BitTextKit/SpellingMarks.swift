import Foundation
import QuartzCore
import BitKit

/// bit's Korean spelling marks where the platform has no way to add results
/// to its own checker (iPhone, M3-1). Results are cached by line text: the
/// styler underlines a line only when its exact text was checked, so a line
/// being typed shows no stale marks, and the idle pass fills the cache for
/// the lines that changed.
public final class SpellingMarks {

    /// Says whether a flagged string was learned or ignored.
    public var accepted: (String) -> Bool = { _ in false }

    private var cache: [String: [KoreanCheck.Issue]] = [:]

    public init() {}

    /// Cached issues for a line, or nil if it hasn't been checked yet.
    public func issues(forLine text: String) -> [KoreanCheck.Issue]? { cache[text] }

    /// Checks `lines` of the engine's document. Returns the indices whose
    /// marks changed (they need a restyle).
    public func check(_ engine: EditorEngine, lines: Range<Int>) -> [Int] {
        let t0 = CACurrentMediaTime()
        let doc = engine.document
        let text = engine.storage.string as NSString
        if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }
        var changed: [Int] = []
        for i in lines where i < doc.lines.count {
            let line = doc.lines[i]
            if case .code = line.style.block { continue }
            if case .codeFence = line.style.block { continue }
            if case .math = line.style.block { continue }
            if case .mathLine = line.style.block { continue }
            if case .image = line.style.block { continue }
            let s = text.substring(with: NSRange(location: line.start, length: line.length))
            if cache[s] != nil { continue }
            let found = KoreanCheck.check(s, accepted: accepted).filter { issue in
                // Prose only: not over hidden markers, code or dates.
                !line.style.markers.contains { $0.range.overlaps(issue.range) }
                    && !line.style.runs.contains { ($0.style.contains(.code) || $0.style.contains(.date) || $0.style.contains(.link) || $0.style.contains(.math)) && $0.range.overlaps(issue.range) }
            }
            cache[s] = found
            if !found.isEmpty { changed.append(i) }
        }
        KoreanCheckStats.shared.record(ms: (CACurrentMediaTime() - t0) * 1000, lines: lines.count)
        return changed
    }

    /// Forgets cached results (after Learn / Ignore), so the next pass rechecks.
    public func invalidate(_ text: String? = nil) {
        if let text { cache = cache.filter { !$0.key.contains(text) } } else { cache.removeAll() }
    }
}
