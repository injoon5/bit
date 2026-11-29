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
    /// What the server accepts beyond the M2 protocol (`GET /api/health`).
    func features() async -> Set<String>
    /// Attachments (M3): upload once by SHA-256; download on demand.
    func putBlob(_ sha: String, data: Data, mime: String) async throws
    func getBlob(_ sha: String) async throws -> (data: Data, mime: String)
    /// Share links (M4): the rendered page and the blobs it shows; returns the
    /// blobs the server doesn't have yet. Throws `.conflict` if another page holds the slug.
    func putShare(_ slug: String, pageId: String, html: String, blobs: [String]) async throws -> [String]
    func deleteShare(_ slug: String) async throws
}

/// Fields and entities newer than the M2 server (M3). The engine sends them
/// only when the server lists the feature, so a client that's ahead of the
/// deployed Worker never gets its ops rejected (the M2 server rejects a whole
/// op for one unknown field).
public enum SyncFeatures {
    public static let gatedFields: [String: String] = ["printTemplate": "printTemplate", "schema": "collections",
                                                        "views": "collections", "share": "shares",
                                                        "propOrder": "propOrder"]
    /// Field prefixes (M4: `props.<key>`, one field per property).
    public static let gatedPrefixes: [String: String] = ["props.": "props"]
    public static let gatedEntities: [String: String] = ["revision": "revisions"]
    public static let all: Set<String> = Set(gatedFields.values).union(gatedEntities.values).union(gatedPrefixes.values)

    /// The op as the server may see it, or nil if nothing of it is supported yet.
    public static func filter(_ op: SyncOp, supported: Set<String>) -> SyncOp? {
        if let f = gatedEntities[op.entity], !supported.contains(f) { return nil }
        var op = op
        for (field, feature) in gatedFields where !supported.contains(feature) { op.fields.removeValue(forKey: field) }
        for (prefix, feature) in gatedPrefixes where !supported.contains(feature) {
            for key in op.fields.keys where key.hasPrefix(prefix) { op.fields.removeValue(forKey: key) }
        }
        return op.fields.isEmpty ? nil : op
    }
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

public struct SyncSnapshot: Codable, Sendable {
    public var entities: [Store.SnapshotEntity]
    public var seq: Int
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
}

/// The Worker at `base` (e.g. `https://bit.ij5.dev` or `http://127.0.0.1:8787`),
/// authenticated with a device token (PLAN §6).
public struct HTTPSyncTransport: SyncTransport {
    public let base: URL
    public let token: String
    let session: URLSession

    public init(base: URL, token: String, session: URLSession = .shared) {
        self.base = base
        self.token = token
        self.session = session
    }

    func request(_ path: String, query: [URLQueryItem] = [], websocket: Bool = false) -> URLRequest {
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if websocket { c.scheme = c.scheme == "https" ? "wss" : "ws" }
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 30
        return r
    }

