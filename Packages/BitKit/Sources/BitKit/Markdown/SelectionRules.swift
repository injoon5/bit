import Foundation

/// Where a caret may rest and what a selection may cover.
///
/// The text is markdown, and parts of it are drawn as something else: an image, a formula,
/// a rule, an embed or a table instead of their source; a bullet instead of `- `; a pill
/// instead of `[[Title|p:id]]`. The editor's views pass every selection change through
/// `normalize`, so a caret never rests in source that isn't shown and a range never covers
/// part of a component.
public struct SelectionRules: Sendable {

    public enum LeafKind: Sendable, Hashable { case attachments, math, rule, embed, table }

    /// A block drawn instead of its source: one stop for the caret, selected whole.
    public struct Leaf: Sendable, Hashable {
        /// From the first line's start to the last line's end (no trailing newline).
        public var range: Range<Int>
        public var lines: Range<Int>
        public var kind: LeafKind
    }

    /// A fenced code block that is text (not an embed). `close` is nil while the fence is open.
    public struct CodeBlock: Sendable, Hashable {
        public var open: Int
        public var close: Int?
    }

    /// What moved the selection, when the view knows.
    public enum Move: Sendable, Hashable {
        case other
        /// One character or word, by key.
        case step
        /// Home, End, ⌘← and their kin.
        case lineBoundary
        case up, down
        /// A click, a tap or the end of a drag.
        case pointer
        /// A finger dragging the caret: it jumps a component at its midline and never selects it.
        case drag
    }

    /// A span of inline syntax on one line, in document offsets.
    struct Span {
        enum Kind {
            /// A page link or a date: one stop, never opened.
            case pill
            /// A web link: its text is edited in place, its marks never show.
            case silent
            /// Bold, italic, code, math, highlight, strike: the marks show while the caret is inside.
            case revealing
        }
        var kind: Kind
        var open: Range<Int>
        var close: Range<Int>?
        var outer: Range<Int>
        /// Between the marks.
        var content: Range<Int> { open.upperBound..<(close?.lowerBound ?? outer.upperBound) }
    }

    public let document: MarkdownDocument
    public let leaves: [Leaf]
    public let codeBlocks: [CodeBlock]
    let length: Int
    private let leafOfLine: [Int: Int]
    /// The inline span (its whole source) opened on purpose: Edit Link, or a link being typed.
    /// It is plain text to every rule until the caret leaves it.
    public var openedSpan: Range<Int>?

    public init(document: MarkdownDocument, text: some UTF16Text) {
        self.document = document
        length = text.utf16Count
        var leaves: [Leaf] = []
        var code: [CodeBlock] = []
        let lines = document.lines
        let tables = document.tableBlocks(in: text)
        var tableAt: [Int: TableBlock] = [:]
        for t in tables { tableAt[t.lines.lowerBound] = t }
        func leaf(_ r: Range<Int>, _ kind: LeafKind) {
            leaves.append(Leaf(range: lines[r.lowerBound].start..<lines[r.upperBound - 1].end, lines: r, kind: kind))
        }
        var i = 0
        while i < lines.count {
            if let t = tableAt[i] {
                leaf(t.lines, .table)
                i = max(i + 1, t.lines.upperBound)
                continue
            }
            switch lines[i].style.block {
            case .codeFence:
                if let embed = CollectionEmbed.parse(document, fenceAt: i, in: text) {
                    leaf(i..<(embed.close + 1), .embed)
                    i = embed.close + 1
                    continue
                }
                var j = i + 1
                while j < lines.count, case .code = lines[j].style.block { j += 1 }
                let closed = j < lines.count && lines[j].style.block == .codeFence
                code.append(CodeBlock(open: i, close: closed ? j : nil))
                i = closed ? j + 1 : j
            case .mathLine:
                leaf(i..<(i + 1), .math)
                i += 1
            case .mathFence:
                var j = i + 1
                while j < lines.count, case .math = lines[j].style.block { j += 1 }
                let closed = j < lines.count && lines[j].style.block == .mathFence
                let end = closed ? j + 1 : j
                let hasLatex = ((i + 1)..<j).contains { k in
                    text.utf16Units(in: lines[k].range).contains { !LineParser.isWhitespace($0) }
                }
                if closed, hasLatex { leaf(i..<end, .math) }
                i = end
            case .image:
                var j = i
                while j < lines.count, case .image = lines[j].style.block { j += 1 }
                leaf(i..<j, .attachments)
                i = j
            case .paragraph:
                if lines[i].length >= 3, Dialect.isRule(String(decoding: text.utf16Units(in: lines[i].range), as: UTF16.self)) {
                    leaf(i..<(i + 1), .rule)
                }
                i += 1
            default:
                i += 1
            }
        }
        self.leaves = leaves
        codeBlocks = code
        var byLine: [Int: Int] = [:]
        for (n, l) in leaves.enumerated() { for k in l.lines { byLine[k] = n } }
        leafOfLine = byLine
    }

