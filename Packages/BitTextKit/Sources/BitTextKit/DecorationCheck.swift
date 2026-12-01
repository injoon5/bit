import Foundation
import CoreText
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What `BitTextView.checkDecorations` found.
@_spi(Checks) public struct DecorationReport: Sendable {
    /// How many decorations were measured, and how many of each kind.
    public var measured = 0
    public var kinds: [String: Int] = [:]
    /// One line per decoration that touches a glyph beside it, or is cut by its fragment's edge.
    public var failures: [String] = []
}

/// A check for everything the editor draws behind or over its text: date and code chips, a
/// date in words, bullets and checkboxes, the quote bar, a hanging heading marker, an inline
/// formula. Each is measured against the ink of the glyph before it and after it on its line,
/// and against the edge of its fragment's drawing surface. Nothing may touch a neighbour, and
/// nothing may be cut. A pill (a chip, a date, a highlight) must also have the same room left and
/// right of its text, measured from the ink of its first and last glyph, within half a point.
/// And the marks of one kind in a paragraph (its highlights; its pills) stand at one height:
/// the same top and the same bottom from their line's baseline, within half a point, whatever
/// run each starts on (bold, italic, code, a link, a collapsed marker) and on whichever line of
/// a wrapped paragraph it is.
///
/// The rects are the ones the fragments really draw: each fragment is drawn into a scratch
/// context while `BitLayoutFragment.recorder` listens. With `revealing`, every line is also
/// measured with the caret on each of its markers in turn (the states where source shows).
extension BitTextView {
    @_spi(Checks) public func checkDecorations(revealing: Bool = true) -> DecorationReport {
        var report = DecorationReport()
        guard let tlm = textLayoutManager, let content = tlm.textContentManager else { return report }
        let scratch = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let scratch else { return report }

        func location(_ offset: Int) -> NSTextLocation? { content.location(content.documentRange.location, offsetBy: offset) }
        func fragment(at offset: Int) -> BitLayoutFragment? {
            guard let start = location(offset) else { return nil }
            var found: BitLayoutFragment?
            tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { f in
                found = f as? BitLayoutFragment
                return false
            }
            return found
        }

        func measure(_ fragment: BitLayoutFragment, state: String) {
            guard let text = (fragment.textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return }
            var drawn: [BitLayoutFragment.Drawn] = []
            BitLayoutFragment.recorder = { drawn.append($0) }
            fragment.draw(at: .zero, in: scratch)
            BitLayoutFragment.recorder = nil
            let surface = fragment.renderingSurfaceBounds.insetBy(dx: -0.5, dy: -0.5)
            let quote = String(text.string.prefix(28)).replacingOccurrences(of: "\n", with: "")
            // The first mark of each family in the paragraph: the rest must stand as it does.
            var heights: [String: (top: CGFloat, bottom: CGFloat, kind: String)] = [:]
            for d in drawn {
                report.measured += 1
                report.kinds[d.kind, default: 0] += 1
                let where_ = "\(d.kind) in “\(quote)”\(state)"
                if !surface.contains(d.rect) {
                    report.failures.append("\(where_): cut by its fragment's surface (\(Self.show(d.rect)) outside \(Self.show(surface)))")
                }
                // A pill's text has the same room on both sides, measured from its ink.
                if let ink = d.ink {
                    let left = ink.minX - d.rect.minX, right = d.rect.maxX - ink.maxX
                    if abs(left - right) > Self.tolerance {
                        report.failures.append("\(where_): \(Self.pt(left)) pt of room left of its text, \(Self.pt(right)) pt right")
                    }
                }
                guard let line = fragment.textLineFragments.first(where: { NSLocationInRange(d.range.location, $0.characterRange) })
                        ?? fragment.textLineFragments.first else { continue }
                let lineRange = line.characterRange
                // Its top and bottom from its line's baseline, against the first of its family.
                if let family = d.kind == "highlight" ? "highlight" : d.kind.contains("chip") ? "pill" : nil {
                    let baseline = line.typographicBounds.minY + line.glyphOrigin.y
                    let top = d.rect.minY - baseline, bottom = d.rect.maxY - baseline
                    if let first = heights[family] {
                        if abs(top - first.top) > Self.tolerance || abs(bottom - first.bottom) > Self.tolerance {
                            report.failures.append("\(where_): its top is \(Self.pt(top - first.top)) pt and its bottom \(Self.pt(bottom - first.bottom)) pt off the \(first.kind) before it in the paragraph")
                        }
                    } else {
                        heights[family] = (top, bottom, d.kind)
                    }
                }
                // The glyph before it on its line, and the one after.
                var before = d.range.location - 1
                while before >= lineRange.location, !Self.isInk(text, before) { before -= 1 }
                var after = NSMaxRange(d.range)
                while after < NSMaxRange(lineRange), !Self.isInk(text, after) { after += 1 }
                if before >= lineRange.location, let ink = Self.ink(text, before, in: line) {
                    let over = ink.maxX - d.rect.minX
                    if over > Self.tolerance, d.rect.maxX > ink.minX {
                        report.failures.append("\(where_): \(Self.pt(over)) pt over “\(Self.character(text, before))” before it")
                    }
                }
                if after < NSMaxRange(lineRange), let ink = Self.ink(text, after, in: line) {
                    let over = d.rect.maxX - ink.minX
                    if over > Self.tolerance, d.rect.minX < ink.maxX {
                        report.failures.append("\(where_): \(Self.pt(over)) pt over “\(Self.character(text, after))” after it")
                    }
                }
            }
        }

        // 1. As the page reads: no caret, every marker hidden.
        engine.flush(selection: nil)
        tlm.ensureLayout(for: tlm.documentRange)
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { f in
            if let f = f as? BitLayoutFragment { measure(f, state: "") }
            return true
        }
        // 2. With the caret on each marker in turn: its source shows.
        if revealing {
            let lines = engine.document.lines
            for line in lines {
                var carets = Set<Int>()
                for marker in line.style.markers where marker.revealRange != nil { carets.insert(min(line.length, marker.range.upperBound)) }
                for caret in carets.sorted() {
                    engine.flush(selection: NSRange(location: line.start + caret, length: 0))
                    if let f = fragment(at: line.start) { measure(f, state: ", caret at \(caret)") }
                }
            }
            engine.flush(selection: nil)
        }

        // 3. The views over the text (tables, embeds, the properties grid) keep to the room their
        // lines reserve: none reaches into a line of text above or below it.
        tlm.ensureLayout(for: tlm.documentRange)
        var textFrames: [(CGRect, String)] = []
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { f in
            guard let text = (f.textElement as? NSTextParagraph)?.attributedString, text.length > 0,
                  text.attribute(.bitTable, at: 0, effectiveRange: nil) == nil else { return true }
            for line in f.textLineFragments where line.typographicBounds.width > 1 {
                let frame = line.typographicBounds.offsetBy(dx: f.layoutFragmentFrame.minX, dy: f.layoutFragmentFrame.minY)
                // The line's own glyph box, without the leading above and below it.
                textFrames.append((frame.insetBy(dx: 0, dy: min(4, frame.height * 0.2)), String(text.string.prefix(28)).replacingOccurrences(of: "\n", with: "")))
            }
            return true
        }
        let origin = textOrigin
        // bit's own views only (the app's and this package's), not the text view's private ones.
        for view in subviews where !view.isHidden && !String(describing: type(of: view)).hasPrefix("_")
            && [Bundle.main, Bundle(for: BitTextView.self)].contains(Bundle(for: type(of: view))) {
            let frame = view.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            guard frame.height > 1, frame.width > 1 else { continue }
            report.measured += 1
            let kind = "view (\(String(describing: type(of: view))))"
            report.kinds[kind, default: 0] += 1
            for (textFrame, quote) in textFrames where textFrame.intersects(frame.insetBy(dx: 0, dy: 0.5)) && textFrame.intersection(frame).height > 0.5 {
                report.failures.append("\(kind): \(Self.pt(textFrame.intersection(frame).height)) pt over the line “\(quote)”")
            }
        }
        return report
    }

