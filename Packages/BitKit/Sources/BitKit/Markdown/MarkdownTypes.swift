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
    /// An `.image` line's name and source: `![name](src)`.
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
