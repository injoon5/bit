import Foundation
import CoreGraphics
import QuartzCore
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Images and files in the text: `![name](blob:<sha>)` lines. The app
/// supplies what a source is (`info`) and its pixels (`load`); this caches
/// decoded thumbnails and tells the editor when one arrives, so the line can
/// take its real height. Drawing happens in `BitLayoutFragment`.
public enum Attachments {

    nonisolated public enum Kind: Sendable, Equatable { case image, pdf, file, missing }

    nonisolated public struct Info: Sendable, Equatable {
        public var kind: Kind
        /// Pixel size for images (from the file header, no decode).
        public var pixels: CGSize?
        public var name: String
        public init(kind: Kind, pixels: CGSize?, name: String) {
            self.kind = kind
            self.pixels = pixels
            self.name = name
        }
    }

    /// Set by the app: what a source is. Cheap (reads the blob table and the
    /// image header); for a blob this device doesn't have, it starts the
    /// download and posts `didLoad` when it lands.
    nonisolated(unsafe) public static var info: (@Sendable (String) -> Info)?
    /// Set by the app: a decoded image no larger than `maxPixel` on its long side. Off the main thread.
    nonisolated(unsafe) public static var load: (@Sendable (String, CGFloat) -> CGImage?)?

    /// Set by the app: the attachment as a file under its own name, with an extension, to drag
    /// it out of the page (to Finder, Files, another app). Nil: not on this device.
    nonisolated(unsafe) public static var file: (@Sendable (String) -> URL?)?

    /// What a drag of the attachment out of the page carries: its file (its data, its type
    /// from the extension, its name). Nil when the app can't give the file.
    nonisolated static func itemProvider(_ src: String) -> NSItemProvider? {
        guard let url = file?(src), let provider = NSItemProvider(contentsOf: url) else { return nil }
        // The name a drop gives the file; the extension follows from the type.
        provider.suggestedName = url.deletingPathExtension().lastPathComponent
        return provider
    }

    public static let didLoad = Notification.Name("bit.attachmentDidLoad")

    nonisolated struct Key: Hashable, Sendable { let src: String; let maxPixel: CGFloat }
    nonisolated(unsafe) private static var images = BoundedCache<Key, CGImage>(limit: 300)
    nonisolated private static let lock = NSLock()
    private static var pending: Set<Key> = []

    /// What a source is, cached: drawing asks for every image on every
    /// redraw, and the app's answer reads the database and the file header
    /// (that made scrolling a photo page stutter on iPhone). A missing blob
    /// isn't cached, so it's seen as soon as its download lands.
    nonisolated public static func describe(_ src: String) -> Info {
        if let hit = lock.withLock({ infos[src] }) { return hit }
        let i = info?(src) ?? Info(kind: .missing, pixels: nil, name: src)
        if i.kind != .missing { lock.withLock { infos[src] = i } }
        return i
    }
    nonisolated(unsafe) private static var infos: [String: Info] = [:]

    /// The image already cropped (aspect fill), scaled to `size` × `scale`
    /// pixels and rounded at the corners, made once per size: a redraw while
    /// scrolling is then a plain copy, not a resample and a clip.
    nonisolated public static func prepared(_ src: String, size: CGSize, scale: CGFloat, radius: CGFloat) -> CGImage? {
        let key = PreparedKey(src: src, w: Int(size.width * scale), h: Int(size.height * scale))
        if let hit = lock.withLock({ preparedCache.get(key) }) { return hit }
        guard key.w > 0, key.h > 0, let image = cachedImage(src, maxPixel: pixels(forPoints: max(size.width, size.height))),
              let ctx = CGContext(data: nil, width: key.w, height: key.h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let w = CGFloat(key.w), h = CGFloat(key.h)
        ctx.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: radius * scale, cornerHeight: radius * scale, transform: nil))
        ctx.clip()
        let iw = CGFloat(image.width), ih = CGFloat(image.height)
        let fill = max(w / iw, h / ih)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: (w - iw * fill) / 2, y: (h - ih * fill) / 2, width: iw * fill, height: ih * fill))
        guard let out = ctx.makeImage() else { return nil }
        lock.withLock { preparedCache.set(key, out) }
        return out
    }
    nonisolated struct PreparedKey: Hashable, Sendable { let src: String; let w: Int; let h: Int }
    nonisolated(unsafe) private static var preparedCache = BoundedCache<PreparedKey, CGImage>(limit: 120)

    /// The decode size for an image drawn `points` long on its long side:
    /// its real pixel size, rounded up to 64 px, so drawing is close to a
    /// plain copy (a gallery cell never decodes a full photo; no resampling
    /// of thousands of pixels on every redraw while scrolling).
    nonisolated public static func pixels(forPoints points: CGFloat) -> CGFloat {
        #if os(macOS)
        let scale: CGFloat = 2
        #else
        let scale: CGFloat = 3
        #endif
        return max(128, ((points * scale) / 64).rounded(.up) * 64)
    }

    /// The cached thumbnail (drawing calls this off the main actor).
    nonisolated public static func cachedImage(_ src: String, maxPixel: CGFloat) -> CGImage? {
        lock.withLock { images.get(Key(src: src, maxPixel: maxPixel)) }
    }

    /// Drawing found no decoded image (never decoded, or evicted since): ask for it, so
    /// the skeleton never stays for good on a page drawn again without being restyled.
    nonisolated static func requestFromDrawing(_ src: String, maxPixel: CGFloat) {
        Task { @MainActor in request(src, maxPixel: maxPixel) }
    }

    /// Tests: forget every decoded image, as eviction under a long session would.
    nonisolated static func evictAllForTesting() {
        lock.withLock { images = BoundedCache(limit: images.limit); preparedCache = BoundedCache(limit: preparedCache.limit) }
    }

    public static func request(_ src: String, maxPixel: CGFloat) {
        let key = Key(src: src, maxPixel: maxPixel)
        guard cachedImage(src, maxPixel: maxPixel) == nil, !pending.contains(key), let load else { return }
        pending.insert(key)
        Task.detached(priority: .userInitiated) {
            let image = load(src, maxPixel)
            await MainActor.run {
                pending.remove(key)
                if let image {
                    lock.withLock { images.set(key, image) }
                    NotificationCenter.default.post(name: didLoad, object: nil, userInfo: ["src": src])
                }
            }
        }
    }
}

