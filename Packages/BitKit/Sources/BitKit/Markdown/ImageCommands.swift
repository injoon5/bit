import Foundation

/// Image width, captions and gallery order (M7-3, M7-4) as edits of the
/// text: each is one `TextEdit`, so one undo step, and the markdown stays
/// what Obsidian reads (`![name|320](blob:…)`, a `*caption*` line under it).
extension EditCommands {

    /// The image run (consecutive image lines) line `i` belongs to, and the
    /// caption line under it, if any.
    public static func imageRun(document doc: MarkdownDocument, line i: Int) -> (lines: Range<Int>, caption: Int?)? {
        let lines = doc.lines
        guard i < lines.count, lines[i].style.block == .image else { return nil }
        var lo = i, hi = i + 1
        while lo > 0, lines[lo - 1].style.block == .image { lo -= 1 }
        while hi < lines.count, lines[hi].style.block == .image { hi += 1 }
        return (lo..<hi, hi < lines.count && lines[hi].style.isCaption ? hi : nil)
    }

    /// Sets the width of the image on line `i` (points of the column), or
    /// takes it off (`nil`: the image's own width again). Only the `|320`
    /// after the name changes.
    public static func setImageWidth(text: NSString, document doc: MarkdownDocument, line i: Int, width: Int?) -> TextEdit? {
        guard i < doc.lines.count, doc.lines[i].style.block == .image, let run = doc.lines[i].style.runs.first else { return nil }
        let line = doc.lines[i]
        let units = text.utf16Units(in: line.range)
        // The alt ends at the first `]` after the name; between them sits the old `|width`.
        guard let close = units[run.range.upperBound...].firstIndex(of: A.rbracket) else { return nil }
        let replacement = width.map { "|\(max(1, $0))" } ?? ""
        let range = (line.start + run.range.upperBound)..<(line.start + close)
        if String(decoding: units[run.range.upperBound..<close], as: UTF16.self) == replacement { return nil }
        let end = range.lowerBound + (replacement as NSString).length
        return TextEdit(range: range, replacement: replacement, selection: end..<end)
    }

    /// Adds a caption under the image or gallery at line `i`: a `*Caption*`
    /// line with "Caption" selected to type over. With a caption already
    /// there, its words are selected instead (an empty edit).
    public static func addCaption(text: NSString, document doc: MarkdownDocument, line i: Int) -> TextEdit? {
        guard let run = imageRun(document: doc, line: i) else { return nil }
        if let c = run.caption {
            let line = doc.lines[c]
            let units = text.utf16Units(in: line.range)
            let lo = (units.firstIndex { $0 != A.space && $0 != A.tab } ?? 0) + 1
            let hi = max(lo, (units.lastIndex { $0 != A.space && $0 != A.tab } ?? units.count - 1))
            return TextEdit(range: line.start..<line.start, replacement: "", selection: (line.start + lo)..<(line.start + hi))
        }
        let end = doc.lines[run.lines.upperBound - 1].end
        let word = "Caption"
        let start = end + 2
        return TextEdit(range: end..<end, replacement: "\n*\(word)*", selection: start..<(start + (word as NSString).length))
    }

    /// Moves line `from` so it comes before line `to` (`to` = the line count:
    /// to the end), as one edit. Dragging an image inside a gallery reorders
    /// it; onto another gallery or between lines, it moves there (M7-4).
    /// Nil when it wouldn't move.
    public static func moveLine(text: NSString, document doc: MarkdownDocument, from: Int, to: Int) -> TextEdit? {
        let lines = doc.lines
        guard from > 0, from < lines.count, to > 0, to <= lines.count, to != from, to != from + 1 else { return nil }
        let lo = min(from, to), hi = max(from, to - 1)
        var texts = (lo...hi).map { lineText(text, lines[$0]) }
        let moving = texts.remove(at: from - lo)
        let k = to > from ? texts.count : to - lo
        texts.insert(moving, at: k)
        let range = lines[lo].start..<lines[hi].end
        // The moved line, selected where it landed.
        let at = range.lowerBound + texts[..<k].reduce(0) { $0 + ($1 as NSString).length + 1 }
        return TextEdit(range: range, replacement: texts.joined(separator: "\n"), selection: at..<(at + (moving as NSString).length))
    }
}

/// Where a dragged image width lands (M7-3): 25, 50, 75 or 100 % of the
/// column, or the image's own width, when the drag comes near one.
public enum ImageWidth {
    /// The snap points for a column, smallest first (the original width among them when it fits).
    public static func snaps(column: CGFloat, original: CGFloat?) -> [CGFloat] {
        var points = [0.25, 0.5, 0.75, 1].map { (column * $0).rounded() }
        if let original, original > 0, original < column { points.append(original.rounded()) }
        return points.sorted()
    }

    /// `width` snapped to the nearest snap point within `tolerance` points, else rounded; at least 48 points, at most the column.
    public static func snap(_ width: CGFloat, column: CGFloat, original: CGFloat?, tolerance: CGFloat = 12) -> CGFloat {
        let w = min(column, max(48, width))
        if let near = snaps(column: column, original: original).min(by: { abs($0 - w) < abs($1 - w) }), abs(near - w) <= tolerance {
            return near
        }
        return w.rounded()
    }

    /// What to store for a width: nil at the image's own width (the markdown stays plain `![name](…)`).
    public static func stored(_ width: CGFloat, original: CGFloat?, column: CGFloat) -> Int? {
        let own = min(column, original ?? column).rounded()
        return abs(width.rounded() - own) < 1 ? nil : Int(width.rounded())
    }
}
