import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import BitKit

/// Files only share pages use, kept in a cache folder (never in the synced blob table, so
/// the engine never uploads them to the main blob store on its own):
/// - a JPEG copy of a photo browsers can't show (HEIC, HEIF, TIFF, RAW…); the stored
///   original stays as it is, and the apps keep showing it;
/// - the link-preview card of a page without images (`ShareCard`).
/// ShareSync uploads them only when a share names them. Content-addressed like blobs.
enum ShareMedia {
    /// Image types every browser shows (others get a JPEG copy).
    nonisolated static let webImageTypes: Set<String> = ["image/jpeg", "image/png", "image/gif", "image/webp", "image/svg+xml", "image/avif"]

    nonisolated static var folder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("bit-share", isDirectory: true)
    }

    nonisolated private static func cached(_ sha: String) -> URL? {
        let url = folder.appendingPathComponent(sha)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    nonisolated private static let lock = NSLock()
    nonisolated(unsafe) private static var copies: [String: String] = [:]      // original sha → JPEG sha
    nonisolated(unsafe) private static var cards: [String: String] = [:]       // title + host → card sha

    /// The sha of `sha`'s JPEG copy, made on first use (nil when the original isn't here or isn't an image).
    nonisolated static func webCopy(of sha: String) -> String? {
        if let hit = lock.withLock({ copies[sha] }), cached(hit) != nil { return hit }
        guard let url = App.store.localBlob(sha), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3072,
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(dest), let out = save(data as Data) else { return nil }
        lock.withLock { copies[sha] = out }
        return out
    }

    /// The title card's sha, made once per title and server host.
    nonisolated static func card(title: String, host: String) -> String? {
        let key = title + "\u{0}" + host
        if let hit = lock.withLock({ cards[key] }), cached(hit) != nil { return hit }
        guard let png = ShareCard.png(title: title, host: host), let sha = save(png) else { return nil }
        lock.withLock { cards[key] = sha }
        return sha
    }

    nonisolated private static func save(_ data: Data) -> String? {
        let sha = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let url = folder.appendingPathComponent(sha)
        if FileManager.default.fileExists(atPath: url.path) { return sha }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return sha
        } catch {
            return nil
        }
    }

    /// A blob's bytes and type for a share upload: a cached copy or card, else the attachment.
    nonisolated static func file(_ sha: String) -> (data: Data, mime: String)? {
        if let url = cached(sha), let data = try? Data(contentsOf: url) {
            return (data, sniffedMime(data) ?? "application/octet-stream")
        }
        guard let url = App.store.localBlob(sha), let data = try? Data(contentsOf: url) else { return nil }
        let stored = App.store.blob(sha)?.mime
        // An image's type from its bytes (a picker can label a WebP or RAW as JPEG).
        if stored.map(BlobRef.isImage(mime:)) ?? true, let sniffed = sniffedMime(data) { return (data, sniffed) }
        return (data, stored ?? "application/octet-stream")
    }

    /// An image's MIME type from its bytes (ImageIO's reading of the header), nil for other data.
    nonisolated static func sniffedMime(_ data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source) else { return nil }
        return UTType(type as String)?.preferredMIMEType
    }
}
