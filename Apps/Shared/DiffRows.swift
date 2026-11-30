import CoreText
import BitKit
#if os(macOS)
import AppKit
typealias DiffColor = NSColor
#else
import UIKit
typealias DiffColor = UIColor
#endif

/// Revert To's diff rows (M7-6, GitHub's look; owner feedback in M8), drawn
/// with Core Text on both apps: two line-number gutters (old, new), a `+` /
/// `−` column, the line wrapping in its own column, a full-width tint for
/// removed and added lines (the gutters a little stronger) and a stronger
/// rounded mark behind the words that changed in a paired line.
struct DiffMetrics {
    let font: CTFont
    let ascent: CGFloat
    let descent: CGFloat
    let lineHeight: CGFloat
    let charWidth: CGFloat
    let gutter: CGFloat
    let marker: CGFloat
    let padding: CGFloat = 8
    let rowPadding: CGFloat = 2

    /// `size`: the Mac's 12 pt, the iPhone's 13 pt (SF Mono). `maxLine`: the biggest line number shown.
    init(size: CGFloat, maxLine: Int) {
        #if os(macOS)
        font = NSFont.monospacedSystemFont(ofSize: size, weight: .regular) as CTFont
        #else
        font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular) as CTFont
        #endif
        ascent = CTFontGetAscent(font)
        descent = CTFontGetDescent(font)
        lineHeight = ceil(ascent + descent + CTFontGetLeading(font)) + 1
        var glyph = CGGlyph()
        var zero = UniChar(("0" as Unicode.Scalar).value)
        CTFontGetGlyphsForCharacters(font, &zero, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        charWidth = advance.width
        gutter = ceil(CGFloat(max(2, String(maxLine).count)) * charWidth + 2 * padding)
        marker = ceil(charWidth + padding * 1.5)
    }

    var textX: CGFloat { 2 * gutter + marker }
    func textWidth(_ rowWidth: CGFloat) -> CGFloat { max(40, rowWidth - textX - padding) }
}

/// One line's layout, cached per width.
final class DiffLineLayout {
    let line: UnifiedDiff.Line
    private let framesetter: CTFramesetter
    private var cached: (width: CGFloat, height: CGFloat, frame: CTFrame)?

    init(_ line: UnifiedDiff.Line, metrics m: DiffMetrics) {
        self.line = line
        let text = line.text.isEmpty ? " " : line.text
        // Every visual line the same height, so wrapped lines and the gutters line up.
        var lineHeight = m.lineHeight
        let paragraph = withUnsafeBytes(of: &lineHeight) { raw in
            [CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: raw.baseAddress!),
             CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: raw.baseAddress!)]
        }
        let style = paragraph.withUnsafeBufferPointer { CTParagraphStyleCreate($0.baseAddress, $0.count) }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): m.font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ]
        framesetter = CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
    }

    func height(width: CGFloat, metrics m: DiffMetrics) -> CGFloat { layout(width, m).height }

    private func layout(_ width: CGFloat, _ m: DiffMetrics) -> (height: CGFloat, frame: CTFrame) {
        if let c = cached, c.width == width { return (c.height, c.frame) }
        let textWidth = m.textWidth(width)
        let fit = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(), nil, CGSize(width: textWidth, height: .greatestFiniteMagnitude), nil)
        let textHeight = max(m.lineHeight, ceil(fit.height))
        let height = textHeight + 2 * m.rowPadding
        let path = CGPath(rect: CGRect(x: m.textX, y: m.rowPadding, width: textWidth, height: textHeight + 1), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), path, nil)
        cached = (width, height, frame)
        return (height, frame)
    }

    /// Draws the row into `ctx` (a flipped, y-down context) at the size of `bounds`.
    func draw(in ctx: CGContext, bounds: CGRect, metrics m: DiffMetrics, colors c: DiffPalette) {
        let (height, frame) = layout(bounds.width, m)
        let tint: CGColor?, gutterTint: CGColor?, mark: CGColor?, sign: String
        switch line.kind {
        case .context: (tint, gutterTint, mark, sign) = (nil, nil, nil, "")
        case .removed: (tint, gutterTint, mark, sign) = (c.removedRow, c.removedGutter, c.removedWord, "\u{2212}")
        case .added: (tint, gutterTint, mark, sign) = (c.addedRow, c.addedGutter, c.addedWord, "+")
        }
        if let tint { ctx.setFillColor(tint); ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: height)) }
        if let gutterTint { ctx.setFillColor(gutterTint); ctx.fill(CGRect(x: 0, y: 0, width: 2 * m.gutter, height: height)) }

        // Core Text is y-up: flip for the text.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = .identity
        let lines = CTFrameGetLines(frame) as! [CTLine]
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(), &origins)
        let box = CTFrameGetPath(frame).boundingBox
        // The changed words' marks, behind the text.
        if let mark, !line.changes.isEmpty {
            ctx.setFillColor(mark)
            for (k, l) in lines.enumerated() {
                let r = CTLineGetStringRange(l)
                for change in line.changes {
                    let lo = max(change.lowerBound, r.location), hi = min(change.upperBound, r.location + r.length)
                    guard lo < hi else { continue }
                    let x1: CGFloat = CTLineGetOffsetForStringIndex(l, lo, nil)
                    let x2: CGFloat = CTLineGetOffsetForStringIndex(l, hi, nil)
                    let left: CGFloat = box.minX + origins[k].x + x1 - 1
                    let bottom: CGFloat = box.minY + origins[k].y - m.descent - 1
                    let rect = CGRect(x: left, y: bottom, width: x2 - x1 + 2, height: m.ascent + m.descent + 2)
                    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 3, cornerHeight: 3, transform: nil))
                    ctx.fillPath()
                }
            }
        }
        ctx.setFillColor(c.text)
        CTFrameDraw(frame, ctx)
        // Numbers and the sign on the first line's baseline.
        let baseline = box.minY + (origins.first?.y ?? 0)
        func label(_ s: String, color: CGColor, right: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): m.font,
                                                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attrs))
            let w = CTLineGetTypographicBounds(l, nil, nil, nil)
            ctx.textPosition = CGPoint(x: right - CGFloat(w), y: baseline)
            CTLineDraw(l, ctx)
        }
        let number = line.kind == .context ? c.contextNumber : c.changedNumber
        if let o = line.old { label(String(o), color: number, right: m.gutter - m.padding) }
        if let n = line.new { label(String(n), color: number, right: 2 * m.gutter - m.padding) }
        if !sign.isEmpty { label(sign, color: line.kind == .removed ? c.removedSign : c.addedSign, right: 2 * m.gutter + m.marker - m.padding / 2) }
        ctx.restoreGState()
    }
}