    // MARK: - Lookups

    /// The leaf whose source holds `offset` (its edges included).
    public func leaf(at offset: Int) -> Leaf? {
        guard !document.lines.isEmpty, offset >= 0, offset <= length else { return nil }
        return leafOfLine[document.lineIndex(containing: offset)].map { leaves[$0] }
    }

    /// The leaf a selection covers exactly (a unit selection).
    public func unit(_ selection: Range<Int>) -> Leaf? {
        guard !selection.isEmpty, let l = leaf(at: selection.lowerBound), l.range == selection else { return nil }
        return l
    }

    /// The leaf that ends on the line before `offset`'s line (the caret is at that line's start).
    public func leafBefore(lineStartAt offset: Int) -> Leaf? {
        guard offset > 0, let l = leaf(at: offset - 1), l.range.upperBound + 1 == offset else { return nil }
        return l
    }

    /// The leaf that starts on the line after the one `offset` ends.
    public func leafAfter(lineEndAt offset: Int) -> Leaf? {
        guard offset < length, let l = leaf(at: offset + 1), l.range.lowerBound == offset + 1 else { return nil }
        return l
    }

    /// The first caret stop on the line holding `offset`: after its block marker.
    public func contentStart(ofLineAt offset: Int) -> Int {
        let line = document.lines[document.lineIndex(containing: offset)]
        return line.start + zone(line)
    }

    /// How many characters at a line's start are a block marker (or an opening fence's marks):
    /// no caret rests in them.
    func zone(_ line: MarkdownDocument.Line) -> Int {
        switch line.style.block {
        case .heading, .bullet, .ordered, .task, .quote: return min(line.style.contentStart, line.length)
        default: return 0
        }
    }

    private func isClosingFence(_ index: Int) -> Bool {
        guard document.lines[index].style.block == .codeFence, leafOfLine[index] == nil else { return false }
        if case .fenced = document.lines[index].startState { return true }
        return false
    }

    /// Whether `offset` is on a code block's closing fence line: no caret stop, except while it is typed.
    public func isOnClosingFence(_ offset: Int) -> Bool {
        guard !document.lines.isEmpty, offset >= 0, offset <= length else { return false }
        return isClosingFence(document.lineIndex(containing: offset))
    }

    /// What Backspace (or forward Delete) does at a code block's edge, where deleting would
    /// join text to a fence.
    public enum CodeEdge: Equatable, Sendable {
        /// The caret moves there and nothing is deleted.
        case move(Int)
        /// The block's fences go and its lines become text.
        case unwrap(CodeBlock)
        /// Nothing happens.
        case stay
    }

    /// The rule for a caret at `caret`; nil away from a code block's edges.
    public func codeEdge(at caret: Int, forward: Bool) -> CodeEdge? {
        guard !document.lines.isEmpty, caret >= 0, caret <= length else { return nil }
        let lines = document.lines
        let i = document.lineIndex(containing: caret)
        let line = lines[i]
        if forward {
            guard caret == line.end, !isClosingFence(i) else { return nil }
            if isOpeningFence(i) {
                // The label's end: the first code line, never joined to the label.
                return i + 1 < lines.count && !isClosingFence(i + 1) ? .move(lines[i + 1].start) : .stay
            }
            guard i + 1 < lines.count else { return nil }
            if isClosingFence(i + 1) { return lines[i + 1].hasNewline ? .move(lines[i + 1].fullEnd) : .stay }
            if isOpeningFence(i + 1) {
                let inside = i + 2 < lines.count && !isClosingFence(i + 2)
                return .move(inside ? lines[i + 2].start : lines[i + 1].start + fenceMarks(lines[i + 1]))
            }
            return nil
        }
        if isOpeningFence(i), caret == line.start + fenceMarks(line) {
            // The label's start: an empty label unwraps, a label stays.
            guard line.length == fenceMarks(line), let block = codeBlocks.first(where: { $0.open == i }) else { return .stay }
            return .unwrap(block)
        }
        guard caret == line.start, i > 0, !isClosingFence(i) else { return nil }
        if isClosingFence(i - 1) { return .move(max(0, lines[i - 1].start - 1)) }
        if isOpeningFence(i - 1), let block = codeBlocks.first(where: { $0.open == i - 1 }) { return .unwrap(block) }
        return nil
    }