// MARK: - Skeletons

extension Attachments {
    /// Images whose skeleton was on screen: when they arrive, they fade in
    /// once over it (0.2 s), never with a shimmer.
    nonisolated(unsafe) private static var skeletonShown: Set<String> = []
    /// When each fade began. The fraction is read off the clock, so a fade
    /// always ends: whoever draws the image 0.2 s later draws it whole, whether
    /// or not the editor that started the fade is still there to step it.
    nonisolated(unsafe) private static var fadeStarts: [String: CFTimeInterval] = [:]
    nonisolated public static let fadeDuration: CFTimeInterval = 0.2

    nonisolated static func noteSkeleton(_ src: String) { _ = lock.withLock { skeletonShown.insert(src) } }

    /// 0…1 while an image fades in over its skeleton (ease-out), 1 otherwise.
    nonisolated public static func fadeFraction(_ src: String) -> CGFloat {
        lock.withLock {
            guard let start = fadeStarts[src] else { return 1 }
            let t = (CACurrentMediaTime() - start) / fadeDuration
            guard t < 1 else { fadeStarts[src] = nil; return 1 }
            let u = CGFloat(max(0, t))
            return 1 - (1 - u) * (1 - u)
        }
    }

    /// An image arrived: true if its skeleton was showing, and its fade starts now.
    nonisolated public static func beginFade(_ src: String) -> Bool {
        lock.withLock {
            guard skeletonShown.remove(src) != nil else { return false }
            fadeStarts[src] = CACurrentMediaTime()
            return true
        }
    }

    /// Whether the image is fading in right now (in any editor that shows it).
    nonisolated public static func isFading(_ src: String) -> Bool { fadeFraction(src) < 1 }

    /// Shows the image whole at once (Reduce Motion).
    nonisolated public static func endFade(_ src: String) { lock.withLock { fadeStarts[src] = nil } }
}

