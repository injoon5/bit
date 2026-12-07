import Foundation
import ImageIO
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// The app's side of attachments: what a `blob:<sha>` is, its pixels,
/// downloads on demand, files with extensions for Quick Look and print.
/// A `file://` source (an image beside a markdown file in the Mac's viewer)
/// is that file, read where it is.
enum AttachmentServices {

    /// `delay`: `-BitDelayImages N`, every decode N seconds late (to see the skeletons).
    static func install(delay: Double) {
        Attachments.info = { @Sendable src in info(src) }
        Attachments.load = { @Sendable src, maxPixel in
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            return load(src, maxPixel: maxPixel)
        }
        Attachments.file = { @Sendable src in namedFile(src) }
    }

    nonisolated(unsafe) private static var downloading = Set<String>()
    /// A download that failed (offline): not tried again before `until`, which doubles each time
    /// (5 s to 10 min), so drawing while offline doesn't fire a request on every scroll step.
    nonisolated(unsafe) private static var failed: [String: (count: Int, until: Date)] = [:]
    nonisolated private static let lock = NSLock()

    /// The network is back: failed downloads may try again at once.
    nonisolated static func networkBack() {
        lock.withLock { failed = [:] }
    }

    nonisolated static func info(_ src: String) -> Attachments.Info {
        if let file = localFile(src) { return info(file: file) }
        guard let sha = BlobRef.sha(of: src) else { return Attachments.Info(kind: .file, pixels: nil, name: src) }
        let blob = App.store.blob(sha)
        guard let url = App.store.localBlob(sha) else {
            startDownload(sha)
            return Attachments.Info(kind: .missing, pixels: nil, name: blob?.name ?? "Attachment")
        }
        let mime = blob?.mime ?? "application/octet-stream"
        let name = blob?.name ?? (mime == "application/pdf" ? "Document.pdf" : "Image")
        if mime == "application/pdf" { return Attachments.Info(kind: .pdf, pixels: nil, name: name) }
        guard BlobRef.isImage(mime: mime) else { return Attachments.Info(kind: .file, pixels: nil, name: name) }
        return Attachments.Info(kind: .image, pixels: pixels(url), name: name)
    }

    /// A `file://` source's file, or nil for any other source.
    nonisolated static func localFile(_ src: String) -> URL? {
        guard src.hasPrefix("file://"), let url = URL(string: src), url.isFileURL else { return nil }
        return url
    }

