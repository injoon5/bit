import Foundation

/// The Worker at `base` (e.g. `https://bit.ij5.dev` or `http://127.0.0.1:8787`),
/// authenticated with a device token.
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

    /// The response if its status is one of `expected`: 401 means the device
    /// token is no longer valid, anything else unexpected is a server error.
    @discardableResult
    static func check(_ response: URLResponse, expect expected: Set<Int>) throws -> HTTPURLResponse {
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if status == 401 { throw SyncError.unauthorized }
        guard let http, expected.contains(status) else { throw SyncError.server(status) }
        return http
    }

    func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        let (data, response) = try await session.data(for: request(path))
        try Self.check(response, expect: [200])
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

    /// An answer without a feature list is an old server's: nothing beyond the base protocol.
    public func features() async throws -> Set<String> {
        struct Health: Decodable { var features: [String]? }
        return Set(try await get("api/health", as: Health.self).features ?? [])
    }

    public func putBlob(_ sha: String, data: Data, mime: String) async throws {
        var r = request("api/blobs/\(sha)")
        r.httpMethod = "PUT"
        r.setValue(mime, forHTTPHeaderField: "Content-Type")
        let (_, response) = try await session.upload(for: r, from: data)
        try Self.check(response, expect: [201, 204])
    }

    public func getBlob(_ sha: String) async throws -> (data: Data, mime: String) {
        let (data, response) = try await session.data(for: request("api/blobs/\(sha)"))
        let http = try Self.check(response, expect: [200])
        return (data, http.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream")
    }

    public func putShare(_ slug: String, pageId: String, html: String, blobs: [String], wait: Bool) async throws -> [String] {
        var r = request("api/share/\(slug)")
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        struct Body: Encodable { let pageId: String; let html: String; let blobs: [String]; let wait: Bool }
        struct Reply: Decodable { let missing: [String]? }
        r.httpBody = try JSONEncoder().encode(Body(pageId: pageId, html: html, blobs: Array(Set(blobs)).sorted(), wait: wait))
        let (data, response) = try await session.data(for: r)
        if (response as? HTTPURLResponse)?.statusCode == 409 { throw SyncError.conflict }
        try Self.check(response, expect: [200, 202])
        return (try? JSONDecoder().decode(Reply.self, from: data))?.missing ?? []
    }

    public func deleteShare(_ slug: String) async throws {
        var r = request("api/share/\(slug)")
        r.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: r)
        try Self.check(response, expect: [204, 404])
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
        try Self.check(response, expect: [204, 404])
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
