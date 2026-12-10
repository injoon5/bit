import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Folded headings (idea 5.8). A folded heading's section is left out of layout: the content
/// storage skips its paragraphs (`textContentManager(_:shouldEnumerate:options:)`), so they
/// take no room and draw nothing. The text itself never changes, so folding is never synced.
/// A fold follows its heading through edits (by where the heading's line starts) and is kept
/// per device and page by name (`Folding.headings`).
final class FoldState: NSObject, NSTextContentStorageDelegate {

    /// The start of each folded heading's line.
    private(set) var headings: Set<Int> = []
    /// What the content storage leaves out: the starts of the hidden lines, as sorted ranges.
    nonisolated(unsafe) private(set) var hidden: [Range<Int>] = []
    /// Each folded heading and the lines it hides, by line index.
    private(set) var sections: [(heading: Int, lines: Range<Int>)] = []
    /// Names to fold once the next text is in (a page being loaded).
    var pendingKeys: [String]?

    var isEmpty: Bool { headings.isEmpty && pendingKeys == nil }

    nonisolated func textContentManager(_ textContentManager: NSTextContentManager, shouldEnumerate textElement: NSTextElement,
                                        options: NSTextContentManager.EnumerationOptions) -> Bool {
        let hidden = self.hidden
        guard !hidden.isEmpty, let range = textElement.elementRange else { return true }
        let at = textContentManager.offset(from: textContentManager.documentRange.location, to: range.location)
        var lo = 0, hi = hidden.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if hidden[mid].upperBound <= at { lo = mid + 1 } else { hi = mid }
        }
        return !(lo < hidden.count && hidden[lo].contains(at))
    }

    /// Whether the line starting at `offset` is hidden.
    func hides(lineStart offset: Int) -> Bool { hidden.contains { $0.contains(offset) } }

    /// The folded heading (its line index) whose hidden lines hold line `i`, the outermost.
    func foldedHeading(hiding i: Int) -> Int? {
        sections.filter { $0.lines.contains(i) }.min { $0.heading < $1.heading }?.heading
    }

    func isFolded(line i: Int, _ doc: MarkdownDocument) -> Bool {
        i < doc.lines.count && headings.contains(doc.lines[i].start)
    }

    /// The names of the folds now, for keeping (in page order).
    func keys(_ doc: MarkdownDocument, _ text: some UTF16Text) -> [String] {
        guard !headings.isEmpty else { return [] }
        return Folding.headings(doc, text).filter { headings.contains(doc.lines[$0.line].start) }.map(\.key)
    }

    /// Sets the folded headings (line starts) and works out what they hide. Returns the
    /// offsets whose layout changed (nil: nothing did).
    @discardableResult
    func set(_ starts: Set<Int>, _ doc: MarkdownDocument) -> Range<Int>? {
        var valid = Set<Int>()
        var sections: [(heading: Int, lines: Range<Int>)] = []
        for s in starts.sorted() where !doc.lines.isEmpty {
            let i = doc.lineIndex(containing: s)
            guard doc.lines[i].start == s, let lines = Folding.sectionLines(doc, heading: i) else { continue }
            valid.insert(s)
            sections.append((i, lines))
        }
        var hidden: [Range<Int>] = []
        for (_, lines) in sections {
            let r = doc.lines[lines.lowerBound].start..<(doc.lines[lines.upperBound - 1].start + 1)
            if let last = hidden.last, last.upperBound >= r.lowerBound {
                hidden[hidden.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                hidden.append(r)
            }
        }
        let old = self.hidden, oldHeadings = headings
        headings = valid
        self.sections = sections
        self.hidden = hidden
        guard old != hidden || oldHeadings != valid else { return nil }
        let all = old + hidden + valid.map { $0..<($0 + 1) } + oldHeadings.map { min($0, doc.utf16Count)..<min($0 + 1, doc.utf16Count) }
        guard let lo = all.map(\.lowerBound).min(), let hi = all.map(\.upperBound).max() else { return nil }
        return lo..<min(max(hi, lo), doc.utf16Count)
    }

    /// The text changed: each fold moves with its heading (and goes when its line is no
    /// heading any more); names waiting for a load are found in the new text.
    func textChanged(oldRange: Range<Int>, delta: Int, _ doc: MarkdownDocument, _ text: some UTF16Text) -> Range<Int>? {
        if let keys = pendingKeys {
            pendingKeys = nil
            let wanted = Set(keys)
            let starts = Folding.headings(doc, text).filter { wanted.contains($0.key) }.map { doc.lines[$0.line].start }
            return set(Set(starts), doc)
        }
        guard !headings.isEmpty else { return nil }
        let moved = headings.compactMap { s -> Int? in
            if s >= oldRange.upperBound { return s + delta }
            if s <= oldRange.lowerBound { return s }
            return nil
        }
        return set(Set(moved), doc)
    }
}

/// What the fragments draw for folding: a chevron beside a heading, and a quiet "…" after a
/// folded one.
nonisolated struct FoldMarks: Equatable, Sendable {
    /// Line starts of the folded headings.
    var folded: Set<Int> = []
    /// The line start of a heading whose chevron shows without being folded (the pointer is on
    /// it, or the caret on the iPhone).
    var shown: Int?
}
