import Foundation

// All ranges in the markdown layer are UTF-16 offsets, because that is what
// NSString / NSTextStorage / NSRange use. Inside a `LineStyle` they are
// relative to the start of the line; `MarkdownDocument` converts them.

/// The block a single line belongs to. bit treats every line as its own
/// paragraph (see PLAN §3), so a block kind is a property of a line.
public enum BlockKind: Sendable, Hashable {
    case blank
    case paragraph
    /// `#` … `######`. The first line of a page is always `.heading(1)` with `isTitle`.
    case heading(level: Int)
    /// `- `, `* `, `+ `. `indent` is the number of leading spaces (tabs count as 4).
    case bullet(indent: Int)
    case ordered(indent: Int, number: Int)
    case task(indent: Int, checked: Bool)
    case quote
    /// A ``` or ~~~ line that opens or closes a fenced block.
    case codeFence
    /// A line inside a fenced block. Never parsed for inline syntax.
    case code
    /// A GFM pipe-table line starting with `|` (D8). `tableBlocks(in:)` decides
    /// whether consecutive rows form a real table (a delimiter row second).
    case tableRow
    /// `| --- | :-: |`
    case tableDelimiter
    /// `{: widths=2,1 align=l,r sort=2d}` right after a table.
    case tableAttributes
    /// A `$$` line that opens or closes display math (M3).
    case mathFence
    /// A line of LaTeX inside `$$` … `$$`.
    case math
    /// Display math on one line: `$$x^2$$`.
    case mathLine
    /// A line that is only `![name](src)`: an image or a file (M3). Consecutive
    /// ones are a gallery. The run's payload is the source (`blob:<sha>`, a path or URL).
    case image
}

extension BlockKind {
    /// A fence line or a line inside a fenced block.
    public var isCode: Bool {
        switch self {
        case .codeFence, .code: true
        default: false
        }
    }

    /// Whether the line is written to be read (spelling, mentions, previews):
    /// not code, math, an attachment line or a table's rule lines.
    public var isProse: Bool {
        switch self {
        case .code, .codeFence, .math, .mathFence, .mathLine, .image, .tableDelimiter, .tableAttributes: false
        default: true
        }
    }

    /// A list item's indent (bullets, numbers and tasks); nil for any other line.
    var listIndent: Int? {
        switch self {
        case .bullet(let indent), .ordered(let indent, _), .task(let indent, _): indent
        default: nil
        }
    }
}

/// Inline styles. A run carries the union of every span that covers it.
public struct InlineStyle: OptionSet, Sendable, Hashable {
    public let rawValue: UInt16
    public init(rawValue: UInt16) { self.rawValue = rawValue }

    public static let strong = InlineStyle(rawValue: 1 << 0)
    public static let emphasis = InlineStyle(rawValue: 1 << 1)
    public static let code = InlineStyle(rawValue: 1 << 2)
    public static let link = InlineStyle(rawValue: 1 << 3)
    public static let date = InlineStyle(rawValue: 1 << 4)
    public static let tag = InlineStyle(rawValue: 1 << 5)
    public static let embed = InlineStyle(rawValue: 1 << 6)
    /// `$…$`: the run is the LaTeX between the dollars (payload: the LaTeX).
    public static let math = InlineStyle(rawValue: 1 << 7)
    /// `[text](https://…)`: the run is the text (payload: the URL). A link out of bit, unlike `.link`.
    public static let url = InlineStyle(rawValue: 1 << 8)
    /// `==text==`.
    public static let highlight = InlineStyle(rawValue: 1 << 9)
    /// `~~text~~`.
    public static let strike = InlineStyle(rawValue: 1 << 10)

    /// Runs whose text isn't prose: code, math, a date, a page link.
    public static let notProse: InlineStyle = [.code, .math, .date, .link]
}

/// A styled run inside a line. Runs never overlap and are sorted.
public struct StyleRun: Sendable, Hashable {
    public var range: Range<Int>
    public var style: InlineStyle
    /// `p:id` for page links, the ISO date for dates.
    public var payload: String?

    public init(range: Range<Int>, style: InlineStyle, payload: String? = nil) {
        self.range = range
        self.style = style
        self.payload = payload
    }
}

