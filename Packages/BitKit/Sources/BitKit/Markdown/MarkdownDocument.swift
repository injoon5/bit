import Foundation

/// An incrementally re-parsed markdown document.
///
/// The document is a list of lines. Each line keeps its parse result and the
/// block state it started with. An edit re-parses only the lines it touched,
/// then keeps going while the outgoing block state differs from what the next
/// line was parsed with (e.g. typing a ``` fence re-parses until the block closes).
public struct MarkdownDocument: Sendable {

    public struct Line: Sendable, Hashable {
        /// UTF-16 offset of the line in the document.
        public var start: Int
        /// Length without the trailing newline.
        public var length: Int
        public var hasNewline: Bool
        public var startState: BlockState
        public var endState: BlockState
        public var style: LineStyle

        public var end: Int { start + length }
        public var fullEnd: Int { start + length + (hasNewline ? 1 : 0) }
        public var range: Range<Int> { start..<end }
    }

    public private(set) var lines: [Line] = []
    public private(set) var utf16Count: Int = 0

    public init(text: some UTF16Text) {
        utf16Count = text.utf16Count
        lines = Self.parseLines(text, in: 0..<text.utf16Count, firstIndex: 0, state: .normal, isDocumentEnd: true)
    }

    public init(_ string: String) {
        self.init(text: Array(string.utf16))
    }

    /// Index of the line containing `offset` (a newline belongs to the line it ends).
    public func lineIndex(containing offset: Int) -> Int {
        var lo = 0, hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].start <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// Indices of lines intersecting `range` (inclusive of a line the range only touches at its end).
    public func lineIndices(touching range: Range<Int>) -> ClosedRange<Int> {
        let a = lineIndex(containing: range.lowerBound)
        let b = lineIndex(containing: range.upperBound)
        return a...max(a, b)
    }

    /// Applies an edit and returns the indices (in the new document) of every line that was re-parsed.
    ///
    /// - Parameters:
    ///   - oldRange: the replaced range, in the coordinates of the text *before* the edit.
    ///   - newLength: the length of the replacement text.
    ///   - text: the full text *after* the edit.
    @discardableResult
    public mutating func applyEdit(replacing oldRange: Range<Int>, newLength: Int, in text: some UTF16Text) -> Range<Int> {
        let delta = newLength - oldRange.count
        precondition(utf16Count + delta == text.utf16Count, "edit does not match the text")
        let first = lineIndex(containing: oldRange.lowerBound)
        // Include the line that holds the first character after the edit: a
        // deleted newline merges it into the edited line.
        let last = lineIndex(containing: min(oldRange.upperBound, utf16Count))
        let regionStart = lines[first].start
        let oldRegionEnd = lines[last].fullEnd
        let newRegionEnd = oldRegionEnd + delta
        let isDocumentEnd = last == lines.count - 1

        var replacement = Self.parseLines(text, in: regionStart..<newRegionEnd, firstIndex: first,
                                          state: lines[first].startState, isDocumentEnd: isDocumentEnd)
        var changedEnd = first + replacement.count
        var state = replacement.last?.endState ?? .normal
        var cascading = true
        for k in (last + 1)..<lines.count {
            var line = lines[k]
            line.start += delta
            if cascading && line.startState != state {
                let units = text.utf16Units(in: line.start..<line.end)
                let (style, end) = LineParser.parse(units, state: state, isFirstLine: false)
                line.style = style
                line.startState = state
                line.endState = end
                changedEnd = first + replacement.count + 1
            } else {
                cascading = false
            }
            state = line.endState
            replacement.append(line)
        }
        lines.replaceSubrange(first..., with: replacement)
        utf16Count = text.utf16Count
        return first..<changedEnd
    }

    static func parseLines(_ text: some UTF16Text, in range: Range<Int>, firstIndex: Int,
                           state: BlockState, isDocumentEnd: Bool) -> [Line] {
        let units = text.utf16Units(in: range)
        var result: [Line] = []
        var state = state
        var lineStart = 0
        var index = firstIndex
        func emit(_ lineEnd: Int, newline: Bool) {
            let slice = Array(units[lineStart..<lineEnd])
            let (style, end) = LineParser.parse(slice, state: state, isFirstLine: index == 0)
            result.append(Line(start: range.lowerBound + lineStart, length: lineEnd - lineStart,
                               hasNewline: newline, startState: state, endState: end, style: style))
            state = end
            index += 1
        }
        for (i, u) in units.enumerated() where u == A.newline {
            emit(i, newline: true)
            lineStart = i + 1
        }
        // The final line of the document never has a newline (it may be empty).
        if lineStart < units.count || isDocumentEnd {
            emit(units.count, newline: false)
        }
        return result
    }

    /// A line's markers in document coordinates.
    public func absoluteMarkers(ofLine i: Int) -> [HiddenMarker] {
        let s = lines[i].start
        return lines[i].style.markers.map {
            HiddenMarker(range: ($0.range.lowerBound + s)..<($0.range.upperBound + s), kind: $0.kind,
                         revealRange: $0.revealRange.map { ($0.lowerBound + s)..<($0.upperBound + s) },
                         content: $0.content.map { ($0.lowerBound + s)..<($0.upperBound + s) })
        }
    }
}

extension HiddenMarker {
    /// Whether a selection (`lowerBound == upperBound` for a caret) reveals this marker.
    /// Ranges are line-relative or absolute; all must use the same coordinates.
    ///
    /// An inline span's marks show only while a caret is inside its content, inner edges
    /// included: never for a range, never from the outer edges. A page link, a date and a web
    /// link never open by the caret; `opened` names the span whose source was opened on
    /// purpose (Edit Link, or one being typed).
    public func isRevealed(by selection: Range<Int>, opened: Range<Int>? = nil) -> Bool {
        guard let r = revealRange else { return false }
        guard kind == .inline else { return selection.lowerBound <= r.upperBound && selection.upperBound >= r.lowerBound }
        if let opened, opened == r { return true }
        guard let c = content, selection.isEmpty else { return false }
        return c.lowerBound <= selection.lowerBound && selection.lowerBound <= c.upperBound
    }
}
