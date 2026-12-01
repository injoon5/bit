import Foundation
import CoreGraphics
import CoreText
import CoreImage

/// A gallery card's tile for a page with no image: the page itself in small. Its title, then
/// its first lines, set as text on paper and fading out at the bottom edge, so a shelf of
/// notes reads as a shelf of pages (before, three gray lines at the top of an empty box).
/// One drawing for the Mac's layer and the iPhone's view.
nonisolated public enum PageTile {
    public struct Colors {
        public var paper: CGColor
        public var title: CGColor
        public var text: CGColor
        public init(paper: CGColor, title: CGColor, text: CGColor) {
            self.paper = paper
            self.title = title
            self.text = text
        }
    }

    /// Draws into `rect`. `yDown`: the context's y axis points down (UIKit); false for AppKit's layers.
    public static func draw(title: String, preview: String, in rect: CGRect, colors: Colors, scale: CGFloat = 1, yDown: Bool, context: CGContext) {
        context.saveGState()
        context.setFillColor(colors.paper)
        context.fill(rect)
        if yDown {
            context.translateBy(x: 0, y: rect.minY + rect.maxY)
            context.scaleBy(x: 1, y: -1)
        }
        // From here y points up: Core Text's own way.
        let text = NSMutableAttributedString()
        let titleStyle = paragraph(lineHeight: (14 * scale).rounded(), after: 4 * scale)
        text.append(NSAttributedString(string: title + (preview.isEmpty ? "" : "\n"), attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.emphasizedSystem, (11 * scale).rounded(), nil) as Any,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): colors.title,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): titleStyle,
        ]))
        if !preview.isEmpty {
            text.append(NSAttributedString(string: preview, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.system, (10 * scale).rounded(), nil) as Any,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): colors.text,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph(lineHeight: (14 * scale).rounded(), after: 2 * scale),
            ]))
        }
        let inset = rect.insetBy(dx: 12 * scale, dy: 0).divided(atDistance: 11 * scale, from: .maxYEdge).remainder
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: inset, transform: nil), nil)
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        // The text runs out under the paper at the bottom.
        let fade = min(30 * scale, rect.height / 3)
        if let gradient = CGGradient(colorsSpace: nil, colors: [colors.paper, colors.paper.copy(alpha: 0) ?? colors.paper] as CFArray, locations: [0.15, 1]) {
            context.clip(to: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: fade))
            context.drawLinearGradient(gradient, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.minY + fade), options: [])
        }
        context.restoreGState()
    }

    private static func paragraph(lineHeight: CGFloat, after: CGFloat) -> CTParagraphStyle {
        var minimum = lineHeight, maximum = lineHeight, spacing = after
        var mode = CTLineBreakMode.byWordWrapping
        return withUnsafePointer(to: &minimum) { minP in
            withUnsafePointer(to: &maximum) { maxP in
                withUnsafePointer(to: &spacing) { spaceP in
                    withUnsafePointer(to: &mode) { modeP in
                        let settings = [
                            CTParagraphStyleSetting(spec: .minimumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: minP),
                            CTParagraphStyleSetting(spec: .maximumLineHeight, valueSize: MemoryLayout<CGFloat>.size, value: maxP),
                            CTParagraphStyleSetting(spec: .paragraphSpacing, valueSize: MemoryLayout<CGFloat>.size, value: spaceP),
                            CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: modeP),
                        ]
                        return CTParagraphStyleCreate(settings, settings.count)
                    }
                }
            }
        }
    }
}

/// The color a photo is on the whole, for the soft shadow its card casts (a card with a red
/// photo glows a little red underneath, as a print held over a table would). Core Image's
/// area average, once per image, off the main thread, and kept.
nonisolated public enum ImageTone {
    nonisolated(unsafe) private static var cache: [String: CGColor] = [:]
    private static let lock = NSLock()
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private static let queue = DispatchQueue(label: "dev.ij5.bit.image-tone", qos: .utility)

    public static func cached(_ key: String) -> CGColor? { lock.withLock { cache[key] } }

    /// The tone of `image` (kept under `key`), handed over on the main queue.
    public static func tone(of image: CGImage, key: String, _ done: @escaping @MainActor @Sendable (CGColor) -> Void) {
        if let known = cached(key) {
            nonisolated(unsafe) let known = known
            return DispatchQueue.main.async { MainActor.assumeIsolated { done(known) } }
        }
        nonisolated(unsafe) let image = image
        queue.async {
            let input = CIImage(cgImage: image)
            guard let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: input, kCIInputExtentKey: CIVector(cgRect: input.extent)]),
                  let output = filter.outputImage else { return }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            nonisolated(unsafe) let color = CGColor(srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
            lock.withLock { cache[key] = color }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(color) } }
        }
    }
}