    private func isOpeningFence(_ index: Int) -> Bool {
        guard document.lines[index].style.block == .codeFence, leafOfLine[index] == nil else { return false }
        if case .fenced = document.lines[index].startState { return false }
        return true
    }

    /// The inline spans of a line, in document offsets, in order.
    func spans(ofLine index: Int) -> [Span] {
        let line = document.lines[index]
        let s = line.start
        var out: [Span] = []
        var seen = Set<Range<Int>>()
        let markers = line.style.markers
        for (k, m) in markers.enumerated() where m.kind == .inline {
            guard let outer = m.revealRange, !seen.contains(outer) else { continue }
            seen.insert(outer)
            let close = markers[(k + 1)...].first { $0.kind == .inline && $0.revealRange == outer }
            let runs = line.style.runs.filter { $0.range.lowerBound >= outer.lowerBound && $0.range.upperBound <= outer.upperBound }
            let hasTarget = markers.contains { $0.kind == .linkTarget && outer.contains($0.range.lowerBound) }
            let kind: Span.Kind
            if m.content != nil, close != nil {
                kind = .revealing
            } else if close == nil || hasTarget || runs.contains(where: { $0.style.contains(.link) || $0.style.contains(.date) }) {
                kind = .pill
            } else {
                kind = .silent
            }
            func abs(_ r: Range<Int>) -> Range<Int> { (r.lowerBound + s)..<(r.upperBound + s) }
            let span = Span(kind: kind, open: abs(m.range), close: close.map { abs($0.range) }, outer: abs(outer))
            // A span opened on purpose (Edit Link, a link being typed) is plain text.
            if span.outer != openedSpan { out.append(span) }
        }
        return out
    }

    /// The page link, date or web link whose hidden source holds `offset`: a place no caret
    /// rests, unless that span was opened on purpose. Nil in text and inside a web link's own text.
    public func closedSpan(around offset: Int) -> Range<Int>? {
        guard !document.lines.isEmpty, offset >= 0, offset <= length else { return nil }
        for span in spans(ofLine: document.lineIndex(containing: offset)) where span.kind != .revealing {
            guard offset > span.outer.lowerBound, offset < span.outer.upperBound else { continue }
            if span.kind == .silent, let close = span.close, offset > span.open.upperBound, offset < close.lowerBound { continue }
            return span.outer
        }
        return nil
    }

    /// The page link, date or web link that holds `offset` (its edges included), as its whole
    /// source: what Edit Link opens.
    public func linkSpan(at offset: Int) -> Range<Int>? {
        guard !document.lines.isEmpty, offset >= 0, offset <= length else { return nil }
        return spans(ofLine: document.lineIndex(containing: offset))
            .first { $0.kind != .revealing && $0.outer.lowerBound <= offset && offset <= $0.outer.upperBound }?.outer
    }

    /// The content of the closed span an arrow press just stepped into: the caret left the
    /// span's outer edge at `previous` and stands on the inner edge at `caret`. The caller
    /// moves it one character on, so the press that shows the marks also moves the caret.
    public func enteredSpan(from previous: Int, to caret: Int) -> Range<Int>? {
        guard !document.lines.isEmpty, caret >= 0, caret <= length else { return nil }
        return spans(ofLine: document.lineIndex(containing: caret)).first {
            $0.kind == .revealing && $0.close != nil
                && ((previous == $0.outer.lowerBound && caret == $0.content.lowerBound)
                    || (previous == $0.outer.upperBound && caret == $0.content.upperBound))
        }?.content
    }

    private func isLineStart(_ offset: Int) -> Bool {
        offset == document.lines[document.lineIndex(containing: offset)].start
    }

    private func isLineEnd(_ offset: Int) -> Bool {
        offset == document.lines[document.lineIndex(containing: offset)].end
    }

    // MARK: - Normalising

