import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Page width setting. The column width of the text.
public enum PageWidth: String, Sendable, CaseIterable {
    case narrow, standard, wide
    public var columnWidth: CGFloat {
        switch self {
        case .narrow: 560
        case .standard: 680
        case .wide: 900
        }
    }
}

/// Typography and metrics for the live-preview editor.
public struct EditorTheme: Sendable, Equatable {
    public var font: PageFont
    public var width: PageWidth
    /// Body text size (Mac 16, iPhone 17).
    public var bodySize: CGFloat
    /// Space left of the text column where heading markers hang.
    /// 0 means heading markers sit inline and collapse when hidden.
    public var hangMargin: CGFloat
    public var bodyLineHeight: CGFloat = 1.5
    public var headingLineHeight: CGFloat = 1.22
    public var codeLineHeight: CGFloat = 1.45
    /// The title line's size over the body size (a page: 2; the iPhone
    /// journal stream's day headers: smaller).
    public var titleScale: CGFloat = 2.0

    public init(font: PageFont = .sfPro, width: PageWidth = .standard, bodySize: CGFloat, hangMargin: CGFloat) {
        self.font = font
        self.width = width
        self.bodySize = bodySize
        self.hangMargin = hangMargin
    }

    public static let mac = EditorTheme(bodySize: 16, hangMargin: 44)
    public static let iPhone = EditorTheme(bodySize: 17, hangMargin: 0)

    public var hangsHeadingMarkers: Bool { hangMargin > 0 }

    // MARK: Tables

    /// One table row (header included). Fixed, so the text can reserve the
    /// table's height before any view exists.
    public var tableRowHeight: CGFloat { (bodySize * 1.9).rounded() }
    public var tableMargin: CGFloat { (bodySize * 0.6).rounded() }
    public var tableFontSize: CGFloat { (bodySize * 0.94).rounded() }

    /// The height a table with `rows` body rows takes in the text.
    public func tableHeight(rows: Int) -> CGFloat {
        tableRowHeight * CGFloat(rows + 1) + 2 * tableMargin + 1
    }

    public func size(for block: BlockKind, isTitle: Bool) -> CGFloat {
        if isTitle { return (bodySize * titleScale).rounded() }
        switch block {
        case .heading(let level):
            switch level {
            case 1: return (bodySize * 1.6).rounded()
            case 2: return (bodySize * 1.32).rounded()
            case 3: return (bodySize * 1.13).rounded()
            // Levels 4 to 6 step down too (they were one line: the body size, semibold).
            case 4: return bodySize
            case 5: return (bodySize * 0.94).rounded()
            default: return (bodySize * 0.88).rounded()
            }
        // A fence is the block's padding (and its language, as a small label): set smaller than the code.
        case .codeFence: return (bodySize * 0.76).rounded()
        case .code, .math, .mathFence, .mathLine: return (bodySize * 0.88).rounded()
        default: return bodySize
        }
    }

    public func weight(for block: BlockKind, isTitle: Bool) -> PlatformFontWeight {
        if isTitle { return .bold }
        if case .heading(let level) = block { return level <= 1 ? .bold : .semibold }
        return .regular
    }

    /// Fixed line height, so a Hangul fallback font with taller metrics never
    /// makes one line taller than its neighbours.
    public func lineHeight(for block: BlockKind, isTitle: Bool) -> CGFloat {
        let size = size(for: block, isTitle: isTitle)
        switch block {
        case .heading: return (size * headingLineHeight).rounded()
        case .code, .codeFence, .math, .mathFence, .mathLine: return (size * codeLineHeight).rounded()
        case .tableRow, .tableDelimiter, .tableAttributes: return (size * 1.4).rounded()
        case .blank: return (bodySize * bodyLineHeight * 0.6).rounded()
        default: return (size * bodyLineHeight).rounded()
        }
    }
}

