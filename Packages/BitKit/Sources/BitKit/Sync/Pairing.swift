import Foundation
import CryptoKit

/// The sync protocol: what `GET /api/health` reports as `protocol`. The app
/// stops syncing with a server older than `minimum` and says so in
/// Settings ▸ Sync; edits wait in the outbox until the server is updated.
public enum SyncProtocol {
    /// The oldest server this build syncs with.
    public static let minimum = 2
}

/// `GET /api/health`, unauthenticated: how a new device signs in, and what the server speaks.
public struct ServerInfo: Decodable, Sendable, Equatable {
    public enum Auth: String, Decodable, Sendable {
        /// Cloudflare Access in front of `/api/auth/device` (a web sign-in).
        case access
        /// A setup code, then a recovery code (a self-hosted server).
        case setup
    }

    public var `protocol`: Int
    public var auth: Auth
    /// A setup-code server someone has already claimed (sign in with a recovery or pairing code).
    public var claimed: Bool

    public init(protocol: Int = SyncProtocol.minimum, auth: Auth = .access, claimed: Bool = false) {
        self.protocol = `protocol`
        self.auth = auth
        self.claimed = claimed
    }

    private enum Keys: String, CodingKey { case `protocol`, auth, claimed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.protocol = try c.decode(Int.self, forKey: .protocol)
        // An auth this build doesn't know (a later sign-in kind): a web sign-in, not a failure.
        auth = Auth(rawValue: try c.decode(String.self, forKey: .auth)) ?? .access
        // Only a setup-code server sends it.
        claimed = try c.decodeIfPresent(Bool.self, forKey: .claimed) ?? false
    }
}

/// What a pairing QR code (or a pasted link) carries: `bit://pair?…`.
///
/// - **Server**: `server` and a short-lived pairing `code` from Add Device on a
///   signed-in device (`POST /api/pair`). The new device redeems it for its own token.
/// - **Local only**: a 32-byte shared `secret` and the showing device's
///   `name`. Nearby derives its vault id and TLS key from the secret
///   (`LocalVault`); no server is involved. Until end-to-end encryption, the
///   secret is the whole of a local-only vault's trust.
public enum PairingLink: Sendable, Equatable {
    case server(URL, code: String)
    case local(secret: Data, name: String)

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: trimmed), c.scheme == "bit", c.host == "pair" else { return nil }
        let items = Dictionary((c.queryItems ?? []).compactMap { i in i.value.map { (i.name, $0) } }, uniquingKeysWith: { a, _ in a })
        if let server = items["server"].flatMap(URL.init(string:)), let scheme = server.scheme, let host = server.host(),
           scheme == "https" || (scheme == "http" && Self.isLocal(host)), let code = items["code"], !code.isEmpty {
            self = .server(server, code: code)
        } else if let s = items["secret"], let secret = Data(base64URL: s), secret.count == 32 {
            self = .local(secret: secret, name: items["name"] ?? "")
        } else {
            return nil
        }
    }

    /// A host on this machine or the local network: the only place a link may point at plain http
    /// (a server in Docker on the LAN, `wrangler dev`).
    public static func isLocal(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h == "localhost" || h.hasSuffix(".local") || h == "::1" { return true }
        if h.hasPrefix("fe80:") || h.hasPrefix("fd") && h.contains(":") { return true }
        let v4 = h.split(separator: ".").compactMap { UInt8($0) }
        guard v4.count == 4, h.split(separator: ".").count == 4 else { return false }
        switch (v4[0], v4[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): return true
        case (172, 16...31): return true
        default: return false
        }
    }

    public var url: URL {
        var c = URLComponents()
        c.scheme = "bit"
        c.host = "pair"
        switch self {
        case .server(let server, let code):
            c.queryItems = [URLQueryItem(name: "server", value: server.absoluteString), URLQueryItem(name: "code", value: code)]
        case .local(let secret, let name):
            c.queryItems = [URLQueryItem(name: "secret", value: secret.base64URL), URLQueryItem(name: "name", value: name)]
        }
        return c.url!
    }
}

/// A local-only vault: Nearby with no server. Its vault id and TLS pre-shared
/// key come from the secret the pairing QR code carries (HKDF-SHA256, one
/// label each), in place of `GET /api/peer-key`.
public struct LocalVault: Codable, Sendable, Equatable {
    /// 32 random bytes, made by the first device and shown in its pairing QR code.
    public var secret: Data

    public init(secret: Data) { self.secret = secret }