    nonisolated private static func info(file url: URL) -> Attachments.Info {
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path) else { return Attachments.Info(kind: .missing, pixels: nil, name: name) }
        let mime = mime(for: url)
        if mime == "application/pdf" { return Attachments.Info(kind: .pdf, pixels: nil, name: name) }
        guard BlobRef.isImage(mime: mime) || UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true else {
            return Attachments.Info(kind: .file, pixels: nil, name: name)
        }
        return Attachments.Info(kind: .image, pixels: pixels(url), name: name)
    }

    /// An image file's size in pixels, from its header (EXIF rotation applied).
    nonisolated private static func pixels(_ url: URL) -> CGSize? {
        var pixels: CGSize?
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? CGFloat, let h = props[kCGImagePropertyPixelHeight] as? CGFloat {
            // EXIF orientations 5–8 are rotated 90°.
            let o = props[kCGImagePropertyOrientation] as? Int ?? 1
            pixels = o >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        }
        return pixels
    }

    /// An image another device added: fetch it once, then the editor redraws.
    nonisolated private static func startDownload(_ sha: String) {
        let now = Date()
        guard lock.withLock({ (failed[sha].map { now >= $0.until } ?? true) && downloading.insert(sha).inserted }) else { return }
        Task { @MainActor in
            // A connected nearby device first, the server a beat later.
            let engine = SyncController.shared.engine
            let peers = PeerController.shared.peers.isEmpty ? nil : { @Sendable in await PeerController.shared.fetchBlob(sha) }
            let ok = await BlobFetch.fetch(peer: peers, server: { await engine?.fetchBlob(sha) ?? false })
            lock.withLock {
                _ = downloading.remove(sha)
                if ok {
                    failed[sha] = nil
                } else {
                    let count = (failed[sha]?.count ?? 0) + 1
                    failed[sha] = (count, Date().addingTimeInterval(min(5 * pow(2, Double(count - 1)), 600)))
                }
            }
            if ok { NotificationCenter.default.post(name: Attachments.didLoad, object: nil, userInfo: ["src": BlobRef.source(sha)]) }
        }
    }

    nonisolated static func load(_ src: String, maxPixel: CGFloat) -> CGImage? {
        guard let url = localFile(src) ?? BlobRef.sha(of: src).flatMap({ App.store.localBlob($0) }),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }

    nonisolated static func mime(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    /// Pasted or dropped data → a blob → its markdown line. A file over the server's limit
    /// is turned away here with an alert (it could never sync or be shared).
    static func store(_ data: Data, mime: String, name: String?) async -> String? {
        guard data.count <= BlobInfo.maxBytes else {
            tooLarge(name)
            return nil
        }
        return try? await App.store.addBlob(data, mime: mime, name: name)
    }

    static func tooLarge(_ name: String?) {
        let limit = ByteCountFormatter.string(fromByteCount: Int64(BlobInfo.maxBytes), countStyle: .file)
        AppAlert.show(name.map { "“\($0)” Is Too Large" } ?? "This File Is Too Large",
                      "Attachments can be up to \(limit), so they can sync to your other devices.")
    }

    /// Picked files → blobs → their markdown lines, in order (unreadable files skipped).
    static func lines(forFiles urls: [URL]) async -> [String] {
        var lines: [String] = []
        for url in urls {
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > BlobInfo.maxBytes {
                tooLarge(url.lastPathComponent)
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let md = await store(data, mime: mime(for: url), name: url.lastPathComponent) else { continue }
            lines.append(md)
        }
        return lines
    }

    /// A copy of the file with a real name and extension (Quick Look, sharing).
    nonisolated static func namedFile(_ src: String) -> URL? {
        if let file = localFile(src) { return FileManager.default.fileExists(atPath: file.path) ? file : nil }
        guard let sha = BlobRef.sha(of: src), let url = App.store.localBlob(sha) else { return nil }
        let blob = App.store.blob(sha)
        let ext = blob.flatMap { UTType(mimeType: $0.mime)?.preferredFilenameExtension } ?? "bin"
        var name = blob?.name ?? "Attachment"
        if (name as NSString).pathExtension.isEmpty { name += ".\(ext)" }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-open-\(sha.prefix(12))", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: out.path) { try? FileManager.default.copyItem(at: url, to: out) }
        return out
    }

    /// Print: a folder with the page's local blobs named `<sha>.<ext>` (Typst
    /// reads images by extension), and the paths the renderer should use.
    nonisolated static func printRoot(for markdown: String) -> (root: URL?, path: @Sendable (String) -> String?) {
        let shas = BlobRef.shas(in: markdown)
        let files = fileSources(in: markdown)
        guard !shas.isEmpty || !files.isEmpty else { return (nil, { _ in nil }) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-print-blobs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var names: [String: String] = [:]
        for sha in shas {
            guard let url = App.store.localBlob(sha) else { continue }
            let ext = App.store.blob(sha).flatMap { UTType(mimeType: $0.mime)?.preferredFilenameExtension } ?? "png"
            let name = "\(sha).\(ext)"
            let link = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: link.path) { try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: url) }
            names[BlobRef.source(sha)] = name
        }
        // Files beside a markdown file: linked in under a name from their path.
        for src in files {
            guard let url = localFile(src), FileManager.default.fileExists(atPath: url.path) else { continue }
            let name = "file-\(String(UInt64(bitPattern: Int64(url.path.hashValue)), radix: 36)).\(url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased())"
            let link = dir.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: link)
            try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            names[src] = name
        }
        let map = names
        return (dir, { src in map[src] })
    }

    /// The `file://` sources of a text's attachment lines.
    nonisolated static func fileSources(in markdown: String) -> [String] {
        guard markdown.contains("](file://") else { return [] }
        let doc = MarkdownDocument(markdown)
        return doc.lines.compactMap { line in
            guard line.style.block == .image, let src = line.style.runs.first?.payload, src.hasPrefix("file://") else { return nil }
            return src
        }
    }
}