    /// The selection the view should really take when it was asked for `proposed`.
    /// - Parameters:
    ///   - previous: the selection before the change.
    ///   - openSource: the caret is editing a leaf's source (the leaf `previous` is in).
    public func normalize(_ proposed: Range<Int>, previous: Range<Int>, move: Move = .other, openSource: Bool = false) -> Range<Int> {
        guard !document.lines.isEmpty else { return 0..<0 }
        let p = min(max(0, proposed.lowerBound), length)..<min(max(0, proposed.upperBound), length)
        let prev = min(max(0, previous.lowerBound), length)..<min(max(0, previous.upperBound), length)
        let open = openSource && prev.isEmpty ? leaf(at: prev.lowerBound)?.range : nil
        // A closing fence being typed: the caret stays on its line until it leaves.
        if openSource, p.isEmpty, prev.isEmpty, isOnClosingFence(p.lowerBound),
           document.lineIndex(containing: p.lowerBound) == document.lineIndex(containing: prev.lowerBound) { return p }
        if p.isEmpty { return caret(p.lowerBound, previous: prev, move: move, open: open) }
        return range(p, previous: prev, move: move, open: open)
    }

    private func caret(_ start: Int, previous prev: Range<Int>, move: Move, open: Range<Int>?) -> Range<Int> {
        var p = start
        var forward = prev.isEmpty ? p >= prev.lowerBound : p > prev.lowerBound
        var first = true
        for _ in 0..<8 {
            let index = document.lineIndex(containing: p)
            let line = document.lines[index]

            // A leaf: the whole of it, or past it when it was the selection.
            if let l = leaf(at: p), l.range != open {
                if first, move == .drag {
                    let before = l.range.lowerBound - 1, after = l.range.upperBound + 1
                    let nearer = p - l.range.lowerBound < l.range.upperBound - p ? [before, after] : [after, before]
                    guard let target = nearer.first(where: { $0 >= 0 && $0 <= length && leaf(at: $0) == nil }) else { return l.range }
                    forward = target == after
                    p = target
                    first = false
                    continue
                }
                if first, prev == l.range, move != .pointer {
                    let target = forward ? l.range.upperBound + 1 : l.range.lowerBound - 1
                    guard target >= 0, target <= length else { return l.range }
                    p = target
                    first = false
                    continue
                }
                return l.range
            }
            first = false

            // A fence line.
            if isClosingFence(index) {
                if forward, move != .pointer, line.hasNewline { p = line.fullEnd; continue }
                p = max(0, line.start - 1)
                forward = false
                continue
            }
            let z = isOpeningFence(index) ? fenceMarks(line) : zone(line)
            if z > 0, p < line.start + z {
                let cs = line.start + z
                let fromContentStart = prev.isEmpty && prev.lowerBound == cs
                let stepped = move == .step || (move == .other && p == cs - 1)
                if !forward, fromContentStart, stepped, index > 0 {
                    p = line.start - 1
                    continue
                }
                p = cs
                continue
            }

            // Inline syntax.
            var moved = false
            for span in spans(ofLine: index) {
                switch span.kind {
                case .pill:
                    if p > span.outer.lowerBound, p < span.outer.upperBound {
                        if move == .pointer { p = p - span.outer.lowerBound < span.outer.upperBound - p ? span.outer.lowerBound : span.outer.upperBound }
                        else { p = forward ? span.outer.upperBound : span.outer.lowerBound }
                        moved = true
                    }
                case .silent:
                    // The marks never show, so an inner edge looks the same as the outer one: it is no stop.
                    guard let close = span.close else { continue }
                    if p > span.open.lowerBound, p <= span.open.upperBound {
                        p = forward && move != .pointer ? min(span.open.upperBound + 1, close.lowerBound) : span.open.lowerBound
                        if p == close.lowerBound { p = close.upperBound }
                        moved = true
                    } else if p >= close.lowerBound, p < close.upperBound {
                        p = forward || move == .pointer ? close.upperBound : max(close.lowerBound - 1, span.open.upperBound)
                        if p == span.open.upperBound { p = span.open.lowerBound }
                        moved = true
                    }
                case .revealing:
                    for m in [span.open, span.close].compactMap({ $0 }) where p > m.lowerBound && p < m.upperBound {
                        p = forward ? m.upperBound : m.lowerBound
                        moved = true
                    }
                    // A click right after a closed span lands before its hidden closing mark: it means after it.
                    if move == .pointer, let close = span.close, p == close.lowerBound,
                       !(prev.isEmpty && prev.lowerBound >= span.content.lowerBound && prev.lowerBound <= span.content.upperBound) {
                        p = close.upperBound
                        moved = true
                    }
                }
            }
            if !moved { return p..<p }
        }
        return p..<p
    }

