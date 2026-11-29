import Foundation
import CoreGraphics
import BitKit

/// Images and files in the text (M3): `![name](blob:<sha>)` lines. The app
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

    public static let didLoad = Notification.Name("bit.attachmentDidLoad")

    nonisolated struct Key: Hashable, Sendable { let src: String; let maxPixel: CGFloat }
    nonisolated(unsafe) private static var images: [Key: CGImage] = [:]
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
        if let hit = lock.withLock({ preparedCache[key] }) { return hit }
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
        lock.withLock {
            if preparedCache.count > 120 { preparedCache.removeAll() }
            preparedCache[key] = out
        }
        return out
    }
    nonisolated struct PreparedKey: Hashable, Sendable { let src: String; let w: Int; let h: Int }
    nonisolated(unsafe) private static var preparedCache: [PreparedKey: CGImage] = [:]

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
        lock.withLock { images[Key(src: src, maxPixel: maxPixel)] }
    }

    /// Starts decoding a thumbnail if it isn't cached.
    public static func request(_ src: String, maxPixel: CGFloat) {
        let key = Key(src: src, maxPixel: maxPixel)
        guard cachedImage(src, maxPixel: maxPixel) == nil, !pending.contains(key), let load else { return }
        pending.insert(key)
        Task.detached(priority: .userInitiated) {
            let image = load(src, maxPixel)
            await MainActor.run {
                pending.remove(key)
                if let image {
                    lock.withLock {
                        if images.count > 300 { images.removeAll() }
                        images[key] = image
                    }
                    NotificationCenter.default.post(name: didLoad, object: nil, userInfo: ["src": src])
                }
            }
        }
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

    public static func layout(_ infos: [Attachments.Info], width: CGFloat, maxHeight: CGFloat) -> (rects: [CGRect], height: CGFloat) {
        var rects = [CGRect](repeating: .zero, count: infos.count)
        var y = margin
        let images = infos.indices.filter { infos[$0].kind == .image }
        if images.count == 1, let i = images.first {
            let px = infos[i].pixels ?? CGSize(width: 1200, height: 800)
            var w = min(width, max(120, px.width / 2))
            var h = w * px.height / max(1, px.width)
            if h > maxHeight { w *= maxHeight / h; h = maxHeight }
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
        for i in infos.indices where infos[i].kind != .image {
            rects[i] = CGRect(x: 0, y: y, width: min(width, 340), height: chipHeight)
            y += chipHeight + gap
        }
        return (rects, y - gap + margin)
    }
}
