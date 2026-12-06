import Foundation
import CryptoKit
import GRDB

/// Attachments: images and PDFs, content-addressed by SHA-256.
/// The file lives next to the database (`blobs/<sha>`); a page body refers to
/// it as `![name](blob:<sha>)`, so ops carry only the reference. Uploads go to
/// R2 through the Worker; other devices download on demand.
public struct BlobInfo: Codable, Sendable, Hashable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "blob"
    public var sha: String
    public var mime: String
    public var size: Int
    public var name: String?
    public var uploaded: Bool
    public var createdAt: Date

    public var isImage: Bool { BlobRef.isImage(mime: mime) }

    /// The largest attachment the server stores (`MAX_BLOB_BYTES` in Server/src/index.ts).
    public static let maxBytes = 50 * 1024 * 1024
}

/// How a page names an attachment: `blob:<sha>`, the file's SHA-256 as 64
/// lowercase hex digits (in markdown, `![name](blob:<sha>)`).
public enum BlobRef {
    public static func source(_ sha: String) -> String { "blob:" + sha }

    /// The sha a `blob:` source names; nil for any other source.
    public static func sha(of source: String) -> String? {
        guard source.hasPrefix("blob:") else { return nil }
        let sha = source.utf8.dropFirst(5)
        guard sha.count == 64, sha.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return String(source.dropFirst(5))
    }

    /// Every sha a markdown text refers to.
    public static func shas(in markdown: String) -> Set<String> {
        Set(markdown.matches(of: /blob:([0-9a-f]{64})/).map { String($0.1) })
    }

    public static func isImage(mime: String) -> Bool { mime.hasPrefix("image/") }
}

extension Store {

    /// `<database folder>/blobs`.
    nonisolated var blobFolder: URL {
        URL(fileURLWithPath: pool.path).deletingLastPathComponent().appendingPathComponent("blobs", isDirectory: true)
    }

    nonisolated func blobFile(_ sha: String) -> URL { blobFolder.appendingPathComponent(sha) }

    /// The local file, if this device has it.
    public nonisolated func localBlob(_ sha: String) -> URL? {
        let url = blobFile(sha)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public nonisolated func blob(_ sha: String) -> BlobInfo? {
        try? pool.read { db in try BlobInfo.fetchOne(db, key: sha) }
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Stores an attachment (written once; the same bytes are the same blob)
    /// and returns the markdown that shows it: `![name](blob:<sha>)`.
    public func addBlob(_ data: Data, mime: String, name: String?) async throws -> String {
        let sha = Self.sha256(data)
        try FileManager.default.createDirectory(at: blobFolder, withIntermediateDirectories: true)
        let file = blobFile(sha)
        if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic) }
        try await pool.write { db in
            if try BlobInfo.fetchOne(db, key: sha) == nil {
                try BlobInfo(sha: sha, mime: mime, size: data.count, name: name, uploaded: false, createdAt: Date()).insert(db)
            }
        }
        localChangesContinuation.yield()   // the engine uploads it
        let label = (name ?? "").replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "\n", with: " ")
        return "![\(label)](\(BlobRef.source(sha)))"
    }

    /// The same, written before it returns (a share's link-preview card,
    /// which the share upload reads right after): the blob's `sha`.
    public nonisolated func addBlobNow(_ data: Data, mime: String, name: String?) throws -> String {
        let sha = Self.sha256(data)
        try FileManager.default.createDirectory(at: blobFolder, withIntermediateDirectories: true)
        let file = blobFile(sha)
        if !FileManager.default.fileExists(atPath: file.path) { try data.write(to: file, options: .atomic) }
        try pool.write { db in
            if try BlobInfo.fetchOne(db, key: sha) == nil {
                try BlobInfo(sha: sha, mime: mime, size: data.count, name: name, uploaded: false, createdAt: Date()).insert(db)
            }
        }
        localChangesContinuation.yield()
        return sha
    }

    nonisolated func pendingBlobUploads(limit: Int = 20) -> [BlobInfo] {
        (try? pool.read { db in
            try BlobInfo.fetchAll(db, sql: "SELECT * FROM blob WHERE uploaded = 0 AND refused = 0 ORDER BY createdAt LIMIT ?", arguments: [limit])
        }) ?? []
    }

    func markBlobUploaded(_ sha: String) async throws {
        try await pool.write { db in try db.execute(sql: "UPDATE blob SET uploaded = 1 WHERE sha = ?", arguments: [sha]) }
    }

    /// The server refused this blob for good: it leaves the upload queue (see `SyncError.isRefusal`).
    func markBlobRefused(_ sha: String) async throws {
        try await pool.write { db in try db.execute(sql: "UPDATE blob SET refused = 1 WHERE sha = ?", arguments: [sha]) }
    }

    /// Blobs the server refused (too large, a hash mismatch): never uploaded.
    public nonisolated func refusedBlobs() -> Set<String> {
        Set((try? pool.read { db in try String.fetchAll(db, sql: "SELECT sha FROM blob WHERE refused = 1") }) ?? [])
    }

    /// A blob downloaded from the server (it is uploaded, by definition), or
    /// from a nearby device (`uploaded: false`: the server may not have it
    /// yet, so this device uploads it too; the server keeps one copy).
    func saveDownloadedBlob(_ sha: String, data: Data, mime: String, uploaded: Bool = true) async throws {
        guard Self.sha256(data) == sha else { return }
        try FileManager.default.createDirectory(at: blobFolder, withIntermediateDirectories: true)
        try data.write(to: blobFile(sha), options: .atomic)
        try await pool.write { db in
            try db.execute(sql: """
                INSERT INTO blob(sha, mime, size, name, uploaded, createdAt) VALUES (?, ?, ?, NULL, ?, ?)
                ON CONFLICT(sha) DO UPDATE SET uploaded = max(uploaded, excluded.uploaded)
                """, arguments: [sha, mime, data.count, uploaded, Date()])
        }
    }
}
