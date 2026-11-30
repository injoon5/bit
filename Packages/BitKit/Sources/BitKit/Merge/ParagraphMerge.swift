import Foundation

/// Paragraph-level 3-way merge (PLAN §4, D3 B). A paragraph is a line (M0-1).
///
/// Both sides are diffed against `base`. Changes to different paragraphs are
/// both kept. When both sides changed the same paragraphs differently, the
/// side named `winner` wins that region and the merge reports a conflict, so
/// the caller can save the losing version as a `Revision`.
public enum ParagraphMerge {

    public enum Side: Sendable { case local, remote }

    public struct Result: Sendable, Equatable {
        public var text: String
        public var conflicts: Int
    }

    struct Hunk {
        var range: Range<Int>       // in base lines
        var lines: [Substring]
        var side: Side
    }

    public static func merge(base: String, local: String, remote: String, winner: Side = .remote) -> Result {
        if local == remote { return Result(text: local, conflicts: 0) }
        if local == base { return Result(text: remote, conflicts: 0) }
        if remote == base { return Result(text: local, conflicts: 0) }
        let b = base.split(separator: "\n", omittingEmptySubsequences: false)
        let l = local.split(separator: "\n", omittingEmptySubsequences: false)
        let r = remote.split(separator: "\n", omittingEmptySubsequences: false)
        let all = (hunks(b, l, .local) + hunks(b, r, .remote))
            .sorted { ($0.range.lowerBound, $0.range.isEmpty ? 0 : 1) < ($1.range.lowerBound, $1.range.isEmpty ? 0 : 1) }

        var out: [Substring] = []
        var pos = 0
        var conflicts = 0
        var i = 0
        while i < all.count {
            var group = [all[i]]
            let lo = all[i].range.lowerBound
            var hi = all[i].range.upperBound
            var j = i + 1
            while j < all.count {
                let h = all[j]
                let overlaps = h.range.lowerBound < hi || (h.range.lowerBound == hi && h.range.isEmpty && lo == hi)
                guard overlaps else { break }
                group.append(h)
                hi = max(hi, h.range.upperBound)
                j += 1
            }
            out.append(contentsOf: b[pos..<lo])
            let sides = Set(group.map { "\($0.side)" })
            if sides.count == 1 {
                out.append(contentsOf: apply(group, base: b, lo: lo, hi: hi))
            } else {
                let mine = apply(group.filter { $0.side == .local }, base: b, lo: lo, hi: hi)
                let theirs = apply(group.filter { $0.side == .remote }, base: b, lo: lo, hi: hi)
                if mine == theirs {
                    out.append(contentsOf: mine)
                } else if group.allSatisfy({ $0.range.isEmpty }) {
                    // Both only added lines at the same spot (two devices each
                    // appending to today's note): keep both, the older side's
                    // first. Both devices agree which side is newer (HLC), so
                    // they produce the same text.
                    out.append(contentsOf: winner == .local ? theirs + mine : mine + theirs)
                } else {
                    conflicts += 1
                    out.append(contentsOf: winner == .local ? mine : theirs)
                }
            }
            pos = hi
            i = j
        }
        out.append(contentsOf: b[pos...])
        return Result(text: out.joined(separator: "\n"), conflicts: conflicts)
    }

    /// One side's text for base lines `lo..<hi`, with its hunks applied.
    private static func apply(_ hunks: [Hunk], base: [Substring], lo: Int, hi: Int) -> [Substring] {
        var out: [Substring] = []
        var p = lo
        for h in hunks.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            out.append(contentsOf: base[p..<h.range.lowerBound])
            out.append(contentsOf: h.lines)
            p = h.range.upperBound
        }
        out.append(contentsOf: base[p..<hi])
        return out
    }

    /// The lines of `base` that `side` removed and the lines of `side` it
    /// inserted, from a Myers diff (the line LCS the merge and the revision diff share).
    static func lineChanges(_ base: [Substring], _ side: [Substring]) -> (removed: Set<Int>, inserted: Set<Int>) {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in side.difference(from: base) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return (removed, inserted)
    }

    /// Changed regions of `side` relative to `base`, from a Myers diff.
    private static func hunks(_ base: [Substring], _ side: [Substring], _ tag: Side) -> [Hunk] {
        let (removed, inserted) = lineChanges(base, side)
        var result: [Hunk] = []
        var i = 0, j = 0
        while i < base.count || j < side.count {
            let unchanged = i < base.count && j < side.count && !removed.contains(i) && !inserted.contains(j)
            if unchanged { i += 1; j += 1; continue }
            let bs = i, ss = j
            repeat {
                while i < base.count && removed.contains(i) { i += 1 }
                while j < side.count && inserted.contains(j) { j += 1 }
            } while (i < base.count && removed.contains(i)) || (j < side.count && inserted.contains(j))
            if bs == i && ss == j { i += 1; j += 1; continue }   // defensive: never loop forever
            result.append(Hunk(range: bs..<i, lines: Array(side[ss..<j]), side: tag))
        }
        return result
    }
}

/// What changed between two texts, by paragraph (lines are paragraphs,
/// M0-1), for Revert To (M7-6): runs of unchanged, removed and added lines,
/// from the merge's own line diff.
public enum ParagraphDiff {

    public enum Kind: Sendable, Equatable { case same, removed, added }

    public struct Run: Sendable, Equatable {
        public var kind: Kind
        public var lines: [String]
        public init(kind: Kind, lines: [String]) {
            self.kind = kind
            self.lines = lines
        }
    }

    /// The runs that turn `old` into `new`, in order; at a change, removed lines come before the added ones.
    public static func runs(from old: String, to new: String) -> [Run] {
        let a = old.split(separator: "\n", omittingEmptySubsequences: false)
        let b = new.split(separator: "\n", omittingEmptySubsequences: false)
        let (removed, inserted) = ParagraphMerge.lineChanges(a, b)
        var out: [Run] = []
        func add(_ kind: Kind, _ line: Substring) {
            if out.last?.kind == kind { out[out.count - 1].lines.append(String(line)) }
            else { out.append(Run(kind: kind, lines: [String(line)])) }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) { add(.removed, a[i]); i += 1; continue }
            if j < b.count, inserted.contains(j) { add(.added, b[j]); j += 1; continue }
            guard i < a.count, j < b.count else { break }   // defensive: the sets cover every unmatched line
            add(.same, a[i]); i += 1; j += 1
        }
        return out
    }

    /// One row of a diff as shown: lines, or a fold of unchanged lines ("12 unchanged lines").
    public enum Item: Sendable, Equatable {
        case lines(Run)
        case folded(count: Int)
    }

    /// Long unchanged runs folded, keeping `context` lines next to each
    /// change; a run is folded only when that hides more than `minimum` lines.
    public static func folded(_ runs: [Run], context: Int = 2, minimum: Int = 3) -> [Item] {
        var out: [Item] = []
        for (n, run) in runs.enumerated() {
            guard run.kind == .same else { out.append(.lines(run)); continue }
            let head = n == 0 ? 0 : context              // lines kept after the change above
            let tail = n == runs.count - 1 ? 0 : context // lines kept before the change below
            let hidden = run.lines.count - head - tail
            guard hidden > minimum else { out.append(.lines(run)); continue }
            if head > 0 { out.append(.lines(Run(kind: .same, lines: Array(run.lines.prefix(head))))) }
            out.append(.folded(count: hidden))
            if tail > 0 { out.append(.lines(Run(kind: .same, lines: Array(run.lines.suffix(tail))))) }
        }
        return out
    }
}
