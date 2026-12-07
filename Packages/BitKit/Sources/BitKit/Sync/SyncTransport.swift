import Foundation

/// How the sync engine talks to the Vault. `HTTPSyncTransport` is the real
/// one; tests use an in-memory vault.
public protocol SyncTransport: Sendable {
    /// Opens the WebSocket; the server first sends the backlog after `since`.
    func connect(since: Int) async throws -> any SyncConnection
    /// Every entity's latest state and the seq it covers (bootstrap).
    func snapshot() async throws -> SyncSnapshot
    /// Throws `SyncError.unauthorized` if the device token is no longer valid
    /// (a WebSocket can't report the HTTP status, so the engine asks after a drop).
    func checkToken() async throws
    /// The server's protocol and how it signs devices in (`GET /api/health`).
    /// Throws when it can't tell (offline, an error page).
    func serverInfo() async throws -> ServerInfo
    /// Attachments: upload once by SHA-256; download on demand.
    func putBlob(_ sha: String, data: Data, mime: String) async throws
    func getBlob(_ sha: String) async throws -> (data: Data, mime: String)
    /// Share links: the rendered page and the blobs it shows; returns the
    /// blobs the server doesn't have yet. With `wait`, a page with missing blobs isn't
    /// written (put it again after uploading them). Throws `.conflict` if another page holds the slug.
    func putShare(_ slug: String, pageId: String, html: String, blobs: [String], wait: Bool) async throws -> [String]
    func deleteShare(_ slug: String) async throws
}

public protocol SyncConnection: Sendable {
    /// Server messages until the socket closes. `.unauthorized` comes last if
    /// the server closed it because the device token is no longer valid.
    var messages: AsyncStream<ConnectionEvent> { get }
    func push(_ ops: [SyncOp]) async throws
    /// "I have applied everything up to `seq`" (lets the server compact its log).
    func ack(seq: Int) async throws
    func close() async
}

public enum ConnectionEvent: Sendable {
    case message(ServerMessage)
    case unauthorized
}

public enum SyncError: Error, Sendable, Equatable, LocalizedError {
    case unauthorized
    case server(Int)
    /// A share link another page already uses (409).
    case conflict

    public var errorDescription: String? {
        switch self {
        case .unauthorized: "Not signed in."
        case .server(let s): "The server answered \(s)."
        case .conflict: "That link is already used by another page."
        }
    }

    /// The server turned the request down for good (a 4xx such as 413 too large or 400 hash
    /// mismatch): trying it again gives the same answer. Not 401 (sign in again), 408 or 429.
    public var isRefusal: Bool {
        guard case .server(let status) = self else { return false }
        return (400..<500).contains(status) && ![401, 408, 429].contains(status)
    }
}
