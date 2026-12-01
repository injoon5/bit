import Foundation
import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// SF Symbols as images the layout fragment can draw into its context: a web link's arrow, a
/// callout's sign. Rendered once per name, size, weight and scale (black on clear; the fragment
/// tints it), and kept.
nonisolated enum SymbolImages {
    struct Image: @unchecked Sendable {
        let image: CGImage
        /// In points.
        let size: CGSize
    }

    private struct Key: Hashable { let name: String; let pointSize: CGFloat; let bold: Bool; let scale: CGFloat }
    nonisolated(unsafe) private static var cache: [Key: Image] = [:]
    nonisolated(unsafe) private static var sizes: [Key: CGSize] = [:]
    private static let lock = NSLock()

    /// The symbol's size in points (what the styler reserves).
    static func size(_ name: String, pointSize: CGFloat, bold: Bool) -> CGSize {
        let key = Key(name: name, pointSize: pointSize, bold: bold, scale: 0)
        return lock.withLock {
            if let s = sizes[key] { return s }
            let s = symbol(name, pointSize: pointSize, bold: bold)?.size ?? CGSize(width: pointSize, height: pointSize)
            let rounded = CGSize(width: ceil(s.width), height: ceil(s.height))
            sizes[key] = rounded
            return rounded
        }
    }

    static func image(_ name: String, pointSize: CGFloat, bold: Bool, scale: CGFloat) -> Image? {
        let key = Key(name: name, pointSize: pointSize, bold: bold, scale: scale)
        return lock.withLock {
            if let image = cache[key] { return image }
            guard let made = render(name, pointSize: pointSize, bold: bold, scale: scale) else { return nil }
            cache[key] = made
            return made
        }
    }

    #if os(macOS)
    private static func symbol(_ name: String, pointSize: CGFloat, bold: Bool) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: bold ? .bold : .semibold))
    }

    private static func render(_ name: String, pointSize: CGFloat, bold: Bool, scale: CGFloat) -> Image? {
        guard let symbol = symbol(name, pointSize: pointSize, bold: bold) else { return nil }
        let size = CGSize(width: ceil(symbol.size.width), height: ceil(symbol.size.height))
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        symbol.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { Image(image: $0, size: size) }
    }
    #else
    private static func symbol(_ name: String, pointSize: CGFloat, bold: Bool) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: bold ? .bold : .semibold))
    }

    private static func render(_ name: String, pointSize: CGFloat, bold: Bool, scale: CGFloat) -> Image? {
        guard let symbol = symbol(name, pointSize: pointSize, bold: bold)?.withTintColor(.black, renderingMode: .alwaysOriginal) else { return nil }
        let size = CGSize(width: ceil(symbol.size.width), height: ceil(symbol.size.height))
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // UIKit draws with y down: flip, so the bitmap is upright like the Mac's.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        symbol.draw(in: CGRect(origin: .zero, size: size))
        UIGraphicsPopContext()
        return context.makeImage().map { Image(image: $0, size: size) }
    }
    #endif
}