/// How a hidden marker is hidden.
public enum MarkerKind: Sendable, Hashable {
    /// Inline syntax (`**`, `_`, `` ` ``, `[[`, `]]`, `@`): collapsed to zero width when hidden,
    /// shown dimmed when the caret touches its span.
    case inline
    /// The `|p:id` part of a link: never shown in live preview.
    case linkTarget
    /// `## `: keeps its width and hangs in the margin; transparent when hidden.
    case heading
    /// `- ` / `* ` / `+ `: keeps its width; the editor draws a bullet instead.
    case bullet
    /// `- [ ] ` / `- [x] `: keeps its width; the editor draws a checkbox instead.
    case task(checked: Bool)
    /// `> `: keeps its width; the editor draws a bar instead.
    case quote
    /// The `[!kind] ` at the start of a quote line. The editor hides it like inline syntax when
    /// the line is its quote's first (a callout's header, shown as the kind's symbol); on any
    /// other line it is text, and readers of the visible text always keep it.
    case callout
}

public struct HiddenMarker: Sendable, Hashable {
    public var range: Range<Int>
    public var kind: MarkerKind
    /// The marker is revealed when the selection touches this range
    /// (inclusive at both ends). `nil` means it is never revealed.
    public var revealRange: Range<Int>?

    public init(range: Range<Int>, kind: MarkerKind, revealRange: Range<Int>?) {
        self.range = range
        self.kind = kind
        self.revealRange = revealRange
    }
}

/// The parse result for one line.
public struct LineStyle: Sendable, Hashable {
    public var block: BlockKind
    public var isTitle: Bool
    /// Where inline content starts (after the block marker).
    public var contentStart: Int
    public var runs: [StyleRun]
    public var markers: [HiddenMarker]
    /// An `.image` line's width in points of the column (M7-3): `![name|320](src)`. Nil: the image's own.
    public var imageWidth: Int? = nil
    /// A line directly after an image line that is wholly emphasized (`*A caption*`, M7-3):
    /// that image's (or gallery's) caption. The block stays `.paragraph`.
    public var isCaption = false
    /// A `.quote` line's depth: 1 for `> text`, 2 for `> > text` (a quote in a quote). 0 on other lines.
    public var quoteDepth = 0
    /// On a quote line that starts `[!kind]` (a callout's header when it is the first line of
    /// its quote): the kind, lowercased ("tip"). The `[!kind] ` itself is a hidden marker.
    public var callout: String? = nil

    public init(block: BlockKind, isTitle: Bool = false, contentStart: Int = 0,
                runs: [StyleRun] = [], markers: [HiddenMarker] = []) {
        self.block = block
        self.isTitle = isTitle
        self.contentStart = contentStart
        self.runs = runs
        self.markers = markers
    }
}

extension LineStyle {
    public enum Piece {
        /// Text outside the parser's runs (the renderers' `Dialect.spans` read the rest).
        case text(String)
        /// A run's visible text.
        case run(String, StyleRun)
    }

    /// The line's visible content in order: the block marker and every hidden
    /// marker dropped, runs kept with their style.
    public func visiblePieces(_ line: [UInt16]) -> [Piece] {
        var hidden = [Bool](repeating: false, count: line.count)
        for i in 0..<min(contentStart, line.count) { hidden[i] = true }
        for m in markers where m.kind != .callout { for i in m.range where i < line.count { hidden[i] = true } }
        var out: [Piece] = []
        var i = 0
        var runIndex = 0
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

    /// An `.image` line's name and source: `![name](src)` (the `|320` of a width is not part of the name).
    func attachment(_ line: [UInt16]) -> (alt: String, src: String)? {
        guard case .image = block, let run = runs.first, let src = run.payload, run.range.upperBound <= line.count else { return nil }
        return (String(decoding: line[run.range], as: UTF16.self), src)
    }
}

/// State carried from one line to the next: fenced code, and a table (for its `{: }` line).
public enum BlockState: Sendable, Hashable {
    case normal
    case fenced(char: UInt16, count: Int)
    /// After a table line: a `{: … }` line belongs to the table.
    case table
    /// Inside `$$` … `$$` display math.
    case math
    /// After an image line: a wholly emphasized line is its caption (M7-3).
    case image
}

/// Read access to UTF-16 text. `NSString` and `[UInt16]` conform, so the
/// editor can hand its text storage to the parser without copying it.
public protocol UTF16Text {
    var utf16Count: Int { get }
    func utf16Units(in range: Range<Int>) -> [UInt16]
}

extension NSString: UTF16Text {
    public var utf16Count: Int { length }
    public func utf16Units(in range: Range<Int>) -> [UInt16] {
        var buffer = [UInt16](repeating: 0, count: range.count)
        buffer.withUnsafeMutableBufferPointer { ptr in
            getCharacters(ptr.baseAddress!, range: NSRange(location: range.lowerBound, length: range.count))
        }
        return buffer
    }
}

extension Array: UTF16Text where Element == UInt16 {
    public var utf16Count: Int { count }
    public func utf16Units(in range: Range<Int>) -> [UInt16] { Array(self[range]) }
}