    /// Half a point: one device pixel at 2x. (A heavy italic or a `y` can lean that far out of its own advance.)
    private static let tolerance: CGFloat = 0.5

    /// Whether the character at `i` puts ink on the line: not a space, not collapsed, not clear.
    private static func isInk(_ text: NSAttributedString, _ i: Int) -> Bool {
        let c = (text.string as NSString).character(at: i)
        if c == 0x20 || c == 0x09 || c == 0x0A || c == 0xA0 { return false }
        if let font = text.attribute(.font, at: i, effectiveRange: nil) as? PlatformFont, font.pointSize < 1 { return false }
        guard let color = text.attribute(.foregroundColor, at: i, effectiveRange: nil) as? PlatformColor else { return true }
        #if os(macOS)
        return (color.usingColorSpace(.deviceRGB)?.alphaComponent ?? 1) > 0.01
        #else
        var alpha: CGFloat = 1
        color.getWhite(nil, alpha: &alpha)
        return alpha > 0.01
        #endif
    }

    /// The ink of the character at `i` along its line: where its glyph's outline starts and ends.
    private static func ink(_ text: NSAttributedString, _ i: Int, in line: NSTextLineFragment) -> (minX: CGFloat, maxX: CGFloat)? {
        let range = (text.string as NSString).rangeOfComposedCharacterSequence(at: i)
        let ct = CTLineCreateWithAttributedString(text.attributedSubstring(from: range))
        let bounds = CTLineGetBoundsWithOptions(ct, .useGlyphPathBounds)
        guard !bounds.isNull, bounds.width > 0 else { return nil }
        let x = line.typographicBounds.minX + BitLayoutFragment.glyphX(line, range.location, in: text)
        return (x + bounds.minX, x + bounds.maxX)
    }

    private static func character(_ text: NSAttributedString, _ i: Int) -> String {
        (text.string as NSString).substring(with: (text.string as NSString).rangeOfComposedCharacterSequence(at: i))
    }

    private static func pt(_ v: CGFloat) -> String { String(format: "%.1f", v) }
    private static func show(_ r: CGRect) -> String { String(format: "%.1f, %.1f, %.1f × %.1f", r.minX, r.minY, r.width, r.height) }
}
