import Foundation
import CoreGraphics
import CoreText
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Hands out `BitLayoutFragment`s, and holds what they need from their view.
/// Set as the text layout manager's delegate (one per view, owned by its engine).
final class BitTextLayoutDelegate: NSObject, NSTextLayoutManagerDelegate {
    /// iPhone: bit's spelling marks show only while the page is being edited, like the system's.
    nonisolated(unsafe) var showsSpelling = false
    /// Whether some line keeps an attachment run drawn under itself right now (the caret is in
    /// a run). Only then is a paragraph looked at before its fragment is made: reading every
    /// paragraph's attributes here cost about 1 ms on an edit that lays the whole page out again.
    nonisolated(unsafe) var hasRunBelow = false
    /// The web link under the pointer (Mac) or under a finger (iPhone), as a range of the
    /// text: its arrow moves a point up and out, or a tint lies behind it while it is pressed.
    /// Set by the view, which then has the link's lines drawn again (no restyle, no layout).
    struct ActiveLink: Equatable {
        var range: NSRange
        var pressed: Bool
    }
    nonisolated(unsafe) var activeLink: ActiveLink?

    nonisolated func textLayoutManager(_ textLayoutManager: NSTextLayoutManager,
                                       textLayoutFragmentFor location: any NSTextLocation,
                                       in textElement: NSTextElement) -> NSTextLayoutFragment {
        // A line that keeps an attachment run drawn under itself gets the fragment that makes
        // the room. Every other line gets the plain one, which overrides nothing about layout.
        if hasRunBelow, let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0,
           let below = text.attribute(.bitAttachmentsBelow, at: 0, effectiveRange: nil) as? AttachmentDrawing {
            let fragment = BitBlockBelowFragment(textElement: textElement, range: textElement.elementRange)
            fragment.below = below
            return fragment
        }
        return BitLayoutFragment(textElement: textElement, range: textElement.elementRange)
    }
}

/// The fragment of a line that shows as source (the caret is on it) and keeps its attachment
/// run drawn under itself: it reserves the run's height below its own lines, so the line keeps
/// its height (and the caret its own), and the run doesn't vanish when its source appears.
nonisolated final class BitBlockBelowFragment: BitLayoutFragment {
    override var bottomMargin: CGFloat { below.map { $0.height } ?? super.bottomMargin }
}

