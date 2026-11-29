import Foundation

/// A page as print (`TypstRenderer`) and share pages (`HTMLRenderer`) walk
/// it: the editor's own parse, grouped into blocks. Each renderer only
/// decides how a block and a run look, so both agree on what every line is.
struct RenderPage {
    /// The body, NFC.
    let text: String
    let units: [UInt16]
    let doc: MarkdownDocument
    /// `[^id]: text` definitions, by id.
    let footnotes: [String: String]

    init(_ markdown: String) {
        text = PageText.nfc(markdown)
        units = Array(text.utf16)
        doc = MarkdownDocument(text: units)
        footnotes = Dialect.footnotes(doc, units)
    }

    func units(of line: Int) -> [UInt16] { Array(units[doc.lines[line].start..<doc.lines[line].end]) }
    func text(of line: Int) -> String { String(decoding: units[doc.lines[line].start..<doc.lines[line].end], as: UTF16.self) }
    func style(of line: Int) -> LineStyle { doc.lines[line].style }

    // MARK: - Blocks

    enum Block {
        case heading(level: Int, line: Int)
        case paragraph(line: Int)
        /// A bullet, number or task (the line's block kind says which). `last`:
        /// the next line is not a list item.
        case item(line: Int, depth: Int, last: Bool)
        /// Consecutive `>` lines.
        case quote(lines: Range<Int>)
        /// A quote whose first line is `[!kind] Title`, and the lines under it.
        case callout(kind: String, title: [UInt16], lines: Range<Int>)
        /// A fenced block: its info string (`swift`, `bit-view …`) and lines;
        /// `closed` is false when the page ends inside it. `embed`: the
        /// collection it shows, when the editor reads it as an embed.
        case code(info: String, lines: Range<Int>, closed: Bool, embed: (collection: String, view: String?)?)
        /// `$$` … `$$` (lines joined by spaces) or `$$x$$`.
        case math(latex: String, closed: Bool)
        /// Consecutive attachment lines: one image, or a gallery.
        case attachments([(alt: String, src: String)])
        case table(PipeTable)
        /// Pipes that don't make a table (no delimiter row).
        case pipes(line: Int)
        case rule
        /// A blank line or a footnote definition: nothing to show, but it ends a list.
        case gap
    }

    /// The blocks of `range` (default: everything after the title).
    func blocks(in range: Range<Int>? = nil) -> [Block] {
        let lines = doc.lines
        let tables = Dictionary(doc.tableBlocks(in: units).map { ($0.lines.lowerBound, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Block] = []
        var n = range?.lowerBound ?? 1      // line 0 is the title
        let end = range?.upperBound ?? lines.count
        while n < end {
            if let block = tables[n] {
                out.append(.table(block.table))
                n = block.lines.upperBound
                continue
            }
            switch lines[n].style.block {
            case .codeFence:
                let info = text(of: n).trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "`~ "))
                var k = n + 1
                while k < lines.count, lines[k].style.block != .codeFence { k += 1 }
                let embed = CollectionEmbed.parse(doc, fenceAt: n, in: units).map { ($0.collection, $0.view) }
                out.append(.code(info: info, lines: (n + 1)..<k, closed: k < lines.count, embed: embed))
                n = k + 1
            case .mathFence:
                var k = n + 1
                while k < lines.count, lines[k].style.block != .mathFence { k += 1 }
                out.append(.math(latex: ((n + 1)..<k).map(text(of:)).joined(separator: " "), closed: k < lines.count))
                n = k + 1
            case .mathLine:
                out.append(.math(latex: lines[n].style.runs.first?.payload ?? "", closed: true))
                n += 1
            case .heading(let level):
                out.append(.heading(level: level, line: n))
                n += 1
            case .bullet(let indent), .ordered(let indent, _), .task(let indent, _):
                out.append(.item(line: n, depth: Dialect.listDepth(indent), last: n + 1 >= lines.count || lines[n + 1].style.block.listIndent == nil))
                n += 1
            case .quote:
                var k = n
                while k < lines.count, lines[k].style.block == .quote { k += 1 }
                let first = String(decoding: units[(lines[n].start + lines[n].style.contentStart)..<lines[n].end], as: UTF16.self)
                if let (kind, title) = Dialect.callout(first) {
                    out.append(.callout(kind: kind, title: Array(title.utf16), lines: (n + 1)..<k))
                } else {
                    out.append(.quote(lines: n..<k))
                }
                n = k
            case .image:
                var k = n
                var items: [(alt: String, src: String)] = []
                while k < lines.count, lines[k].style.block == .image {
                    if let a = lines[k].style.attachment(units(of: k)) { items.append(a) }
                    k += 1
                }
                out.append(.attachments(items))
                n = k
            case .tableRow, .tableDelimiter, .tableAttributes:
                out.append(.pipes(line: n))
                n += 1
            case .paragraph:
                let raw = text(of: n)
                out.append(Dialect.footnote(raw) != nil ? .gap : Dialect.isRule(raw) ? .rule : .paragraph(line: n))
                n += 1
            case .blank, .code, .math:
                out.append(.gap)
                n += 1
            }
        }
        return out
    }

    // MARK: - Inline

    enum Piece {
        /// Text outside the parser's runs (`Dialect.spans` reads the rest).
        case text(String)
        /// A run's visible text.
        case run(String, StyleRun)
    }

    /// A line's visible content in order: the block marker and every hidden
    /// marker dropped, runs kept with their style.
    static func pieces(_ line: [UInt16], _ style: LineStyle) -> [Piece] {
        var hidden = [Bool](repeating: false, count: line.count)
        for i in 0..<min(style.contentStart, line.count) { hidden[i] = true }
        for m in style.markers { for i in m.range where i < line.count { hidden[i] = true } }
        var out: [Piece] = []
        var i = 0
        var runIndex = 0
        let runs = style.runs
        while i < line.count {
            if hidden[i] { i += 1; continue }
            while runIndex < runs.count, runs[runIndex].range.upperBound <= i { runIndex += 1 }
            if runIndex < runs.count, runs[runIndex].range.contains(i) {
                let run = runs[runIndex]
                let visible = run.range.filter { $0 >= i && !hidden[$0] }.map { line[$0] }
                out.append(.run(String(decoding: visible, as: UTF16.self), run))
                i = run.range.upperBound
            } else {
                var j = i
                while j < line.count, !hidden[j], !(runIndex < runs.count && runs[runIndex].range.contains(j)) { j += 1 }
                out.append(.text(String(decoding: line[i..<j], as: UTF16.self)))
                i = j
            }
        }
        return out
    }
}