    func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request(path))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        guard status == 200 else { throw SyncError.server(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    public func connect(since: Int) async throws -> any SyncConnection {
        let socket = SyncSocket(request: request("api/sync", query: [URLQueryItem(name: "since", value: String(since))], websocket: true),
                                session: session)
        await socket.connect()
        return socket
    }

    public func snapshot() async throws -> SyncSnapshot {
        try await get("api/snapshot", as: SyncSnapshot.self)
    }

    public func checkToken() async throws {
        _ = try await devices()
    }

    public func putBlob(_ sha: String, data: Data, mime: String) async throws {
        var r = request("api/blobs/\(sha)")
        r.httpMethod = "PUT"
        r.setValue(mime, forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: r, from: data)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        guard status == 201 || status == 204 else { throw SyncError.server(status) }
    }

    public func getBlob(_ sha: String) async throws -> (data: Data, mime: String) {
        let (data, response) = try await session.data(for: request("api/blobs/\(sha)"))
        let http = response as? HTTPURLResponse
        if http?.statusCode == 401 { throw SyncError.unauthorized }
        guard http?.statusCode == 200 else { throw SyncError.server(http?.statusCode ?? 0) }
        return (data, http?.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream")
    }

    public func putShare(_ slug: String, pageId: String, html: String, blobs: [String]) async throws -> [String] {
        var r = request("api/share/\(slug)")
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        struct Body: Encodable { let pageId: String; let html: String; let blobs: [String] }
        struct Reply: Decodable { let missing: [String]? }
        r.httpBody = try JSONEncoder().encode(Body(pageId: pageId, html: html, blobs: Array(Set(blobs)).sorted()))
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        if status == 409 { throw SyncError.conflict }
        guard status == 200 else { throw SyncError.server(status) }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.missing ?? []
    }

    public func deleteShare(_ slug: String) async throws {
        var r = request("api/share/\(slug)")
        r.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        guard status == 204 || status == 404 else { throw SyncError.server(status) }
    }

    public func features() async -> Set<String> {
        struct Health: Decodable { var features: [String]? }
        guard let (data, response) = try? await session.data(for: request("api/health")),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let h = try? JSONDecoder().decode(Health.self, from: data) else { return [] }
        return Set(h.features ?? [])
    }

    // MARK: Devices (Settings ▸ Devices)

    public struct Device: Codable, Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var createdAt: Double
        public var lastSeen: Double
    }

    public struct DeviceList: Codable, Sendable {
        public var devices: [Device]
        public var current: String
    }

    public func devices() async throws -> DeviceList {
        try await get("api/devices", as: DeviceList.self)
    }

    public func revoke(_ id: String) async throws {
        var r = request("api/devices/\(id)")
        r.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        guard status == 204 || status == 404 else { throw SyncError.server(status) }
    }

    /// Development only (`wrangler dev` with `DEV_AUTH=1`): a device token without Access.
    public static func devSignIn(base: URL, name: String, session: URLSession = .shared) async throws -> (token: String, device: String) {
        var c = URLComponents(url: base.appendingPathComponent("api/auth/device"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "format", value: "json")]
        let (data, response) = try await session.data(from: c.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw SyncError.server((response as? HTTPURLResponse)?.statusCode ?? 0) }
        struct R: Decodable { let token: String; let device: String }
        let r = try JSONDecoder().decode(R.self, from: data)
        return (r.token, r.device)
    }
}

/// A WebSocket to the Vault (`/api/sync?since=`), with the device token in the
/// upgrade request.
public actor SyncSocket: SyncConnection {

    public nonisolated let messages: AsyncStream<ConnectionEvent>
    private let continuation: AsyncStream<ConnectionEvent>.Continuation
    private let task: URLSessionWebSocketTask
    private var pingTask: Task<Void, Never>?

    public init(request: URLRequest, session: URLSession = .shared) {
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 8 * 1024 * 1024
        (messages, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
    }

    public func connect() {
        task.resume()
        receive()
        // "ping" is answered by the Durable Object's auto-response, so it never wakes it.
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard !Task.isCancelled else { return }
                try? await self?.send(text: "ping")
            }
        }
    }

    public func push(_ ops: [SyncOp]) async throws {
        struct Push: Encodable { let type = "push"; let ops: [SyncOp] }
        try await send(text: String(decoding: try JSONEncoder().encode(Push(ops: ops)), as: UTF8.self))
    }

    public func ack(seq: Int) async throws {
        try await send(text: #"{"type":"ack","seq":\#(seq)}"#)
    }

    public func close() {
        pingTask?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        continuation.finish()
    }

    private func send(text: String) async throws {
        try await task.send(.string(text))
    }

    private func receive() {
        task.receive { [weak self] result in
            guard let self else { return }
            Task { await self.handle(result) }
        }
    }

    private func handle(_ result: Result<URLSessionWebSocketTask.Message, any Error>) {
        switch result {
        case .success(let message):
            let data: Data
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: data = Data()
            }
            if data != Data("pong".utf8), let decoded = try? JSONDecoder().decode(ServerMessage.self, from: data) {
                continuation.yield(.message(decoded))
            }
            receive()
        case .failure:
            if task.closeCode.rawValue == 4001 { continuation.yield(.unauthorized) }
            pingTask?.cancel()
            continuation.finish()
        }
    }
}
