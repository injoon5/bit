import Foundation
import CryptoKit
import GRDB

/// Attachments (PLAN §2, M3): images and PDFs, content-addressed by SHA-256.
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

    public var isPDF: Bool { mime == "application/pdf" }
    public var isImage: Bool { mime.hasPrefix("image/") }
}

extension Store {

    /// `<database folder>/blobs`.
    public nonisolated var blobFolder: URL {
        URL(fileURLWithPath: pool.path).deletingLastPathComponent().appendingPathComponent("blobs", isDirectory: true)
    }

    public nonisolated func blobFile(_ sha: String) -> URL { blobFolder.appendingPathComponent(sha) }

    /// The local file, if this device has it.
    public nonisolated func localBlob(_ sha: String) -> URL? {
        let url = blobFile(sha)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public nonisolated func blob(_ sha: String) -> BlobInfo? {
        try? pool.read { db in try BlobInfo.fetchOne(db, key: sha) }
    }

    public static func sha256(_ data: Data) -> String {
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
        return "![\(label)](blob:\(sha))"
    }

    public nonisolated func pendingBlobUploads(limit: Int = 20) -> [BlobInfo] {
        (try? pool.read { db in
            try BlobInfo.fetchAll(db, sql: "SELECT * FROM blob WHERE uploaded = 0 ORDER BY createdAt LIMIT ?", arguments: [limit])
        }) ?? []
    }

    public func markBlobUploaded(_ sha: String) async throws {
        try await pool.write { db in try db.execute(sql: "UPDATE blob SET uploaded = 1 WHERE sha = ?", arguments: [sha]) }
    }

    /// A blob downloaded from the server (it is uploaded, by definition).
    public func saveDownloadedBlob(_ sha: String, data: Data, mime: String) async throws {
        guard Self.sha256(data) == sha else { return }
        try FileManager.default.createDirectory(at: blobFolder, withIntermediateDirectories: true)
        try data.write(to: blobFile(sha), options: .atomic)
        try await pool.write { db in
            try db.execute(sql: """
                INSERT INTO blob(sha, mime, size, name, uploaded, createdAt) VALUES (?, ?, ?, NULL, 1, ?)
                ON CONFLICT(sha) DO UPDATE SET uploaded = 1
                """, arguments: [sha, mime, data.count, Date()])
        }
    }
}
