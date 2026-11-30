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
                    // Lines both added (the base was older than what they share, e.g. a
                    // nearby device passed text along before the server had it, M9) are
                    // kept once.
                    out.append(contentsOf: winner == .local ? interleave(theirs, mine) : interleave(mine, theirs))
                } else {
                    conflicts += 1
                    out.append(contentsOf: winner == .local ? mine : theirs)
                }
            }
            pos = hi
            i = j
        }
        out.append(contentsOf: b[pos...])
        let merged = dropExtraCopies(out, local: l, remote: r)
        // The same lines as one side, only in another order: that side, as it is (so two
        // devices settle on one order instead of trading reorderings forever).
        func multiset(_ a: [Substring]) -> [Substring: Int] { a.reduce(into: [:]) { $0[$1, default: 0] += 1 } }
        let m = multiset(merged)
        let isRemote = m == multiset(r), isLocal = m == multiset(l)
        // Only the order differs from both: the newer side's (both devices pick the same one).
        if isRemote && isLocal { return Result(text: winner == .local ? local : remote, conflicts: conflicts) }
        if isRemote { return Result(text: remote, conflicts: conflicts) }
        if isLocal { return Result(text: local, conflicts: conflicts) }
        return Result(text: merged.joined(separator: "\n"), conflicts: conflicts)
    }

    /// A line is never in the result more often than in the side that has it
    /// most. Both sides adding the same line at different spots (a base older
    /// than what they share: three devices, or a nearby one passing text
    /// along, M9) would otherwise keep it twice. Later copies go.
    static func dropExtraCopies(_ lines: [Substring], local: [Substring], remote: [Substring]) -> [Substring] {
        var allowed: [Substring: Int] = [:]
        for line in local { allowed[line, default: 0] += 1 }
        var inRemote: [Substring: Int] = [:]
        for line in remote { inRemote[line, default: 0] += 1 }
        for (line, n) in inRemote { allowed[line] = max(allowed[line] ?? 0, n) }
        var used: [Substring: Int] = [:]
        var out: [Substring] = []
        out.reserveCapacity(lines.count)
        for line in lines {
            used[line, default: 0] += 1
            if used[line]! <= allowed[line] ?? 0 { out.append(line) }
        }
        // The same paragraph twice, once as it was and once extended on one side (the sides
        // had it in different orders, so no base matched): the longer has all of the shorter.
        let localSet = Set(local), remoteSet = Set(remote)
        let candidates = out.filter { $0.count >= 3 && !$0.allSatisfy(\.isWhitespace) }
        guard candidates.count > 1, candidates.count < 2_000 else { return out }
        var drop = Set<Substring>()
        for a in candidates where !drop.contains(a) {
            for b in candidates where b.count > a.count && b.hasPrefix(a) && b[b.index(b.startIndex, offsetBy: a.count)].isWhitespace {
                let oneSideHasBoth = (localSet.contains(a) && localSet.contains(b)) || (remoteSet.contains(a) && remoteSet.contains(b))
                if !oneSideHasBoth { drop.insert(a); break }
            }
        }
        return drop.isEmpty ? out : out.filter { !drop.contains($0) }
    }

    /// The lines `a` and `b` have in common, in order (their line LCS).
    public static func commonLines(_ a: String, _ b: String) -> String {
        let la = a.split(separator: "\n", omittingEmptySubsequences: false)
        let removed = lineChanges(la, b.split(separator: "\n", omittingEmptySubsequences: false)).removed
        return la.indices.filter { !removed.contains($0) }.map { la[$0] }.joined(separator: "\n")
    }

    /// Both sides' added lines, `first`'s before `second`'s; lines they have
    /// in common (a line diff with at least one non-empty line in common) once,
    /// in place. Without a non-empty common line, simply `first + second`.
    static func interleave(_ first: [Substring], _ second: [Substring]) -> [Substring] {
        let (removed, inserted) = lineChanges(first, second)
        guard first.indices.contains(where: { !removed.contains($0) && !first[$0].trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return first + second
        }
        var out: [Substring] = []
        var i = 0, j = 0
        while i < first.count || j < second.count {
            if i < first.count, removed.contains(i) { out.append(first[i]); i += 1; continue }
            if j < second.count, inserted.contains(j) { out.append(second[j]); j += 1; continue }
            guard i < first.count, j < second.count else { break }
            out.append(first[i]); i += 1; j += 1
        }
        return out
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
/// M0-1): runs of unchanged, removed and added lines, from the merge's own
/// line diff. `UnifiedDiff` makes Revert To's rows from them.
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
}