    public static func make() -> LocalVault {
        LocalVault(secret: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) })
    }

    private func derive(_ label: String, bytes: Int) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: Data("bit local vault".utf8),
                               info: Data(label.utf8), outputByteCount: bytes).withUnsafeBytes { Data($0) }
    }

    /// What Nearby advertises a hash of (`PeerSync.Config.vault`): never the secret itself.
    public var vault: String { "local-" + derive("vault id", bytes: 16).map { String(format: "%02x", $0) }.joined() }
    /// The 32-byte TLS pre-shared key (`PeerSync.Config.key`).
    public var key: Data { derive("nearby key", bytes: 32) }
}

extension Data {
    init?(base64URL s: String) {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        self.init(base64Encoded: b)
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Sign-in without Access

/// An address that answers, but not as a bit server.
public enum SetupServerError: Error, LocalizedError, Equatable {
    case notABitServer

    public var errorDescription: String? {
        "That address isn’t a bit server, or it asks you to sign in in a browser first. Check the address."
    }
}

extension HTTPSyncTransport {
    /// `GET /api/health`, before there is a token. An answer that isn't a bit server's (a 404, a
    /// sign-in page) is `SetupServerError.notABitServer`.
    public static func serverInfo(base: URL, session: URLSession = .shared) async throws -> ServerInfo {
        var r = URLRequest(url: base.appendingPathComponent("api/health"))
        r.timeoutInterval = 20
        let (data, response) = try await session.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw SetupServerError.notABitServer }
        guard status == 200 else { throw SyncError.server(status) }
        guard let info = try? JSONDecoder().decode(ServerInfo.self, from: data) else { throw SetupServerError.notABitServer }
        return info
    }

    public func serverInfo() async throws -> ServerInfo {
        try await Self.serverInfo(base: base, session: session)
    }

    /// A device token for a setup, recovery or pairing code. `recovery` is the
    /// vault's next recovery code (after a setup or recovery code): show it once.
    public struct Redeemed: Decodable, Sendable, Equatable {
        public var device: String
        public var token: String
        public var recovery: String?

        public init(device: String, token: String, recovery: String? = nil) {
            self.device = device
            self.token = token
            self.recovery = recovery
        }
    }

    /// Why a code didn't work, in the server's words.
    public struct RedeemError: Error, LocalizedError, Equatable {
        public var status: Int
        public var message: String
        public var errorDescription: String? { message }
    }

    /// One redeem attempt's id: 32 characters of `[A-Za-z0-9_-]`. The server answers a retry
    /// with the same id with the same reply, so a lost reply doesn't lose the token (or the
    /// recovery code it rotated).
    public static func makeRequestID() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        for i in bytes.indices { bytes[i] = .random(in: .min ... .max) }
        return Data(bytes).base64URL
    }

    /// `POST /api/redeem` (`{code, name, request}`), outside Cloudflare Access's `/api/auth` path.
    /// A network error with no reply is retried once with the same `request`.
    public static func redeem(base: URL, code: String, name: String, request id: String = makeRequestID(),
                              session: URLSession = .shared) async throws -> Redeemed {
        var r = URLRequest(url: base.appendingPathComponent("api/redeem"))
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["code": code, "name": name, "request": id])
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: r)
        } catch let e as URLError where e.code != .cancelled {
            (data, response) = try await session.data(for: r)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // No such route, or a 200 that isn't a token (a sign-in page, some other site).
        if status == 404 { throw SetupServerError.notABitServer }
        guard status == 200 else {
            struct Reply: Decodable { var error: String? }
            let message = (try? JSONDecoder().decode(Reply.self, from: data))?.error
            throw RedeemError(status: status, message: message ?? "The server answered \(status).")
        }
        guard let redeemed = try? JSONDecoder().decode(Redeemed.self, from: data) else { throw SetupServerError.notABitServer }
        return redeemed
    }

    /// A new recovery code for this vault (`POST /api/recovery`, setup-code servers); the old one
    /// stops working.
    public func newRecoveryCode() async throws -> String {
        var r = request("api/recovery")
        r.httpMethod = "POST"
        let (data, response) = try await session.data(for: r)
        try Self.check(response, expect: [200])
        struct Reply: Decodable { var recovery: String }
        return try JSONDecoder().decode(Reply.self, from: data).recovery
    }

    /// Add Device: a pairing code (`POST /api/pair`), good for 10 minutes and once.
    public struct PairCode: Decodable, Sendable, Equatable {
        public var code: String
        /// Milliseconds since 1970.
        public var expiresAt: Double
    }

    public func pairCode() async throws -> PairCode {
        var r = request("api/pair")
        r.httpMethod = "POST"
        let (data, response) = try await session.data(for: r)
        try Self.check(response, expect: [201])
        return try JSONDecoder().decode(PairCode.self, from: data)
    }

    /// The vault database's size in bytes (`GET /api/vault`).
    public func vaultSize() async throws -> Int {
        struct Reply: Decodable { var size: Int }
        return try await get("api/vault", as: Reply.self).size
    }
}