/// Draws what attributes alone can't: rounded chips behind dates and inline
/// code, the code block background, the quote bar, bullets and checkboxes in
/// place of hidden list markers, hanging heading markers, spelling marks,
/// formulas and attachments. Text itself is drawn by `super`.
nonisolated class BitLayoutFragment: NSTextLayoutFragment {

    static let overdraw: CGFloat = 14

    /// How many times fragments drew, and how many of those drew attachments (checks).
    nonisolated(unsafe) static var drawCount = 0
    nonisolated(unsafe) static var attachmentDrawCount = 0
    /// The images whose last drawing anywhere was the skeleton (checks: none may stay so once it has arrived).
    nonisolated(unsafe) static var skeletonLast: Set<String> = []
    private static let countLock = NSLock()
    private static func note(_ src: String, skeleton: Bool) {
        countLock.withLock { if skeleton { _ = skeletonLast.insert(src) } else { _ = skeletonLast.remove(src) } }
    }

    /// What a fragment drew behind or over its text, for the check that measures decorations
    /// against the glyphs beside them (`BitTextView.checkDecorations`). `rect` is in the fragment's
    /// own coordinates; `range` the characters it belongs to.
    struct Drawn {
        var kind: String
        var rect: CGRect
        var range: NSRange
    }
    /// Set by the check while it draws a fragment into a scratch context; nil otherwise.
    nonisolated(unsafe) static var recorder: ((Drawn) -> Void)?
    private func record(_ kind: String, _ rect: CGRect, _ range: NSRange, at point: CGPoint) {
        Self.recorder?(Drawn(kind: kind, rect: rect.offsetBy(dx: -point.x, dy: -point.y), range: range))
    }

    /// Where the glyph of the character at `index` starts on its line.
    ///
    /// `locationForCharacter(at:)` is where the caret goes, and TextKit puts the caret in the
    /// middle of a kern that follows the character before (measured: a 5 pt kern moves the next
    /// character's location by 2.5 pt and its glyph by 5). Everything drawn against glyphs
    /// starts from here, or it sits half a kern off: chips touched their neighbours, and a
    /// nested item's bullet or checkbox stood further from its text than a top-level one's.
    static func glyphX(_ line: NSTextLineFragment, _ index: Int, in text: NSAttributedString) -> CGFloat {
        var x = line.locationForCharacter(at: index).x
        if index > line.characterRange.location, index - 1 < text.length,
           let kern = text.attribute(.kern, at: index - 1, effectiveRange: nil) as? CGFloat {
            x += kern / 2
        }
        return x
    }

    private var containerWidth: CGFloat {
        textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width
    }

    private var layoutDelegate: BitTextLayoutDelegate? { textLayoutManager?.delegate as? BitTextLayoutDelegate }

    /// An attachment run drawn in the room under this line's text (`BitBlockBelowFragment`).
    fileprivate(set) var below: AttachmentDrawing?

    override var renderingSurfaceBounds: CGRect {
        // Allow drawing across the whole container width (code block
        // background, hanging decorations), not just the glyphs.
        // Also reach into the left margin, where heading markers hang.
        let frame = layoutFragmentFrame
        // Vertical room too: an inline formula (a fraction) may be taller than its line.
        // (Checking each paragraph for math here cost ~4 ms a keystroke: this is called a lot.)
        let over = Self.overdraw
        let full = CGRect(x: -frame.minX - EditorMetrics.hangReach, y: -over,
                          width: containerWidth + EditorMetrics.hangReach, height: frame.height + 2 * over)
        return super.renderingSurfaceBounds.union(full)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let paragraph = textElement as? NSTextParagraph else {
            super.draw(at: point, in: context)
            return
        }
        let text = paragraph.attributedString
        let length = text.length
        Self.drawCount += 1

        context.saveGState()
        if length > 0, let block = text.attribute(.bitBlock, at: 0, effectiveRange: nil) as? String {
            drawBlock(block, text: text, at: point, in: context)
        }
        if length > 0, let quote = text.attribute(.bitQuote, at: 0, effectiveRange: nil) as? QuoteDrawing {
            drawQuote(quote, text: text, at: point, in: context)
        }
        if length > 0 {
            drawPressedLink(text, at: point, in: context)
            drawHighlights(text, at: point, in: context)
            drawChips(text, at: point, in: context)
            drawDateChips(text, at: point, in: context)
        }
        context.restoreGState()

        super.draw(at: point, in: context)

        if length > 0 {
            context.saveGState()
            drawDecorations(text, at: point, in: context)
            drawSymbols(text, at: point, in: context)
            drawHangingMarker(text, at: point, in: context)
            drawSpellingMarks(text, at: point, in: context)
            drawMath(text, at: point, in: context)
            drawAttachments(text, at: point, in: context)
            context.restoreGState()
        }
    }

    // MARK: - Blocks

    private func drawBlock(_ block: String, text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let frame = layoutFragmentFrame
        switch BlockDecoration(rawValue: block) {
        case .code:
            // One rounded block for the run: its first line carries the top corners, its last the
            // bottom ones, and the background stops before the space after the block.
            let edge = BlockEdge(rawValue: text.attribute(.bitBlockEdge, at: 0, effectiveRange: nil) as? Int ?? 0)
            let left = (style?.headIndent ?? 0) - EditorMetrics.codeInset
            let right = containerWidth + (style?.tailIndent ?? 0) + EditorMetrics.codeInset
            let rect = CGRect(x: point.x - frame.minX + left, y: point.y,
                              width: right - left, height: frame.height - (style?.paragraphSpacing ?? 0))
            context.setFillColor(resolve(.bitFill))
            context.addPath(Self.roundedRect(rect, top: edge.contains(.top) ? EditorMetrics.blockRadius : 0,
                                             bottom: edge.contains(.bottom) ? EditorMetrics.blockRadius : 0))
            context.fillPath()
        case .quote:
            break   // drawn from `.bitQuote`
        case .rule:
            // `---`: one device pixel across the column, on a pixel boundary, in the middle of the line.
            let spacing = style?.paragraphSpacing ?? 0
            let scale = max(1, context.ctm.a.magnitude)
            let hair = 1 / scale
            let device = context.convertToDeviceSpace(CGPoint(x: point.x - frame.minX, y: point.y + (frame.height - spacing) / 2))
            let y = context.convertToUserSpace(CGPoint(x: device.x, y: device.y.rounded())).y
            context.setFillColor(resolve(.bitSeparator))
            context.fill(CGRect(x: point.x - frame.minX, y: y, width: containerWidth, height: hair))
        case nil:
            break
        }
    }

    /// A rectangle with its top corners and its bottom corners rounded separately (0: square).
    static func roundedRect(_ r: CGRect, top: CGFloat, bottom: CGFloat) -> CGPath {
        let t = min(top, r.width / 2, r.height / 2), b = min(bottom, r.width / 2, r.height / 2)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: r.minX + t, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - t, y: r.minY))
        if t > 0 { path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + t), radius: t) }
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - b))
        if b > 0 { path.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - b, y: r.maxY), radius: b) }
        path.addLine(to: CGPoint(x: r.minX + b, y: r.maxY))
        if b > 0 { path.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - b), radius: b) }
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + t))
        if t > 0 { path.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + t, y: r.minY), radius: t) }
        path.closeSubpath()
        return path
    }

    // MARK: - Quotes

    /// A quote's bars: one for each `>`. A bar runs the whole height of its line, through the
    /// space after it, when the next line is as deep, so a quote of several lines has one bar;
    /// where its run starts or ends it stands in a little and is round.
    private func drawQuote(_ quote: QuoteDrawing, text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let frame = layoutFragmentFrame
        let spacing = style?.paragraphSpacing ?? 0
        let width = EditorMetrics.quoteBarWidth, inset = EditorMetrics.quoteBarInset
        let left = point.x - frame.minX
        if let callout = quote.callout {
            // A callout: one tinted block for the run, its bar the kind's color down its left
            // edge. The first line carries the top corners, the last the bottom ones, and the
            // tint stops before the space after the callout.
            let starts = quote.before == 0, ends = quote.after == 0
            let rect = CGRect(x: left, y: point.y, width: containerWidth, height: frame.height - (ends ? quote.outerGap : 0))
            let radius = EditorMetrics.blockRadius
            context.saveGState()
            context.addPath(Self.roundedRect(rect, top: starts ? radius : 0, bottom: ends ? radius : 0))
            context.clip()
            context.setFillColor(resolve(callout.color).copy(alpha: isDark ? 0.14 : 0.09) ?? resolve(.bitFill))
            context.fill(rect)
            context.setFillColor(resolve(callout.color))
            context.fill(CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height))
            context.restoreGState()
            record("callout bar", CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), NSRange(location: 0, length: Self.markerLength(text)), at: point)
            return
        }
        guard quote.showsBars else { return }
        context.setFillColor(resolve(.bitTertiary))
        for level in 0..<quote.depth {
            let starts = level >= quote.before, ends = level >= quote.after
            let top = point.y + (starts ? inset : 0)
            let bottom = point.y + frame.height - (ends ? spacing + inset : 0)
            guard bottom > top else { continue }
            let rect = CGRect(x: left + CGFloat(level) * quote.slot, y: top, width: width, height: bottom - top)
            context.addPath(Self.roundedRect(rect, top: starts ? width / 2 : 0, bottom: ends ? width / 2 : 0))
            // The bar belongs to the marker's characters (the text after them is its neighbour).
            if level == quote.depth - 1 { record("quote bar", rect, NSRange(location: 0, length: Self.markerLength(text)), at: point) }
        }
        context.fillPath()
    }

    // MARK: - Highlights

    /// `==text==`: a marker's stroke behind the text, not a box around it. It covers the letters
    /// from a little above the x-height to just under the baseline, so the line keeps its air;
    /// its ends lean and its top and bottom are a hair off level, each stroke a little
    /// different (from where it starts), as a hand would leave it; the ink is denser along its
    /// lower edge. Where the text wraps, each line has its own stroke.
    private func drawHighlights(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        text.enumerateAttribute(.bitHighlight, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let highlight = value as? HighlightDrawing else { return }
            // The largest type in it decides the stroke's height (it may start with a collapsed
            // marker, or hold code set smaller).
            var size: CGFloat = 0
            text.enumerateAttribute(.font, in: range) { font, _, _ in size = max(size, (font as? PlatformFont)?.pointSize ?? 0) }
            if size < 1 { size = 16 }
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            for line in textLineFragments {
                let lineRange = line.characterRange
                let a = max(range.location, lineRange.location)
                let b = min(NSMaxRange(range), NSMaxRange(lineRange))
                guard a < b else { continue }
                let starts = a == range.location, ends = b == NSMaxRange(range)
                let x0 = max(0, Self.glyphX(line, a, in: text) - (starts ? highlight.bleed : 0))
                let x1 = Self.glyphX(line, b, in: text) + (ends ? highlight.bleed : 0)
                guard x1 - x0 > 1 else { continue }
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
                let rect = CGRect(x: point.x + line.typographicBounds.minX + x0, y: baseline - size * 0.80,
                                  width: x1 - x0, height: size * 1.04)
                record("highlight", rect, NSRange(location: a, length: b - a), at: point)
                // A few numbers that stay the same for this stroke: from where it starts, not from chance.
                var seed = UInt64(truncatingIfNeeded: a &* 2654435761 &+ Int(rect.width) &+ 17)
                func wobble(_ amount: CGFloat) -> CGFloat {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return (CGFloat((seed >> 33) % 2001) / 1000 - 1) * amount
                }
                let lean = min(1.6, rect.width / 6), tilt = min(0.9, size * 0.05)
                let tl = CGPoint(x: rect.minX + lean * 0.5 + wobble(0.4), y: rect.minY + wobble(tilt))
                let tr = CGPoint(x: rect.maxX + wobble(0.4), y: rect.minY + wobble(tilt))
                let br = CGPoint(x: rect.maxX - lean * 0.5 + wobble(0.4), y: rect.maxY + wobble(tilt))
                let bl = CGPoint(x: rect.minX + wobble(0.4), y: rect.maxY + wobble(tilt))
                let radius = min(size * 0.2, rect.height / 2, rect.width / 2)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: (tl.x + tr.x) / 2, y: (tl.y + tr.y) / 2))
                path.addArc(tangent1End: tr, tangent2End: br, radius: radius)
                path.addArc(tangent1End: br, tangent2End: bl, radius: radius)
                path.addArc(tangent1End: bl, tangent2End: tl, radius: radius)
                path.addArc(tangent1End: tl, tangent2End: tr, radius: radius)
                path.closeSubpath()
                // Yellow ink: lighter at the top of the stroke, pooled at the bottom. In dark the
                // same yellow, held back so the text over it stays the brighter of the two.
                let ink = resolve(.systemYellow)
                let top = ink.copy(alpha: isDark ? 0.20 : 0.34) ?? ink, bottom = ink.copy(alpha: isDark ? 0.34 : 0.58) ?? ink
                context.saveGState()
                context.addPath(path)
                context.clip()
                if let gradient = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1]) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
                } else {
                    context.setFillColor(bottom)
                    context.fill(rect.insetBy(dx: -2, dy: -2))
                }
                context.restoreGState()
            }
        }
    }

    // MARK: - The link under the pointer or a finger

    /// The part of the active link that is in this paragraph, and whether it is pressed.
    private func activeLink(in text: NSAttributedString) -> (range: NSRange, pressed: Bool)? {
        guard let active = layoutDelegate?.activeLink, let tlm = textLayoutManager, let start = textElement?.elementRange?.location else { return nil }
        let offset = tlm.offset(from: tlm.documentRange.location, to: start)
        let lo = max(active.range.location - offset, 0), hi = min(NSMaxRange(active.range) - offset, text.length)
        guard lo < hi else { return nil }
        return (NSRange(location: lo, length: hi - lo), active.pressed)
    }

    /// A finger on a web link: a soft tint behind its text until the finger lifts.
    private func drawPressedLink(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard let (range, pressed) = activeLink(in: text), pressed else { return }
        var size: CGFloat = 0
        text.enumerateAttribute(.font, in: range) { font, _, _ in size = max(size, (font as? PlatformFont)?.pointSize ?? 0) }
        if size < 1 { size = 16 }
        let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
        context.setFillColor(resolve(.bitAccent).copy(alpha: isDark ? 0.26 : 0.16) ?? resolve(.bitFill))
        for line in textLineFragments {
            let lineRange = line.characterRange
            let a = max(range.location, lineRange.location), b = min(NSMaxRange(range), NSMaxRange(lineRange))
            guard a < b else { continue }
            let x0 = max(0, Self.glyphX(line, a, in: text) - 3), x1 = Self.glyphX(line, b, in: text) + 1.5
            let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
            let rect = CGRect(x: point.x + line.typographicBounds.minX + x0, y: baseline - size * 0.95, width: x1 - x0, height: size * 1.24)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        }
        context.fillPath()
    }

    // MARK: - Symbols in the line

    /// A web link's arrow after its text, and a callout's sign before its title: an SF Symbol in
    /// the room the styler reserved, tinted, centered on the middle of the text's cap height.
    private func drawSymbols(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let scale = max(1, context.ctm.a.magnitude.rounded(.up))
        for (key, trailing) in [(NSAttributedString.Key.bitLinkArrow, true), (.bitCalloutIcon, false)] {
            text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard let symbol = value as? SymbolDrawing,
                      let image = SymbolImages.image(symbol.name, pointSize: symbol.pointSize, bold: symbol.bold, scale: scale) else { return }
                // The arrow stands at the end of the room after its character; the sign at the start of the marker's.
                let anchor = trailing ? NSMaxRange(range) : range.location
                guard let line = textLineFragments.first(where: { NSLocationInRange(range.location, $0.characterRange) }) else { return }
                let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
                var x = point.x + line.typographicBounds.minX + Self.glyphX(line, anchor, in: text)
                if trailing { x -= image.size.width + EditorMetrics.linkArrowTail }
                var middle = baseline - symbol.textSize * (trailing ? 0.37 : 0.35)
                // Under the pointer the arrow leans the way it points: a point up and out (the room after it holds it).
                if trailing, let active = self.activeLink(in: text), !active.pressed, NSLocationInRange(range.location, active.range) {
                    x += 1
                    middle -= 1
                }
                let rect = CGRect(x: x, y: (middle - image.size.height / 2), width: image.size.width, height: image.size.height)
                record(trailing ? "link arrow" : "callout sign", rect, NSRange(location: anchor, length: 0), at: point)
                let color = resolve(symbol.callout?.color ?? .bitAccent)
                context.saveGState()
                // The context is flipped (y down); the bitmap is upright.
                context.translateBy(x: rect.minX, y: rect.maxY)
                context.scaleBy(x: 1, y: -1)
                let local = CGRect(origin: .zero, size: rect.size)
                context.beginTransparencyLayer(in: local, auxiliaryInfo: nil)
                context.draw(image.image, in: local)
                context.setBlendMode(.sourceIn)
                context.setFillColor(color)
                context.fill(local)
                context.endTransparencyLayer()
                context.restoreGState()
            }
        }
    }

    // MARK: - Chips

    private var isDark: Bool {
        #if os(macOS)
        NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #else
        UITraitCollection.current.userInterfaceStyle == .dark
        #endif
    }

    /// A tint behind a chip's text: 12 % of its color, 18 % in dark (12 % of a color on black nearly vanishes).
    private func chipFill(_ color: PlatformColor) -> CGColor {
        resolve(color).copy(alpha: isDark ? 0.18 : 0.12) ?? resolve(.bitFill)
    }

    private func drawChips(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let pad = EditorMetrics.chipPad
        text.enumerateAttribute(.bitChip, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let kind = (value as? String).flatMap(ChipKind.init(rawValue:)) else { return }
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            for line in textLineFragments {
                let lineRange = line.characterRange
                let a = max(range.location, lineRange.location)
                let b = min(NSMaxRange(range), NSMaxRange(lineRange))
                guard a < b else { continue }
                // The styler reserved `pad` before the chip's first glyph and after its last, so the fill
                // has its own room and touches no neighbour: a kern on the hidden markers around it, or
                // (its markers showing, part of it) on the character before it and on its own last one.
                // A chip that wraps is cut flush where the line breaks.
                let x0 = Self.glyphX(line, a, in: text) - (a == range.location ? pad : 0)
                var x1 = Self.glyphX(line, b, in: text)
                if b == NSMaxRange(range), !kind.isSource { x1 += pad }
                let baseline = line.typographicBounds.minY + line.glyphOrigin.y - offset
                let ascent = font?.ascender ?? 12, descent = -(font?.descender ?? -3)
                let rect = CGRect(x: point.x + line.typographicBounds.minX + max(0, x0),
                                  y: point.y + baseline - ascent - 1,
                                  width: x1 - max(0, x0), height: ascent + descent + 2)
                guard rect.width > 0 else { continue }
                record("chip (\(kind.rawValue))", rect, NSRange(location: a, length: b - a), at: point)
                context.setFillColor(kind.isDate ? chipFill(.bitAccent) : resolve(.bitFill))
                context.addPath(CGPath(roundedRect: rect, cornerWidth: min(EditorMetrics.chipRadius, rect.width / 2),
                                       cornerHeight: min(EditorMetrics.chipRadius, rect.height / 2), transform: nil))
                context.fillPath()
            }
        }
    }

    /// A date in words: the chip and its label, over the width its collapsed ISO text reserves.
    private func drawDateChips(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let pad = EditorMetrics.chipPad
        text.enumerateAttribute(.bitDateChip, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let chip = value as? DateChipDrawing else { return }
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            let font = PlatformFont.monospacedDigitSystemFont(ofSize: chip.fontSize, weight: .semibold)
            for line in textLineFragments {
                let lineRange = line.characterRange
                guard range.location >= lineRange.location, range.location < NSMaxRange(lineRange) else { continue }
                let x = point.x + line.typographicBounds.minX + Self.glyphX(line, range.location, in: text)
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
                let rect = CGRect(x: x, y: baseline - font.ascender - 1, width: chip.width + 2 * pad, height: font.ascender - font.descender + 2)
                let ink: PlatformColor = switch chip.tone {
                case .accent: .bitAccent
                case .overdue: .systemRed
                case .done: .bitSecondary
                }
                record("date chip", rect, range, at: point)
                context.setFillColor(chip.tone == .done ? resolve(.bitFill) : chipFill(ink))
                context.addPath(CGPath(roundedRect: rect, cornerWidth: EditorMetrics.chipRadius, cornerHeight: EditorMetrics.chipRadius, transform: nil))
                context.fillPath()
                let label = CTLineCreateWithAttributedString(NSAttributedString(string: chip.label, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): resolve(ink),
                ]))
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = CGPoint(x: x + pad, y: baseline)
                CTLineDraw(label, context)
                context.restoreGState()
            }
        }
    }

    // MARK: - Math (M3)

    /// Inline formulas over their reserved width, and a display formula
    /// centered in its block's reserved height. The images are masks, filled
    /// with the text colour.
    private func drawMath(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let ink = resolve(.bitText)
        if text.length > 0, let math = text.attribute(.bitMathBlock, at: 0, effectiveRange: nil) as? MathDrawing {
            if let image = MathImages.cachedImage(math.latex, display: true, size: math.size) {
                let frame = layoutFragmentFrame
                let w = min(image.size.width, containerWidth)
                let h = image.size.height * (w / image.size.width)
                let rect = CGRect(x: point.x - frame.minX + (containerWidth - w) / 2, y: point.y + (frame.height - h) / 2, width: w, height: h)
                fill(image, in: rect, color: ink, context: context)
            }
        }
        text.enumerateAttribute(.bitMath, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let math = value as? MathDrawing,
                  let image = MathImages.cachedImage(math.latex, display: false, size: math.size) else { return }
            let size = math.size
            for line in textLineFragments {
                let lr = line.characterRange
                guard range.location >= lr.location, range.location < NSMaxRange(lr) else { continue }
                let x0 = Self.glyphX(line, range.location, in: text)
                let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
                // Centre the formula on the math axis (about half the x-height above the baseline).
                let axis = baseline - size * 0.25
                let rect = CGRect(x: point.x + line.typographicBounds.minX + x0 + 1, y: axis - image.size.height / 2,
                                  width: image.size.width, height: image.size.height)
                record("inline math", rect, range, at: point)
                fill(image, in: rect, color: ink, context: context)
            }
        }
    }

    // MARK: - Attachments (M3)

    private func drawAttachments(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard text.length > 0 else { return }
        // Over the line's whole height (its source is hidden), or in the room under the line (its source shows).
        let inPlace = text.attribute(.bitAttachments, at: 0, effectiveRange: nil) as? AttachmentDrawing
        guard let drawing = inPlace ?? below else { return }
        let top = inPlace != nil ? point.y : point.y + layoutFragmentFrame.height - drawing.height
        Self.attachmentDrawCount += 1
        let sources = drawing.sources
        let infos = sources.map { Attachments.describe($0) }
        // Where the line's styling put them: the same rects its height was reserved for.
        let rects = drawing.rects
        let origin = CGPoint(x: point.x - layoutFragmentFrame.minX, y: top)
        for (i, src) in sources.enumerated() where i < rects.count {
            let r = rects[i].offsetBy(dx: origin.x, dy: origin.y)
            let info = infos[i]
            context.saveGState()
            let path = CGPath(roundedRect: r, cornerWidth: 6, cornerHeight: 6, transform: nil)
            switch info.kind {
            case .image, .missing:
                let scale = max(1, context.ctm.a.magnitude)
                if info.kind == .image, let image = Attachments.prepared(src, size: r.size, scale: scale, radius: 6) {
                    // Arriving over its skeleton: fade in once (0.2 s), in place.
                    let fade = Attachments.fadeFraction(src)
                    if fade < 1 {
                        Skeleton.draw(in: r, radius: 6, fill: resolve(.bitFill), glyph: resolve(.bitTertiary).copy(alpha: 0.35) ?? resolve(.bitTertiary), in: context)
                        context.setAlpha(fade)
                    }
                    // Cropped, scaled and rounded once (Attachments.prepared): a plain copy here.
                    context.translateBy(x: 0, y: r.minY + r.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.interpolationQuality = .none
                    context.draw(image, in: r)
                    Self.note(src, skeleton: false)
                } else {
                    // Not downloaded or not decoded yet: the skeleton, at the image's final size.
                    Skeleton.draw(in: r, radius: 6, fill: resolve(.bitFill), glyph: resolve(.bitTertiary).copy(alpha: 0.35) ?? resolve(.bitTertiary), in: context)
                    Attachments.noteSkeleton(src)
                    if info.kind == .image { Self.note(src, skeleton: true) }
                }
            default:
                context.addPath(path)
                context.setFillColor(resolve(.bitFill))
                context.fillPath()
                let icon = CGRect(x: r.minX + 12, y: r.midY - 15, width: 24, height: 30)
                let fold: CGFloat = 8
                let page = CGMutablePath()
                page.move(to: CGPoint(x: icon.minX + 2, y: icon.minY))
                page.addLine(to: CGPoint(x: icon.maxX - fold, y: icon.minY))
                page.addLine(to: CGPoint(x: icon.maxX, y: icon.minY + fold))
                page.addLine(to: CGPoint(x: icon.maxX, y: icon.maxY - 2))
                page.addQuadCurve(to: CGPoint(x: icon.maxX - 2, y: icon.maxY), control: CGPoint(x: icon.maxX, y: icon.maxY))
                page.addLine(to: CGPoint(x: icon.minX + 2, y: icon.maxY))
                page.addQuadCurve(to: CGPoint(x: icon.minX, y: icon.maxY - 2), control: CGPoint(x: icon.minX, y: icon.maxY))
                page.addLine(to: CGPoint(x: icon.minX, y: icon.minY + 2))
                page.addQuadCurve(to: CGPoint(x: icon.minX + 2, y: icon.minY), control: CGPoint(x: icon.minX, y: icon.minY))
                page.closeSubpath()
                let tint = info.kind == .pdf ? CGColor(red: 0.86, green: 0.27, blue: 0.24, alpha: 1) : resolve(.bitTertiary)
                context.setFillColor(tint)
                context.addPath(page)
                context.fillPath()
                context.setFillColor(CGColor(gray: 1, alpha: 0.45))
                context.move(to: CGPoint(x: icon.maxX - fold, y: icon.minY))
                context.addLine(to: CGPoint(x: icon.maxX - fold, y: icon.minY + fold))
                context.addLine(to: CGPoint(x: icon.maxX, y: icon.minY + fold))
                context.closePath()
                context.fillPath()
                let kind = info.kind == .pdf ? "PDF" : info.kind == .missing ? "Downloading…" : "File"
                drawText(info.name.isEmpty ? PageText.untitled : info.name, at: CGPoint(x: icon.maxX + 12, y: r.midY - 2), size: 14,
                         color: resolve(.bitText), maxWidth: r.width - 60, context: context)
                drawText(kind, at: CGPoint(x: icon.maxX + 12, y: r.midY + 15), size: 11.5, color: resolve(.bitSecondary),
                         maxWidth: r.width - 60, context: context)
            }
            context.restoreGState()
        }
    }

    private func drawText(_ s: String, at baseline: CGPoint, size: CGFloat, color: CGColor, maxWidth: CGFloat, context: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.system, size, nil)!
        let attr = NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
        var line = CTLineCreateWithAttributedString(attr)
        if CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth,
           let truncated = CTLineCreateTruncatedLine(line, maxWidth, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [
               NSAttributedString.Key(kCTFontAttributeName as String): font,
               NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))) {
            line = truncated
        }
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = baseline
        CTLineDraw(line, context)
        context.restoreGState()
    }

    private func fill(_ image: MathImages.Image, in rect: CGRect, color: CGColor, context: CGContext) {
        context.saveGState()
        // The context is flipped (y down); a mask draws upright in an unflipped space.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.clip(to: CGRect(origin: .zero, size: rect.size), mask: image.mask)
        context.setFillColor(color)
        context.fill(CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: - Spelling marks

    /// Round red dots under the flagged text, the way iOS marks a misspelling.
    private func drawSpellingMarks(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard layoutDelegate?.showsSpelling == true else { return }
        text.enumerateAttribute(.bitSpelling, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard value != nil else { return }
            let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            let size = font?.pointSize ?? 17
            let d = size * 0.16   // ≈ 2.7 pt at 17 pt, like the system's dots
            let step = d * 1.45
            context.setFillColor(resolve(.systemRed))
            for line in textLineFragments {
                let lineRange = line.characterRange
                let a = max(range.location, lineRange.location)
                let b = min(NSMaxRange(range), NSMaxRange(lineRange))
                guard a < b else { continue }
                let x0 = point.x + line.typographicBounds.minX + Self.glyphX(line, a, in: text)
                let x1 = point.x + line.typographicBounds.minX + Self.glyphX(line, b, in: text)
                let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
                let y = baseline + max(2.5, -(font?.descender ?? -4) * 0.85)
                let count = max(1, Int(((x1 - x0) - d) / step) + 1)
                let start = x0 + ((x1 - x0) - (CGFloat(count - 1) * step + d)) / 2
                for k in 0..<count {
                    context.fillEllipse(in: CGRect(x: start + CGFloat(k) * step, y: y - d / 2, width: d, height: d))
                }
            }
        }
    }

    // MARK: - Hanging heading marker

    /// Draws a revealed `##` right-aligned in the margin, a small gap before
    /// the heading's first character, on the heading's baseline.
    private func drawHangingMarker(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard let first = textLineFragments.first else { return }
        // The longest range: the short lookup may stop early where other attributes change
        // (a link or bold inside the heading's first word), which would move the marker.
        var range = NSRange()
        guard let marker = text.attribute(.bitHangingMarker, at: 0, longestEffectiveRange: &range,
                                          in: NSRange(location: 0, length: text.length)) as? NSAttributedString,
              marker.length > 0,
              let font = marker.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont,
              let color = marker.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? PlatformColor
        else { return }
        let offset = text.attribute(.baselineOffset, at: NSMaxRange(range) < text.length ? NSMaxRange(range) : 0,
                                    effectiveRange: nil) as? CGFloat ?? 0
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: marker.string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let gap = (font.pointSize * 0.35).rounded()
        let contentX = Self.glyphX(first, NSMaxRange(range), in: text)
        let x = point.x + first.typographicBounds.minX + contentX - gap - width
        let baseline = point.y + first.typographicBounds.minY + first.glyphOrigin.y - offset
        record("heading marker", CGRect(x: x, y: baseline - font.ascender, width: width, height: font.ascender - font.descender), range, at: point)
        context.setFillColor(resolve(color))
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, context)
    }

    /// How many characters at the start of a line are its block marker (hidden but as wide as
    /// ever, or showing): up to the first character that has neither a mark nor the clear color.
    private static func markerLength(_ text: NSAttributedString) -> Int {
        var n = 0
        while n < text.length {
            let color = text.attribute(.foregroundColor, at: n, effectiveRange: nil) as? PlatformColor
            #if os(macOS)
            let alpha = color?.usingColorSpace(.deviceRGB)?.alphaComponent ?? 1
            #else
            var alpha: CGFloat = 1
            color?.getWhite(nil, alpha: &alpha)
            #endif
            if alpha > 0.01, text.attribute(.bitDecoration, at: n, effectiveRange: nil) == nil { break }
            n += 1
        }
        return n
    }

    // MARK: - Bullets and checkboxes

    private func drawDecorations(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard let first = textLineFragments.first else { return }
        text.enumerateAttribute(.bitDecoration, in: NSRange(location: 0, length: text.length)) { value, range, stop in
            guard let mark = value as? MarkDrawing else { return }
            stop.pointee = true
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            let size = mark.size
            let x = point.x + first.typographicBounds.minX + Self.glyphX(first, range.location, in: text)
            let baseline = point.y + first.typographicBounds.minY + first.glyphOrigin.y - offset
            let centerY = baseline - EditorMetrics.markCenter(size: size)

            switch mark.kind {
            case .bullet:
                let center = CGPoint(x: x + EditorMetrics.bulletCenterX(size: size), y: centerY)
                let r = EditorMetrics.bulletRadius(size: size)
                record("bullet", CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r), range, at: point)
                ListMarks.drawBullet(center: center, size: size, color: resolve(.bitSecondary), in: context)
            case .task, .taskDone:
                let checked = mark.kind == .taskDone
                // On whole device pixels: a box at a fractional origin has edges of different weights.
                let box = EditorMetrics.taskBox(x: x, centerY: centerY, size: size)
                let device = context.convertToDeviceSpace(box.origin)
                let origin = context.convertToUserSpace(CGPoint(x: device.x.rounded(), y: device.y.rounded()))
                record("checkbox", CGRect(origin: origin, size: box.size), range, at: point)
                ListMarks.drawTaskBox(CGRect(origin: origin, size: box.size), checked: checked,
                                      color: resolve(checked ? .bitAccent : .bitTertiary), in: context)
            }
        }
    }

    private func resolve(_ color: PlatformColor) -> CGColor {
        #if os(macOS)
        var result = color.cgColor
        NSAppearance.currentDrawing().performAsCurrentDrawingAppearance { result = color.cgColor }
        return result
        #else
        return color.resolvedColor(with: UITraitCollection.current).cgColor
        #endif
    }
}

