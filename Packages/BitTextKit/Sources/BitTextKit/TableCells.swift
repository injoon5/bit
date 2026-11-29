import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The booktabs look every table draws (D8, the print style): pipe tables
/// and collection tables on both platforms. A firm rule above the header and
/// under the last row, a lighter one under the header, hairlines between
/// rows; a sort chevron in the sorted column's header.
public enum TableLook {
    public static let firmRuleAlpha: CGFloat = 0.55
    public static let firmRuleWidth: CGFloat = 1
    public static let headerRuleAlpha: CGFloat = 0.3
    #if os(macOS)
    /// The header rule's width (at least a hairline).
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

    /// The sorted column's chevron: 9 pt semibold, 4 pt from the name, before it in a right-aligned column.
    public static func chevron(descending: Bool) -> String { descending ? "chevron.down" : "chevron.up" }
    public static let chevronPointSize: CGFloat = 9
    public static let chevronGap: CGFloat = 4
}

/// How a table cell's markdown looks inside the table views (D8): inline
/// styles render (bold, italic, code, links, dates) and the markers hide,
/// like in the text. Editing a cell shows its raw markdown.
enum TableCellText {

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
        let out = NSMutableAttributedString()
        var hidden = [Bool](repeating: false, count: units.count)
        for m in style.markers { for i in m.range where i < hidden.count { hidden[i] = true } }
        var i = 0
        while i < units.count {
            if hidden[i] { i += 1; continue }
            let run = style.runs.first { $0.range.contains(i) }
            var j = i
            while j < units.count, !hidden[j], style.runs.first(where: { $0.range.contains(j) }) == run { j += 1 }
            var attrs: [NSAttributedString.Key: Any] = [.font: base, .paragraphStyle: p,
                                                        .foregroundColor: header ? PlatformColor.bitSecondary : PlatformColor.bitText]
            if let r = run?.style {
                var w = weight
                if r.contains(.strong) { w = .bold }
                var font = BitFonts.font(theme.font, size: size, weight: w, italic: r.contains(.emphasis))
                if r.contains(.code) { font = BitFonts.font(theme.font, size: (size * 0.9).rounded(), weight: w, mono: true) }
                attrs[.font] = font
                if r.contains(.link) {
                    attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue
                    attrs[.underlineColor] = PlatformColor.bitTertiary
                }
                if r.contains(.date) || r.contains(.tag) { attrs[.foregroundColor] = PlatformColor.bitAccent }
            }
            out.append(NSAttributedString(string: String(decoding: units[i..<j], as: UTF16.self), attributes: attrs))
            i = j
        }
        if out.length == 0 { out.append(NSAttributedString(string: "", attributes: [.font: base, .paragraphStyle: p])) }
        return out
    }

    /// Plain-text width of a cell, for automatic column widths.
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