/// Sizes of what the editor draws or lays over the text, in one place: the
/// styler reserves the room, `BitLayoutFragment` draws in it, the views place
/// overlays and hit-test over it, and the iPhone's lists outside the text
/// (`BitLook`) draw the same marks.
nonisolated public enum EditorMetrics {

    /// The title's paragraph spacing (the properties grid's height comes on
    /// top of it); the grid sits in its middle.
    static func titleSpacing(bodySize: CGFloat) -> CGFloat { (bodySize * 0.6).rounded() }

    /// How far code and math blocks sit inside the column; their background
    /// reaches back out by as much.
    static let codeInset: CGFloat = 12

    /// How far left of the column a hanging heading marker may draw. Covers
    /// `EditorTheme.hangMargin` (44 on the Mac) and the widest marker there is: `######` at the
    /// body size is 60 pt and its gap 6 (at 64 its first `#` was cut by 1.5 pt, which the
    /// decoration check found).
    static let hangReach: CGFloat = 84

    /// A `bit-view` embed: the room above and below its view inside the
    /// reserved line, the least height of the view, and the reserved height
    /// before the view has measured itself.
    static let embedPadding: CGFloat = 6
    static let embedMinHeight: CGFloat = 40
    static let embedDefaultHeight: CGFloat = 120

    /// The text's inset from the editor's sides (left and right alike).
    #if os(macOS)
    public static let textMargin: CGFloat = 24
    #else
    public static let textMargin: CGFloat = 20
    #endif

    static func attachmentMaxHeight(bodySize: CGFloat) -> CGFloat { (bodySize * 26).rounded() }

    /// A caption under an image: the footnote size of the text, and its line.
    static func captionSize(bodySize: CGFloat) -> CGFloat { (bodySize * 0.8).rounded() }
    static func captionLineHeight(bodySize: CGFloat) -> CGFloat { (captionSize(bodySize: bodySize) * 1.4).rounded() }

    // MARK: List marks: one text edge

    /// How far in the text of a list item starts, for a bullet, a number and a task alike, so
    /// a mixed list has one left edge. A nested item adds the same again.
    public static func listIndent(size: CGFloat) -> CGFloat { (size * 1.75).rounded() }
    /// The room between a bullet or a checkbox and the text after it.
    public static func listGap(size: CGFloat) -> CGFloat { (size * 0.5).rounded() }
    /// The slot of a bullet's marker (`- `): the text after it starts this far in.
    public static func bulletSlot(size: CGFloat) -> CGFloat { listIndent(size: size) }
    /// A quote's indent, for each `>` of its depth.
    static func quoteSlot(size: CGFloat) -> CGFloat { (size * 1.0).rounded() }
    /// The size a task's marker (`- [ ] `) is set at, so it fits the slot whether it shows or not.
    static func taskMarkerSize(size: CGFloat) -> CGFloat { (size * 0.72).rounded() }

    /// A bullet: a dot that ends `listGap` before the text.
    public static func bulletCenterX(size: CGFloat) -> CGFloat { listIndent(size: size) - listGap(size: size) - bulletRadius(size: size) }
    public static func bulletRadius(size: CGFloat) -> CGFloat { max(2.2, size * 0.15) }
    /// Where marks sit on their line: this far above the baseline. Between the middle of the
    /// Latin cap height (0.35 em) and of a Hangul syllable (0.39 em), so a box sits level beside both.
    public static func markCenter(size: CGFloat) -> CGFloat { size * 0.37 }

    /// A task's checkbox: its right edge `listGap` before the text (`x`: where the marker's slot starts).
    public static func taskBoxSide(size: CGFloat) -> CGFloat { (size * 0.95).rounded() }
    static func taskBox(x: CGFloat, centerY: CGFloat, size: CGFloat) -> CGRect {
        let side = taskBoxSide(size: size)
        return CGRect(x: x + listIndent(size: size) - listGap(size: size) - side, y: centerY - side / 2, width: side, height: side)
    }

    // MARK: Chips, quotes, code

    /// The room a chip (a date, inline code) keeps on each side of its text, inside its fill.
    static let chipPad: CGFloat = 5
    /// False only in `-BitShow overlaps:before`: chips draw their padding without reserving it in
    /// the line, as they did before, so the check can be seen to catch it.
    @_spi(Checks) public nonisolated(unsafe) static var reservesChipRoom = true
    /// False only in `-BitShow overlaps:before`: pills are padded from their glyphs' advances, as
    /// they were, not from their ink, so the check can be seen to catch the uneven room.
    @_spi(Checks) public nonisolated(unsafe) static var pillsFollowInk = true
    /// False only in `-BitShow overlaps:before`: a highlight or a pill takes its height and its
    /// baseline from the run it starts on, as it did, so the check can be seen to catch marks
    /// that stand at different heights on one line.
    @_spi(Checks) public nonisolated(unsafe) static var marksFollowLine = true
    /// A pill (inline code, a date, a tag's or a link's chip): how far it reaches above the
    /// line's baseline and below it, from the size of the line's own type. One height for every
    /// pill on a line, whatever its own font; its middle is between the middle of an x and of a capital.
    static func pillRise(size: CGFloat) -> CGFloat { (size * 0.86 * 2).rounded() / 2 }
    static func pillDrop(size: CGFloat) -> CGFloat { (size * 0.27 * 2).rounded() / 2 }
    static let chipRadius: CGFloat = 5
    /// The quote bar.
    static let quoteBarWidth: CGFloat = 3
    /// How far a quote bar's end stands in from the top and bottom of its first and last line.
    static let quoteBarInset: CGFloat = 3
    /// The corners of a code block.
    static let blockRadius: CGFloat = 8
    /// A web link's arrow: its size over the text's, and the gap between the text and it.
    static func linkArrowSize(size: CGFloat) -> CGFloat { (size * 0.62).rounded() }
    static func linkArrowGap(size: CGFloat) -> CGFloat { max(1, (size * 0.1).rounded()) }
    /// The room after the arrow, before what follows the link.
    static let linkArrowTail: CGFloat = 1.5
    /// A highlight's stroke reaches up to this far past the ink of its text, the same at both
    /// ends. No room is reserved for it: the words stand as they would without the highlight,
    /// and the reach is less where a glyph stands closer than this (`drawHighlights`).
    static let highlightBleed: CGFloat = 2

    /// The Mac's click target over the checkbox: the marker's characters up to its
    /// bracket (`- [ ]`), not the gap before the text, where a click places the caret.
    static let taskClickCharacters = 5

    /// The least tap target on the iPhone, a side of a square (HIG, Layout: 44x44 pt).
    static let minTapSide: CGFloat = 44

    /// The iPhone's tap target over the checkbox, from the rect of the marker's slot: a
    /// `minTapSide` square centred on the drawn box, cut off where the text starts, where a tap
    /// places the caret. It reaches into the lines above and below; `nearestTap` settles overlaps.
    static func taskTapRect(slot: CGRect, size: CGFloat) -> CGRect {
        let box = taskBox(x: slot.minX, centerY: slot.midY, size: size)
        let x = box.midX - minTapSide / 2
        return CGRect(x: x, y: box.midY - minTapSide / 2, width: max(0, min(minTapSide, slot.maxX - x)), height: minTapSide)
    }

    /// Of targets whose rects hold `point`, the one whose middle is nearest (the line nearer the
    /// tap wins where two reach over each other). `nil`: none holds it.
    static func nearestTap(_ rects: [CGRect], at point: CGPoint) -> Int? {
        rects.indices.filter { rects[$0].contains(point) }
            .min { abs(rects[$0].midY - point.y) < abs(rects[$1].midY - point.y) }
    }

    /// The display row (0: the header) a tap at `y` hits, `y` measured from the header's top.
    /// Rows stay `rowHeight` tall as drawn, but each takes taps over `minTapSide`, centred on it,
    /// as far as no other row is nearer: inside the table that is the row under the finger, and
    /// the first and last rows reach out past the table's edge. `nil`: outside every row's reach.
    static func tableTapRow(y: CGFloat, rowHeight: CGFloat, rows: Int) -> Int? {
        guard rows > 0, rowHeight > 0 else { return nil }
        let reach = max(0, (minTapSide - rowHeight) / 2)
        guard y >= -reach, y < rowHeight * CGFloat(rows) + reach else { return nil }
        return min(rows - 1, max(0, Int(floor(y / rowHeight))))
    }
}