/// A photo that isn't here yet: a quiet static card at the image's final
/// size and shape with the SF Symbol `photo` in the middle. No shimmer, no
/// animation.
nonisolated public enum Skeleton {
    public static func draw(in r: CGRect, radius: CGFloat, fill: CGColor, glyph: CGColor, in context: CGContext) {
        context.saveGState()
        context.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(fill)
        context.fillPath()
        let points = min(28, max(14, min(r.width, r.height) / 6)).rounded()
        let scale = max(1, abs(context.ctm.a))
        guard r.width > points * 2, r.height > points * 1.6, let image = symbol(points: points, color: glyph, scale: scale) else {
            context.restoreGState(); return
        }
        let w = CGFloat(image.width) / scale, h = CGFloat(image.height) / scale
        let g = CGRect(x: (r.midX - w / 2).rounded(), y: (r.midY - h / 2).rounded(), width: w, height: h)
        // Upright in flipped (y-down) contexts too: the editor's and UIKit's.
        if context.ctm.d < 0 {
            context.translateBy(x: 0, y: g.minY + g.maxY)
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(image, in: g)
        context.restoreGState()
    }

    private struct Key: Hashable { let points: CGFloat; let color: [CGFloat]; let scale: CGFloat }
    nonisolated(unsafe) private static var cache: [Key: CGImage] = [:]
    private static let lock = NSLock()

    static func symbol(points: CGFloat, color: CGColor, scale: CGFloat) -> CGImage? {
        let key = Key(points: points, color: color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components ?? [], scale: scale)
        if let hit = lock.withLock({ cache[key] }) { return hit }
        #if os(macOS)
        let config = NSImage.SymbolConfiguration(pointSize: points, weight: .regular)
            .applying(.init(paletteColors: [NSColor(cgColor: color) ?? .tertiaryLabelColor]))
        guard let symbol = NSImage(systemSymbolName: "photo", accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return nil }
        let size = symbol.size
        let pw = Int((size.width * scale).rounded(.up)), ph = Int((size.height * scale).rounded(.up))
        guard pw > 0, ph > 0, let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        symbol.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        let image = ctx.makeImage()
        #else
        let config = UIImage.SymbolConfiguration(pointSize: points, weight: .regular)
        guard let symbol = UIImage(systemName: "photo", withConfiguration: config)?
            .withTintColor(UIColor(cgColor: color), renderingMode: .alwaysOriginal) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: symbol.size, format: format).image { _ in symbol.draw(at: .zero) }.cgImage
        #endif
        if let image { lock.withLock { cache[key] = image } }
        return image
    }
}

/// Where each attachment of a block goes, for drawing and for clicks alike.
/// One image: its own aspect, at most `maxHeight` tall, never wider than its
/// points; several images: rows of up to three, cropped to 4:3; files (PDF):
/// a chip each.
nonisolated public enum AttachmentLayout {
    public static let margin: CGFloat = 8
    public static let gap: CGFloat = 8
    public static let chipHeight: CGFloat = 52

    /// An image's own width in the column: its points at 2x, at least 120, at most the column.
    public static func naturalWidth(_ info: Attachments.Info, column: CGFloat) -> CGFloat {
        let px = info.pixels ?? CGSize(width: 1200, height: 900)
        return min(column, max(120, px.width / 2))
    }

    /// `widths`: a width set on an image line (`![name|320](…)`), by
    /// attachment; it holds for a single image (capped at the column, its
    /// aspect kept, no height cap: the width was chosen). A gallery's cells ignore it.
    public static func layout(_ infos: [Attachments.Info], widths: [CGFloat?] = [], width: CGFloat, maxHeight: CGFloat) -> (rects: [CGRect], height: CGFloat) {
        var rects = [CGRect](repeating: .zero, count: infos.count)
        var y = margin
        // A blob still downloading is most likely a photo: it holds a photo's place (4:3) until it lands.
        let images = infos.indices.filter { infos[$0].kind == .image || infos[$0].kind == .missing }
        if images.count == 1, let i = images.first {
            let px = infos[i].pixels ?? CGSize(width: 1200, height: 900)
            let chosen = i < widths.count ? widths[i] : nil
            var w = chosen.map { min(width, max(48, $0)) } ?? naturalWidth(infos[i], column: width)
            var h = w * px.height / max(1, px.width)
            if chosen == nil, h > maxHeight { w *= maxHeight / h; h = maxHeight }
            rects[i] = CGRect(x: 0, y: y, width: w.rounded(), height: h.rounded())
            y += h.rounded() + gap
        } else if images.count > 1 {
            let perRow = min(3, images.count)
            let cell = ((width - gap * CGFloat(perRow - 1)) / CGFloat(perRow)).rounded(.down)
            let h = (cell * 3 / 4).rounded()
            for (n, i) in images.enumerated() {
                rects[i] = CGRect(x: CGFloat(n % perRow) * (cell + gap), y: y + CGFloat(n / perRow) * (h + gap), width: cell, height: h)
            }
            let rows = (images.count + perRow - 1) / perRow
            y += CGFloat(rows) * (h + gap)
        }
        for i in infos.indices where infos[i].kind != .image && infos[i].kind != .missing {
            rects[i] = CGRect(x: 0, y: y, width: min(width, 340), height: chipHeight)
            y += chipHeight + gap
        }
        return (rects, y - gap + margin)
    }
}

/// What an attachment run's first line carries (`.bitAttachments`): its sources, the width
/// set on each line, and where each one goes. The run is laid out once, when its line
/// is styled, for the column's width then; the reserved height, the drawing, clicks, the
/// resize handle and Quick Look's zoom all read this one record, so they can't disagree.
nonisolated struct AttachmentDrawing: Hashable, @unchecked Sendable {
    var sources: [String]
    var widths: [CGFloat?]
    /// Each attachment's rect in the line's coordinates, and the height the line reserves.
    var rects: [CGRect]
    var height: CGFloat
}
