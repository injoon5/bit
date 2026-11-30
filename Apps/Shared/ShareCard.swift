import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

/// A share's link-preview image when its page has none of its own (M7-7,
/// research/brand/brand.md "Open Graph image"): 1200 × 630, paper, the
/// page's title in the system font in ink, the wordmark small in the lower
/// left. Drawn here with Core Graphics (both apps), so the same title gives
/// the same PNG bytes and the same blob.
nonisolated enum ShareCard {
    static let size = CGSize(width: 1200, height: 630)

    static func png(title: String) -> Data? {
        let w = Int(size.width), h = Int(size.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Paper, flat (the gradient is the icon's).
        ctx.setFillColor(CGColor(srgbRed: 0xF8 / 255, green: 0xF7 / 255, blue: 0xF5 / 255, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        let margin: CGFloat = 88
        drawTitle(title, in: CGRect(x: margin, y: 190, width: size.width - 2 * margin, height: size.height - 190 - margin), ctx: ctx)
        drawWordmark(height: 44, origin: CGPoint(x: margin, y: margin), ctx: ctx)
        guard let image = ctx.makeImage() else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    private static let ink = CGColor(srgbRed: 0x1B / 255, green: 0x1B / 255, blue: 0x1F / 255, alpha: 1)
    private static let juhong = CGColor(srgbRed: 245 / 255, green: 59 / 255, blue: 18 / 255, alpha: 1)

    /// The title from the top of `rect` (y up), at most three lines, cut with "…".
    private static func drawTitle(_ title: String, in rect: CGRect, ctx: CGContext) {
        let font = CTFontCreateUIFontForLanguage(.system, 68, nil).map { CTFontCreateCopyWithSymbolicTraits($0, 68, nil, .boldTrait, .boldTrait) ?? $0 }
            ?? CTFontCreateWithName("Helvetica-Bold" as CFString, 68, nil)
        var lineHeight: CGFloat = 80
        let paragraph: CTParagraphStyle = withUnsafePointer(to: &lineHeight) { p in
            var settings = [
                CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: p),
                CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: p),
            ]
            return CTParagraphStyleCreate(&settings, settings.count)
        }
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            NSAttributedString.Key(kCTKernAttributeName as String): -1.2,
        ]
        let text = NSAttributedString(string: title.isEmpty ? "Untitled" : title, attributes: attributes)
        let setter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), CGPath(rect: rect, transform: nil), nil)
        let lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        let shown = min(3, lines.count)
        for k in 0..<shown {
            var line = lines[k]
            if k == shown - 1, lines.count > shown || CTLineGetStringRange(line).location + CTLineGetStringRange(line).length < text.length {
                let rest = text.attributedSubstring(from: NSRange(location: CTLineGetStringRange(line).location, length: text.length - CTLineGetStringRange(line).location))
                let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
                line = CTLineCreateTruncatedLine(CTLineCreateWithAttributedString(rest), Double(rect.width), .end, ellipsis) ?? line
            }
            ctx.textPosition = CGPoint(x: rect.minX + origins[k].x, y: rect.minY + origins[k].y)
            CTLineDraw(line, ctx)
        }
    }

    /// The wordmark (research/brand/wordmark.svg, 872 × 608) at `height`, its lower left at `origin` (y up).
    private static func drawWordmark(height: CGFloat, origin: CGPoint, ctx: CGContext) {
        let s = height / 608
        ctx.saveGState()
        // The SVG's y runs down: flip it into the card's y-up space.
        ctx.translateBy(x: origin.x, y: origin.y + height)
        ctx.scaleBy(x: s, y: -s)
        // The ring: an evenodd ring cut flat where the caret stands.
        let ring = CGMutablePath()
        let a0 = atan2(253.379 - 376, 42 - 200), a1 = atan2(498.621 - 376, 42 - 200)
        ring.addArc(center: CGPoint(x: 200, y: 376), radius: 200, startAngle: a0, endAngle: a1, clockwise: false)
        ring.closeSubpath()
        ring.addEllipse(in: CGRect(x: 84, y: 260, width: 232, height: 232))
        ctx.addPath(ring)
        ctx.setFillColor(ink)
        ctx.fillPath(using: .evenOdd)
        // i: the stem and the tittle.
        ctx.addPath(CGPath(roundedRect: CGRect(x: 484, y: 176, width: 84, height: 400), cornerWidth: 42, cornerHeight: 42, transform: nil))
        ctx.addEllipse(in: CGRect(x: 526 - 48, y: 56 - 48, width: 96, height: 96))
        ctx.fillPath()
        // t: the stem turning into its foot, and the bar.
        ctx.setStrokeColor(ink)
        ctx.setLineCap(.round)
        let t = CGMutablePath()
        t.move(to: CGPoint(x: 714, y: 114))
        t.addLine(to: CGPoint(x: 714, y: 438))
        t.addArc(center: CGPoint(x: 810, y: 438), radius: 96, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
        t.addLine(to: CGPoint(x: 830, y: 534))
        ctx.addPath(t)
        ctx.setLineWidth(84)
        ctx.strokePath()
        ctx.move(to: CGPoint(x: 664, y: 212))
        ctx.addLine(to: CGPoint(x: 796, y: 212))
        ctx.setLineWidth(72)
        ctx.strokePath()
        // The caret, in front, the one coloured thing.
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 84, height: 608), cornerWidth: 42, cornerHeight: 42, transform: nil))
        ctx.setFillColor(juhong)
        ctx.fillPath()
        ctx.restoreGState()
    }
}
