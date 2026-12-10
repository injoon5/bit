import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The booktabs look every table draws (the print style): pipe tables
/// and collection tables on both platforms. A firm rule above the header and
/// under the last row, a lighter one under the header, hairlines between
/// rows; a sort chevron in the sorted column's header.
public enum TableLook {
    public static let firmRuleAlpha: CGFloat = 0.55
    public static let firmRuleWidth: CGFloat = 1
    public static let headerRuleAlpha: CGFloat = 0.3
    #if os(macOS)
    public static let headerRuleWidth: CGFloat = 0.75
    static let paddingFactor: CGFloat = 0.45
    #else
    public static let headerRuleWidth: CGFloat = 0.67
    static let paddingFactor: CGFloat = 0.5
    #endif
    public static var firmRule: PlatformColor { PlatformColor.bitText.withAlphaComponent(firmRuleAlpha) }
    public static var headerRule: PlatformColor { PlatformColor.bitText.withAlphaComponent(headerRuleAlpha) }

    /// A cell's text inset from its column's edges.
    public static func padding(_ theme: EditorTheme) -> CGFloat { (theme.bodySize * paddingFactor).rounded() }

    public static func chevron(descending: Bool) -> String { descending ? "chevron.down" : "chevron.up" }
    public static let chevronPointSize: CGFloat = 9
    public static let chevronGap: CGFloat = 4

    /// A header's sort chevron in its text rect: trailing, or leading when the
    /// column is right-aligned; the text keeps the rest.
    static func chevronLayout(text: CGRect, chevron: CGSize, rightAligned: Bool) -> (chevronX: CGFloat, text: CGRect) {
        var rest = text
        rest.size.width -= chevron.width + chevronGap
        if rightAligned { rest.origin.x += chevron.width + chevronGap }
        return (rightAligned ? text.minX : text.maxX - chevron.width, rest)
    }

    /// The booktabs rules of a header row and `rows` rows, `width` wide: firm
    /// rules above and below, the header's rule, hairlines between rows.
    static func rules(rows: Int, rowHeight: CGFloat, width: CGFloat, hair: CGFloat) -> (firm: [CGRect], header: CGRect, between: [CGRect]) {
        let firm = [CGRect(x: 0, y: 0, width: width, height: firmRuleWidth),
                    CGRect(x: 0, y: rowHeight * CGFloat(rows + 1), width: width, height: firmRuleWidth)]
        let header = CGRect(x: 0, y: rowHeight - hair, width: width, height: max(hair, headerRuleWidth))
        let between = (1..<max(1, rows)).map { CGRect(x: 0, y: rowHeight * CGFloat($0 + 1) - hair, width: width, height: hair) }
        return (firm, header, between)
    }
}

/// How a table cell's markdown looks inside the table views: every inline style renders as the
/// text's own styler sets it (bold, italic, code, links, web links, dates, tags, strike,
/// highlight, math) and the markers hide, like in the text (B-14). What only the text's own
/// fragments draw (chips, the text highlight, formula images) becomes what a stock text
/// field draws: a highlight is a background, math stays its source in the code face. Editing a
/// cell shows its raw markdown.
enum TableCellText {

    /// The text's styler, for the theme the tables are drawn in.
    private static var styler: MarkdownStyler?

    static func attributed(_ raw: String, theme: EditorTheme, header: Bool, align: PipeTable.Align) -> NSAttributedString {
        let units = Array(raw.utf16)
        // A cell is inline content only: no block markers (`- ` in a cell is text).
        let style = LineParser.inline(units)
        let size = header ? theme.tableFontSize - 1 : theme.tableFontSize
        let weight: PlatformFontWeight = header ? .semibold : .regular
        let base = BitFonts.font(theme.font, size: size, weight: weight)
        let p = NSMutableParagraphStyle()
        p.alignment = align == .center ? .center : align == .right ? .right : .natural
        p.lineBreakMode = .byTruncatingTail
        let plain: [NSAttributedString.Key: Any] = [.font: base, .paragraphStyle: p,
                                                    .foregroundColor: header ? PlatformColor.bitSecondary : PlatformColor.bitText]
        let styler = Self.styler.flatMap { $0.theme == theme ? $0 : nil } ?? MarkdownStyler(theme: theme)
        Self.styler = styler
        let ctx = MarkdownStyler.LineContext(size: size, weight: weight, mono: false, font: base, baselineOffset: 0, base: plain)
        let out = NSMutableAttributedString()
        for piece in style.visiblePieces(units) {
            let (text, run): (String, StyleRun?) = switch piece {
            case .text(let s): (s, nil)
            case .run(let s, let r): (s, r)
            }
            var attrs = plain
            if let run {
                attrs = styler.attributes(for: run.style, payload: run.payload, ctx: ctx, base: plain)
                // A click in a cell edits it: no link opens from one, and nothing is left for the
                // text's fragments to draw.
                for key in [NSAttributedString.Key.bitChip, .bitDate, .bitLink, .bitURL, .link] { attrs[key] = nil }
                // A stock field doesn't draw the text highlight: a background in its colors (the accent's).
                if run.style.contains(.highlight) {
                    attrs[.textHighlightStyle] = nil
                    attrs[.backgroundColor] = PlatformColor.bitAccent.withAlphaComponent(0.22)
                }
            }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        if out.length == 0 { out.append(NSAttributedString(string: "", attributes: [.font: base, .paragraphStyle: p])) }
        return out
    }

    static func naturalWidth(_ raw: String, theme: EditorTheme, header: Bool) -> CGFloat {
        attributed(raw, theme: theme, header: header, align: .none).size().width
    }

    /// Column widths that fill `available` (the text column): relative
    /// `widths=` when set; otherwise by content, never narrower than a minimum,
    /// widening proportionally to fill. Wider than `available` → it scrolls.
    static func columnWidths(_ t: PipeTable, theme: EditorTheme, available: CGFloat, padding: CGFloat) -> [CGFloat] {
        let n = t.columnCount
        let minimum = (theme.bodySize * 4.5).rounded()
        var natural = [CGFloat](repeating: minimum, count: n)
        for c in 0..<n {
            var w = naturalWidth(t.header[c], theme: theme, header: true) + 14   // room for a sort arrow
            for r in t.rows.prefix(200) { w = max(w, naturalWidth(r[c], theme: theme, header: false)) }
            natural[c] = min(max(minimum, (w + 2 * padding).rounded(.up)), (theme.bodySize * 22).rounded())
        }
        let sum = natural.reduce(0, +)
        // Never narrower than the content needs (capped per column): a table
        // that doesn't fit gets wider and scrolls sideways.
        let width = max(available, sum)
        if !t.widths.isEmpty {
            let total = CGFloat(t.widths.reduce(0, +))
            let proportional = t.widths.map { width * CGFloat($0) / total }
            // Relative widths, but a column that would cut its content takes what it needs.
            let short = zip(proportional, natural).map { max($0, min($1, $0 * 1.6)) }
            return short.map { max(minimum, $0.rounded(.down)) }
        }
        guard sum < width else { return natural }
        let extra = width - sum
        return natural.map { ($0 + extra * $0 / sum).rounded(.down) }
    }
}
