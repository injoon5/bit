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

    nonisolated public static func describe(_ src: String) -> Info {
        info?(src) ?? Info(kind: .missing, pixels: nil, name: src)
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
