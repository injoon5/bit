import Foundation

/// Revert To's diff (M7-6, the owner's GitHub-style look in M8): a unified
/// diff by line (lines are paragraphs, M0-1) from the merge's own line LCS
/// (`ParagraphDiff.runs`). Changes come in hunks with `context` unchanged
/// lines around them; what lies between (or before the first, after the
/// last) is a gap that can be opened. A removed and an added line that are
/// mostly the same words are paired, and the words that differ are marked.
public struct UnifiedDiff: Sendable, Equatable {

    public enum Kind: Sendable, Equatable { case context, removed, added }

    public struct Line: Sendable, Equatable {
        public var kind: Kind
        /// 1-based line numbers: `old` for context and removed lines, `new` for context and added ones.
        public var old: Int?
        public var new: Int?
        /// The line as you'd read it (`readable`), NFC.
        public var text: String
        /// For a paired removed or added line: the words that differ, as UTF-16 ranges of `text`.
        public var changes: [Range<Int>]

        public init(kind: Kind, old: Int?, new: Int?, text: String, changes: [Range<Int>] = []) {
            self.kind = kind; self.old = old; self.new = new; self.text = text; self.changes = changes
        }
    }

    /// Unchanged lines left out ("12 unchanged lines"); opening it shows `lines`.
    public struct Gap: Sendable, Equatable {
        public var lines: [Line]
        public var count: Int { lines.count }
    }

    public enum Row: Sendable, Equatable {
        case line(Line)
        case gap(Gap)
    }

    public var rows: [Row]
    /// Lines added and removed ("+N −M").
    public var added: Int
    public var removed: Int
    public var hasChanges: Bool { added + removed > 0 }

    /// The rows that turn `old` into `new`. A gap hides at least `minimumGap`
    /// lines (fewer are shown as they are).
    public static func make(from old: String, to new: String, context: Int = 3, minimumGap: Int = 2) -> UnifiedDiff {
        // Number every line on its side.
        var lines: [Line] = []
        var o = 0, n = 0
        for run in ParagraphDiff.runs(from: old, to: new) {
            for raw in run.lines {
                let text = readable(PageText.nfc(raw))
                switch run.kind {
                case .same: o += 1; n += 1; lines.append(Line(kind: .context, old: o, new: n, text: text))
                case .removed: o += 1; lines.append(Line(kind: .removed, old: o, new: nil, text: text))
                case .added: n += 1; lines.append(Line(kind: .added, old: nil, new: n, text: text))
                }
            }
        }
        // Mark the words of similar removed/added lines, block by block.
        var i = 0
        while i < lines.count {
            guard lines[i].kind != .context else { i += 1; continue }
            var j = i
            while j < lines.count, lines[j].kind != .context { j += 1 }
            markWords(&lines[i..<j])
            i = j
        }
        // Keep `context` lines next to each change; fold the rest.
        let changed = lines.indices.filter { lines[$0].kind != .context }
        var keep = Array(repeating: false, count: lines.count)
        for c in changed {
            for k in max(0, c - context)...min(lines.count - 1, c + context) { keep[k] = true }
        }
        var rows: [Row] = []
        var hidden: [Line] = []
        func flush() {
            if hidden.count >= minimumGap { rows.append(.gap(Gap(lines: hidden))) } else { rows += hidden.map(Row.line) }
            hidden = []
        }
        for (k, line) in lines.enumerated() {
            if keep[k] { flush(); rows.append(.line(line)) } else { hidden.append(line) }
        }
        flush()
        if changed.isEmpty { rows = [] }
        return UnifiedDiff(rows: rows, added: lines.filter { $0.kind == .added }.count, removed: lines.filter { $0.kind == .removed }.count)
    }

    // MARK: - Words

    /// Pairs removed lines with added ones in order (each with the first
    /// later added line that shares more than half its words) and marks the
    /// tokens that differ in both.
    static func markWords(_ block: inout ArraySlice<Line>) {
        let removed = block.indices.filter { block[$0].kind == .removed }
        let added = block.indices.filter { block[$0].kind == .added }
        var next = 0
        for r in removed {
            let a = tokens(block[r].text)
            for k in next..<added.count {
                let b = tokens(block[added[k]].text)
                guard similarity(a, b) > 0.5 else { continue }
                let (ra, rb) = changedRanges(a, b)
                block[r].changes = ra
                block[added[k]].changes = rb
                next = k + 1
                break
            }
        }
    }

    struct Token: Hashable {
        var text: Substring
        /// UTF-16 offsets in the line.
        var range: Range<Int>
        var isWord: Bool
        var isSpace: Bool
    }

    /// Words (letters and digits, Hangul syllables among them), single
    /// punctuation marks, and runs of spaces.
    static func tokens(_ s: String) -> [Token] {
        var out: [Token] = []
        var i = s.startIndex
        var offset = 0
        func kind(_ c: Character) -> Int { c.isLetter || c.isNumber || c == "_" ? 0 : c.isWhitespace ? 1 : 2 }
        while i < s.endIndex {
            let k = kind(s[i])
            var j = s.index(after: i)
            if k != 2 { while j < s.endIndex, kind(s[j]) == k { j = s.index(after: j) } }
            let piece = s[i..<j]
            let length = piece.utf16.count
            out.append(Token(text: piece, range: offset..<(offset + length), isWord: k == 0, isSpace: k == 1))
            offset += length
            i = j
        }
        return out
    }

    /// The share of words two lines have in common (by their longest common run).
    static func similarity(_ a: [Token], _ b: [Token]) -> Double {
        let wa = a.filter(\.isWord).map(\.text), wb = b.filter(\.isWord).map(\.text)
        guard !wa.isEmpty || !wb.isEmpty else { return a.map(\.text) == b.map(\.text) ? 1 : 0 }
        let removedCount = wb.difference(from: wa).removals.count
        return Double(wa.count - removedCount) / Double(max(wa.count, wb.count))
    }

    /// The tokens of `a` that `b` dropped and of `b` it added, as ranges:
    /// neighbours joined across the spaces between them, spaces alone left out.
    static func changedRanges(_ a: [Token], _ b: [Token]) -> ([Range<Int>], [Range<Int>]) {
        let diff = b.map(\.text).difference(from: a.map(\.text))
        var gone = Set<Int>(), came = Set<Int>()
        for c in diff {
            switch c {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): came.insert(offset)
            }
        }
        return (ranges(a, gone), ranges(b, came))
    }

    static func ranges(_ tokens: [Token], _ marked: Set<Int>) -> [Range<Int>] {
        var out: [Range<Int>] = []
        var current: Range<Int>?
        var pending: Range<Int>?     // spaces after the current range, joined if another mark follows
        for (k, t) in tokens.enumerated() {
            if marked.contains(k), !t.isSpace {
                if let c = current { current = c.lowerBound..<t.range.upperBound } else { current = t.range }
                pending = nil
            } else if t.isSpace, current != nil, pending == nil {
                pending = t.range
            } else {
                if let c = current { out.append(c) }
                current = nil
                pending = nil
            }
        }
        if let c = current { out.append(c) }
        return out
    }

    // MARK: - Reading

    /// A line as you'd read it: the markdown stays (text is text), but a
    /// link's `|p:<id>` and an attachment's `(blob:<sha>)` are left out.
    public static func readable(_ line: String) -> String {
        guard line.contains("|p:") || line.contains("](blob:") else { return line }
        return line.replacing(/\|p:[A-Za-z0-9_:.-]+(#[^\]\n]*)?\]\]/, with: "]]").replacing(/\]\(blob:[0-9a-f]{64}\)/, with: "]")
    }
}