/// The diff's colors for one appearance, from system colors.
struct DiffPalette {
    var text, contextNumber, changedNumber: CGColor
    var removedRow, removedGutter, removedWord, removedSign: CGColor
    var addedRow, addedGutter, addedWord, addedSign: CGColor

    /// Resolved for the drawing's appearance (call while drawing).
    static func current(_ view: AnyObject? = nil) -> DiffPalette {
        #if os(macOS)
        func cg(_ c: NSColor) -> CGColor { c.cgColor }
        let (label, secondary, tertiary) = (cg(.labelColor), cg(.secondaryLabelColor), cg(.tertiaryLabelColor))
        #else
        let traits = (view as? UIView)?.traitCollection ?? UITraitCollection.current
        func cg(_ c: UIColor) -> CGColor { c.resolvedColor(with: traits).cgColor }
        let (label, secondary, tertiary) = (cg(.label), cg(.secondaryLabel), cg(.tertiaryLabel))
        #endif
        let red = DiffColor.systemRed, green = DiffColor.systemGreen
        return DiffPalette(text: label, contextNumber: tertiary, changedNumber: secondary,
                           removedRow: cg(red.withAlphaComponent(0.12)), removedGutter: cg(red.withAlphaComponent(0.2)),
                           removedWord: cg(red.withAlphaComponent(0.3)), removedSign: cg(red),
                           addedRow: cg(green.withAlphaComponent(0.12)), addedGutter: cg(green.withAlphaComponent(0.2)),
                           addedWord: cg(green.withAlphaComponent(0.3)), addedSign: cg(green))
    }
}

/// The rows of one diff as the table shows them: lines and gaps, gaps opening in place.
@MainActor
final class DiffRowModel {
    enum Row {
        case line(DiffLineLayout)
        case gap(UnifiedDiff.Gap)
    }

    let diff: UnifiedDiff
    let metrics: DiffMetrics
    private(set) var rows: [Row]

    init(_ diff: UnifiedDiff, fontSize: CGFloat) {
        self.diff = diff
        var maxLine = 1
        for r in diff.rows {
            switch r {
            case .line(let l): maxLine = max(maxLine, l.old ?? 0, l.new ?? 0)
            case .gap(let g): maxLine = max(maxLine, g.lines.last?.old ?? 0, g.lines.last?.new ?? 0)
            }
        }
        let m = DiffMetrics(size: fontSize, maxLine: maxLine)
        metrics = m
        rows = diff.rows.map { r in
            switch r {
            case .line(let l): .line(DiffLineLayout(l, metrics: m))
            case .gap(let g): .gap(g)
            }
        }
    }

    /// Opens the gap at `index`: its lines take its place. Returns how many rows replace it.
    func open(_ index: Int) -> Int {
        guard case .gap(let g) = rows[index] else { return 0 }
        rows.replaceSubrange(index...index, with: g.lines.map { .line(DiffLineLayout($0, metrics: metrics)) })
        return g.count
    }

    static func gapTitle(_ count: Int) -> String { count == 1 ? "1 unchanged line" : "\(count.formatted()) unchanged lines" }
}
