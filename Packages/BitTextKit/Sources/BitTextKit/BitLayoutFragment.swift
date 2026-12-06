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
    nonisolated(unsafe) var showsSpelling = false { didSet { if showsSpelling != oldValue { drawStateChanged?() } } }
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
    nonisolated(unsafe) var activeLink: ActiveLink? { didSet { if activeLink != oldValue { drawStateChanged?() } } }
    /// Revealed markers fading in (absolute ranges) and how far: the inline ones fade through a
    /// rendering attribute, a heading's hanging marker here, at draw time. Set by the engine,
    /// which has their lines drawn again.
    struct MarkerFadeState {
        var ranges: [NSRange]
        var fraction: CGFloat
    }
    nonisolated(unsafe) var markerFade: MarkerFadeState? { didSet { if markerFade != nil || oldValue != nil { drawStateChanged?() } } }
    /// The selection, when it is more than a caret: a block it covers (an image, a formula, a
    /// table, an embed) tints itself, because its own text is 0.01 pt wide and the selection's
    /// highlight has no width on it. Set by the engine, which has those blocks drawn again.
    nonisolated(unsafe) var selection: NSRange? { didSet { if selection != oldValue { drawStateChanged?() } } }
    /// Called on every change of the draw state above, which fragments read in `draw` and which
    /// makes no new fragments: the iPhone lets go of the drawings it keeps (`FragmentSurfaces`).
    /// Set on the main actor; the state is set there too.
    nonisolated(unsafe) var drawStateChanged: (() -> Void)?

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
        /// For a pill drawn whole on one line: where the ink of its text starts and ends (the
        /// check compares the room on its two sides).
        var ink: (minX: CGFloat, maxX: CGFloat)?
    }
    /// Set by the check while it draws a fragment into a scratch context; nil otherwise.
    nonisolated(unsafe) static var recorder: ((Drawn) -> Void)?
    /// The range and ink are worked out only while the check records (`markerLength` walks the line).
    private func record(_ kind: String, _ rect: CGRect, _ range: @autoclosure () -> NSRange, at point: CGPoint,
                        ink: @autoclosure () -> (CGFloat, CGFloat)? = nil) {
        guard let recorder = Self.recorder else { return }
        recorder(Drawn(kind: kind, rect: rect.offsetBy(dx: -point.x, dy: -point.y), range: range(),
                       ink: ink().map { ($0.0 - point.x, $0.1 - point.x) }))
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
            drawBlockSelection(text, at: point, in: context)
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
            // The same reach past the ink at both ends, and never into a neighbour: as far as
            // the closer of the two glyphs beside it allows, `highlight.bleed` at most.
            var bleed = highlight.bleed
            if bleed > 0, EditorMetrics.pillsFollowInk {
                bleed = max(0, min(bleed, inkRoom(before: range, in: text), inkRoom(after: range, in: text)))
            }
            for line in textLineFragments {
                let lineRange = line.characterRange
                let a = max(range.location, lineRange.location)
                let b = min(NSMaxRange(range), NSMaxRange(lineRange))
                guard a < b else { continue }
                let starts = a == range.location, ends = b == NSMaxRange(range)
                var x0 = Self.glyphX(line, a, in: text) - (starts ? bleed : 0)
                var x1 = Self.glyphX(line, b, in: text) + (ends ? bleed : 0)
                let extent = Self.inkExtent(line, NSRange(location: a, length: b - a), in: text)
                if EditorMetrics.pillsFollowInk, let ink = extent {
                    // Where it wraps, a line's stroke ends with its last word and starts at the column's edge.
                    x0 = starts ? ink.minX - bleed : max(0, ink.minX - bleed)
                    x1 = ink.maxX + bleed
                }
                if !starts { x0 = max(0, x0) }
                guard x1 - x0 > 1 else { continue }
                let (y0, y1, size) = band(.highlight, text, range, line, at: point)
                let rect = CGRect(x: point.x + line.typographicBounds.minX + x0, y: y0, width: x1 - x0, height: y1 - y0)
                record("highlight", rect, NSRange(location: a, length: b - a), at: point,
                       ink: starts && ends && bleed > 0 ? extent.map { (point.x + line.typographicBounds.minX + $0.minX, point.x + line.typographicBounds.minX + $0.maxX) } : nil)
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

    // MARK: - A selection over a block

    /// The selection's color over a block it covers: the images of a run, a display formula,
    /// the room a table or an embed takes.
    private func drawBlockSelection(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        guard let selection = layoutDelegate?.selection, text.length > 0 else { return }
        let attachments = text.attribute(.bitAttachments, at: 0, effectiveRange: nil) as? AttachmentDrawing
        let math = text.attribute(.bitMathBlock, at: 0, effectiveRange: nil) != nil
        let overlay = (text.attribute(.bitTable, at: 0, effectiveRange: nil) as? String) == "t"
        guard attachments != nil || math || overlay, let tlm = textLayoutManager, let start = textElement?.elementRange?.location else { return }
        // Covered: the selection holds this line from its first character to its last (its line end aside).
        let offset = tlm.offset(from: tlm.documentRange.location, to: start)
        let end = offset + text.length - (text.string.hasSuffix("\n") ? 1 : 0)
        guard selection.location <= offset, NSMaxRange(selection) >= end else { return }
        let frame = layoutFragmentFrame
        let style = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #if os(macOS)
        let color = resolve(.selectedTextBackgroundColor).copy(alpha: 0.5) ?? resolve(.bitFill)
        #else
        let color = resolve(.bitAccent).copy(alpha: 0.22) ?? resolve(.bitFill)
        #endif
        context.setFillColor(color)
        if let attachments {
            for r in attachments.rects {
                context.addPath(CGPath(roundedRect: r.offsetBy(dx: point.x - frame.minX, dy: point.y), cornerWidth: 6, cornerHeight: 6, transform: nil))
            }
        } else {
            let rect = CGRect(x: point.x - frame.minX, y: point.y, width: containerWidth, height: frame.height - (style?.paragraphSpacing ?? 0))
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 6, cornerHeight: 6, transform: nil))
        }
        context.fillPath()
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
        context.setFillColor(resolve(.bitAccent).copy(alpha: isDark ? 0.26 : 0.16) ?? resolve(.bitFill))
        for line in textLineFragments {
            let lineRange = line.characterRange
            let a = max(range.location, lineRange.location), b = min(NSMaxRange(range), NSMaxRange(lineRange))
            guard a < b else { continue }
            let x0 = max(0, Self.glyphX(line, a, in: text) - 3), x1 = Self.glyphX(line, b, in: text) + 1.5
            let (top, bottom, _) = band(.press, text, range, line, at: point)
            let rect = CGRect(x: point.x + line.typographicBounds.minX + x0, y: top, width: x1 - x0, height: bottom - top)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil))
        }
        context.fillPath()
    }

    // MARK: - Symbols in the line

    /// A web link's arrow after its text: an SF Symbol in the room the styler reserved, in the
    /// accent, centered on the middle of the text's cap height.
    private func drawSymbols(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let scale = max(1, context.ctm.a.magnitude.rounded(.up))
        text.enumerateAttribute(.bitLinkArrow, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let symbol = value as? SymbolDrawing,
                  let image = SymbolImages.image(symbol.name, pointSize: symbol.pointSize, bold: symbol.bold, scale: scale),
                  let line = textLineFragments.first(where: { NSLocationInRange(range.location, $0.characterRange) }) else { return }
            // At the end of the room after its character.
            let anchor = NSMaxRange(range)
            let offset = text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0
            let baseline = point.y + line.typographicBounds.minY + line.glyphOrigin.y - offset
            var x = point.x + line.typographicBounds.minX + Self.glyphX(line, anchor, in: text) - image.size.width - EditorMetrics.linkArrowTail
            var middle = baseline - symbol.textSize * 0.37
            // Under the pointer the arrow leans the way it points: a point up and out (the room after it holds it).
            if let active = self.activeLink(in: text), !active.pressed, NSLocationInRange(range.location, active.range) {
                x += 1
                middle -= 1
            }
            let rect = CGRect(x: x, y: middle - image.size.height / 2, width: image.size.width, height: image.size.height)
            record("link arrow", rect, NSRange(location: anchor, length: 0), at: point)
            context.saveGState()
            // The context is flipped (y down); the bitmap is upright.
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            let local = CGRect(origin: .zero, size: rect.size)
            context.beginTransparencyLayer(in: local, auxiliaryInfo: nil)
            context.draw(image.image, in: local)
            context.setBlendMode(.sourceIn)
            context.setFillColor(resolve(.bitAccent))
            context.fill(local)
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    // MARK: - One height for the marks on a line

    private enum Band { case highlight, pill, press }

    /// The top and bottom of a mark behind the text of `line`: a highlight's stroke, a pill, the
    /// tint under a pressed link. They come from the line (its baseline, and the size of the
    /// paragraph's own type: `LineDrawing`, on every character), not from the run the mark
    /// starts on. Before, a highlight that began with bold took its baseline from the collapsed
    /// `**` (which has none) and stood lower than the highlight beside it, and a date's pill
    /// and a code pill on one line had different tops. `size`: the type size the band is for.
    private func band(_ band: Band, _ text: NSAttributedString, _ range: NSRange, _ line: NSTextLineFragment, at point: CGPoint,
                      font: PlatformFont? = nil) -> (top: CGFloat, bottom: CGFloat, size: CGFloat) {
        let origin = point.y + line.typographicBounds.minY + line.glyphOrigin.y
        if EditorMetrics.marksFollowLine, let box = text.attribute(.bitLine, at: range.location, effectiveRange: nil) as? LineDrawing {
            let baseline = origin - box.baselineOffset
            switch band {
            case .highlight: return (baseline - box.size * 0.80, baseline + box.size * 0.24, box.size)
            case .pill: return (baseline - EditorMetrics.pillRise(size: box.size), baseline + EditorMetrics.pillDrop(size: box.size), box.size)
            case .press: return (baseline - box.size * 0.95, baseline + box.size * 0.29, box.size)
            }
        }
        // As it was (`-BitShow overlaps:before`): from the run the mark starts on.
        let baseline = origin - (text.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? CGFloat ?? 0)
        if band == .pill {
            let font = font ?? text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont
            return (baseline - (font?.ascender ?? 12) - 1, baseline - (font?.descender ?? -3) + 1, font?.pointSize ?? 16)
        }
        var size: CGFloat = 0
        text.enumerateAttribute(.font, in: range) { font, _, _ in size = max(size, (font as? PlatformFont)?.pointSize ?? 0) }
        if size < 1 { size = 16 }
        return band == .highlight ? (baseline - size * 0.80, baseline + size * 0.24, size) : (baseline - size * 0.95, baseline + size * 0.29, size)
    }

    /// How far a mark over `range` can reach to the left of its ink before it comes within half
    /// a point of the glyph before it on its line (no glyph there: as far as it likes).
    private func inkRoom(before range: NSRange, in text: NSAttributedString) -> CGFloat {
        guard let line = textLineFragments.first(where: { NSLocationInRange(range.location, $0.characterRange) }),
              let own = Self.inkExtent(line, range, in: text) else { return .greatestFiniteMagnitude }
        var i = range.location - 1
        while i >= line.characterRange.location, !Self.drawsInk(text, i) { i -= 1 }
        guard i >= line.characterRange.location,
              let other = Self.inkExtent(line, NSRange(location: i, length: 1), in: text) else { return .greatestFiniteMagnitude }
        return own.minX - other.maxX - 0.5
    }

    /// The same to the right of its ink, against the glyph after it.
    private func inkRoom(after range: NSRange, in text: NSAttributedString) -> CGFloat {
        let last = max(range.location, NSMaxRange(range) - 1)
        guard let line = textLineFragments.first(where: { NSLocationInRange(last, $0.characterRange) }),
              let own = Self.inkExtent(line, range, in: text) else { return .greatestFiniteMagnitude }
        var i = NSMaxRange(range)
        let end = min(NSMaxRange(line.characterRange), text.length)
        while i < end, !Self.drawsInk(text, i) { i += 1 }
        guard i < end, let other = Self.inkExtent(line, NSRange(location: i, length: 1), in: text) else { return .greatestFiniteMagnitude }
        return other.minX - own.maxX - 0.5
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

    /// Where the ink of the characters of `range` that are on `line` starts and ends: the outline
    /// of the first and of the last glyph that draws anything, not their advances. A pill is
    /// padded from here, so the room left and right of its text is the same to the eye: by
    /// advances, an `@` (a wide side bearing) stood further from its pill's edge than a `4` did.
    static func inkExtent(_ line: NSTextLineFragment, _ range: NSRange, in text: NSAttributedString) -> (minX: CGFloat, maxX: CGFloat)? {
        let lineRange = line.characterRange
        var a = max(range.location, lineRange.location), b = min(NSMaxRange(range), NSMaxRange(lineRange), text.length) - 1
        while a <= b, !drawsInk(text, a) { a += 1 }
        while b >= a, !drawsInk(text, b) { b -= 1 }
        guard a <= b else { return nil }
        let string = text.string as NSString
        let first = string.rangeOfComposedCharacterSequence(at: a), last = string.rangeOfComposedCharacterSequence(at: b)
        guard let left = glyphInk(text, first), let right = glyphInk(text, last) else { return nil }
        return (glyphX(line, first.location, in: text) + left.minX, glyphX(line, last.location, in: text) + right.maxX)
    }

    private static func drawsInk(_ text: NSAttributedString, _ i: Int) -> Bool {
        let c = (text.string as NSString).character(at: i)
        if c == 0x20 || c == 0x09 || c == 0x0A || c == 0xA0 { return false }
        return ((text.attribute(.font, at: i, effectiveRange: nil) as? PlatformFont)?.pointSize ?? 16) >= 1
    }

    /// A glyph's outline along its line, from its origin. Kept by font and character: the same
    /// few glyphs end every chip on a page, and a fragment asks at every draw.
    private static func glyphInk(_ text: NSAttributedString, _ range: NSRange) -> (minX: CGFloat, maxX: CGFloat)? {
        guard let font = text.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont else { return nil }
        let key = InkKey(font: ObjectIdentifier(font), size: font.pointSize, character: (text.string as NSString).substring(with: range))
        if let known = inkLock.withLock({ inkCache[key] }) { return known }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: key.character, attributes: [.font: font]))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !bounds.isNull, bounds.width > 0 else { return nil }
        inkLock.withLock {
            if inkCache.count > 4000 { inkCache.removeAll(keepingCapacity: true) }
            inkCache[key] = (bounds.minX, bounds.maxX)
        }
        return (bounds.minX, bounds.maxX)
    }
    private struct InkKey: Hashable { let font: ObjectIdentifier; let size: CGFloat; let character: String }
    nonisolated(unsafe) private static var inkCache: [InkKey: (minX: CGFloat, maxX: CGFloat)] = [:]
    private static let inkLock = NSLock()

    private func drawChips(_ text: NSAttributedString, at point: CGPoint, in context: CGContext) {
        let pad = EditorMetrics.chipPad
        text.enumerateAttribute(.bitChip, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let kind = (value as? String).flatMap(ChipKind.init(rawValue:)) else { return }
            for line in textLineFragments {
                let lineRange = line.characterRange
                let a = max(range.location, lineRange.location)
                let b = min(NSMaxRange(range), NSMaxRange(lineRange))
                guard a < b else { continue }
                // The styler reserved `pad` before the chip's first glyph and after its last, so the fill
                // has its own room and touches no neighbour: a kern on the hidden markers around it, or
                // (its markers showing, part of it) on the character before it and on its own last one.
                // A chip that wraps is cut flush where the line breaks.
                let starts = a == range.location, ends = b == NSMaxRange(range)
                let roomLeft = Self.glyphX(line, a, in: text) - (starts ? pad : 0)
                let roomRight = Self.glyphX(line, b, in: text) + (ends && !kind.isSource ? pad : 0)
                var x0 = roomLeft, x1 = roomRight
                // Inside that room the fill is measured from the ink: `pad` from the outline of the
                // first glyph and `pad` from the outline of the last. (At the end of a paragraph the
                // room after the chip isn't laid out at all: nothing follows it to push.)
                let ink = Self.inkExtent(line, NSRange(location: a, length: b - a), in: text)
                if EditorMetrics.pillsFollowInk, let ink {
                    let endsParagraph = b >= text.length || (text.string as NSString).character(at: b) == 0x0A
                    // (A chip that starts a wrapped line has its room on the line before: its padding
                    // hangs in the margin, and its text stays on the column's edge.)
                    if starts { x0 = a == lineRange.location ? ink.minX - pad : max(roomLeft, ink.minX - pad) }
                    if ends { x1 = endsParagraph ? ink.maxX + pad : min(roomRight, ink.maxX + pad) }
                }
                if !starts { x0 = max(0, x0) }
                let (top, bottom, _) = band(.pill, text, range, line, at: point)
                let rect = CGRect(x: point.x + line.typographicBounds.minX + x0, y: top, width: x1 - x0, height: bottom - top)
                guard rect.width > 0 else { continue }
                record("chip (\(kind.rawValue))", rect, NSRange(location: a, length: b - a), at: point,
                       ink: starts && ends ? ink.map { (point.x + line.typographicBounds.minX + $0.minX, point.x + line.typographicBounds.minX + $0.maxX) } : nil)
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
                let (top, bottom, _) = band(.pill, text, range, line, at: point, font: font)
                let rect = CGRect(x: x, y: top, width: chip.width + 2 * pad, height: bottom - top)
                let ink: PlatformColor = switch chip.tone {
                case .accent: .bitAccent
                case .overdue: .systemRed
                case .done: .bitSecondary
                }
                let label = CTLineCreateWithAttributedString(NSAttributedString(string: chip.label, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): resolve(ink),
                ]))
                // The label's ink is centered in the pill, so "Today" (a T with almost no side
                // bearing) and "Friday" have the same room on both sides.
                let outline = CTLineGetBoundsWithOptions(label, .useGlyphPathBounds)
                let centered = EditorMetrics.pillsFollowInk && !outline.isNull && outline.width > 0
                let textX = centered ? rect.minX + (rect.width - outline.width) / 2 - outline.minX : rect.minX + pad
                record("date chip", rect, range, at: point, ink: centered ? (textX + outline.minX, textX + outline.maxX) : (textX + max(0, outline.minX), textX + outline.maxX))
                context.setFillColor(chip.tone == .done ? resolve(.bitFill) : chipFill(ink))
                context.addPath(CGPath(roundedRect: rect, cornerWidth: EditorMetrics.chipRadius, cornerHeight: EditorMetrics.chipRadius, transform: nil))
                context.fillPath()
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = CGPoint(x: textX, y: baseline)
                CTLineDraw(label, context)
                context.restoreGState()
            }
        }
    }

    // MARK: - Math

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
            } else {
                MathImages.requestFromDrawing(math.latex, display: true, size: math.size)
            }
        }
        text.enumerateAttribute(.bitMath, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let math = value as? MathDrawing else { return }
            guard let image = MathImages.cachedImage(math.latex, display: false, size: math.size) else {
                MathImages.requestFromDrawing(math.latex, display: false, size: math.size)
                return
            }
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

    // MARK: - Attachments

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
                    if info.kind == .image {
                        Self.note(src, skeleton: true)
                        Attachments.requestFromDrawing(src, maxPixel: Attachments.pixels(forPoints: max(r.width, r.height)))
                    }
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
        var fill = resolve(color)
        if let fade = layoutDelegate?.markerFade, let tlm = textLayoutManager, let start = textElement?.elementRange?.location {
            let at = tlm.offset(from: tlm.documentRange.location, to: start) + range.location
            if fade.ranges.contains(where: { NSLocationInRange(at, $0) }) {
                fill = fill.copy(alpha: fill.alpha * fade.fraction) ?? fill
            }
        }
        context.setFillColor(fill)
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