/// The list marks the fragment draws in place of hidden markers, for drawing
/// them outside the text too (the iPhone's task and page lists, `BitLook`).
nonisolated public enum ListMarks {
    public static func drawBullet(center: CGPoint, size: CGFloat, color: CGColor, in context: CGContext) {
        let r = EditorMetrics.bulletRadius(size: size)
        context.setFillColor(color)
        context.fillEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
    }

    /// A task's checkbox in `box`: rounded, a hairline in `color` (the
    /// tertiary color), or filled with `color` (the accent) and checked.
    public static func drawTaskBox(_ box: CGRect, checked: Bool, color: CGColor, in context: CGContext) {
        let side = box.width
        if checked {
            context.setFillColor(color)
            context.addPath(CGPath(roundedRect: box, cornerWidth: side * 0.3, cornerHeight: side * 0.3, transform: nil))
            context.fillPath()
            let check = CGMutablePath()
            check.move(to: CGPoint(x: box.minX + side * 0.27, y: box.midY + side * 0.02))
            check.addLine(to: CGPoint(x: box.minX + side * 0.44, y: box.minY + side * 0.70))
            check.addLine(to: CGPoint(x: box.minX + side * 0.75, y: box.minY + side * 0.31))
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.setLineWidth(max(1.6, side * 0.13))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(check)
            context.strokePath()
        } else {
            // 1.5 pt reads as a control's edge, not a hairline.
            context.setStrokeColor(color)
            context.setLineWidth(1.5)
            context.addPath(CGPath(roundedRect: box.insetBy(dx: 0.75, dy: 0.75),
                                   cornerWidth: side * 0.28, cornerHeight: side * 0.28, transform: nil))
            context.strokePath()
        }
    }
}