    /// The marks of an opening fence line: its backticks or tildes (the language after them is text).
    private func fenceMarks(_ line: MarkdownDocument.Line) -> Int {
        if case .fenced(_, let count) = line.endState { return min(count, line.length) }
        return min(3, line.length)
    }

    private func range(_ proposed: Range<Int>, previous prev: Range<Int>, move: Move, open: Range<Int>?) -> Range<Int> {
        var a = proposed.lowerBound, b = proposed.upperBound
        for _ in 0..<8 {
            let before = a..<b

            // Leaves: whole or not at all, and never left with text joined to their lines.
            for l in leaves where l.range != open {
                let r = l.range
                if r.lowerBound > b { break }
                if r.upperBound < a { continue }
                let covers = a <= r.lowerBound && b >= r.upperBound
                if a < r.upperBound, b > r.lowerBound, !covers { a = min(a, r.lowerBound); b = max(b, r.upperBound) }
                else if b == r.lowerBound, !isLineStart(a) { b = r.upperBound }
                else if a == r.upperBound, !isLineEnd(b) { a = r.lowerBound }
            }

            // Code blocks: a range that takes any of a fence takes the block.
            for block in codeBlocks {
                let openLine = document.lines[block.open]
                let closeLine = block.close.map { document.lines[$0] }
                let whole = openLine.start..<(closeLine?.end ?? document.lines[lastLine(of: block)].end)
                if whole.lowerBound > b { break }
                if whole.upperBound < a || (a <= whole.lowerBound && b >= whole.upperBound) { continue }
                let marks = openLine.start..<(openLine.start + fenceMarks(openLine))
                var breaks = (a < marks.upperBound && b > marks.lowerBound) || (b == marks.lowerBound && !isLineStart(a))
                if let c = closeLine {
                    if a < c.end, b > c.start { breaks = true }
                    if b == c.start, !isLineStart(a) { breaks = true }
                    if a == c.end, b > a, !isLineEnd(b) { breaks = true }
                }
                if breaks { a = min(a, whole.lowerBound); b = max(b, whole.upperBound) }
            }

            // Block markers.
            let ai = document.lineIndex(containing: a)
            let al = document.lines[ai]
            let az = isOpeningFence(ai) ? 0 : zone(al)
            if az > 0, a < al.start + az {
                let cs = al.start + az
                let stepped = move == .step || (move == .other && a == cs - 1)
                if prev.lowerBound == cs, a < prev.lowerBound, stepped, ai > 0 { a = al.start - 1 }
                else if b >= al.end { a = al.start }
                else { a = cs }
            }
            if a < b {
                let bi = document.lineIndex(containing: b)
                let bl = document.lines[bi]
                let bz = isOpeningFence(bi) ? 0 : zone(bl)
                if bz > 0, b < bl.start + bz, b > bl.start || !isLineStart(a) { b = bl.start + bz }
            }
            if a >= b { return caret(a, previous: prev, move: move, open: open) }

            // Inline syntax.
            for i in Set([document.lineIndex(containing: a), document.lineIndex(containing: b)]) {
                for span in spans(ofLine: i) {
                    switch span.kind {
                    case .pill:
                        let r = span.outer
                        if a < r.upperBound, b > r.lowerBound { a = min(a, r.lowerBound); b = max(b, r.upperBound) }
                    case .silent, .revealing:
                        for m in [span.open, span.close].compactMap({ $0 }) {
                            if a > m.lowerBound, a < m.upperBound { a = m.lowerBound }
                            if b > m.lowerBound, b < m.upperBound { b = m.upperBound }
                        }
                        // All of the content: the marks go with it.
                        let c = span.content
                        if !c.isEmpty, a <= c.lowerBound, b >= c.upperBound {
                            a = min(a, span.outer.lowerBound)
                            b = max(b, span.outer.upperBound)
                        }
                    }
                }
            }
            if a..<b == before { break }
        }
        return a..<b
    }

    private func lastLine(of block: CodeBlock) -> Int {
        if let c = block.close { return c }
        var j = block.open + 1
        while j < document.lines.count, case .code = document.lines[j].style.block { j += 1 }
        return j - 1
    }
}
