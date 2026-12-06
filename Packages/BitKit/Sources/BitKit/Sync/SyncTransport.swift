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
    /// What the server accepts beyond the base protocol (`GET /api/health`).
    /// Throws when it can't tell (offline, an error page): that is no answer,
    /// not an old server.
    func features() async throws -> Set<String>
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

/// Fields and entities newer than the base protocol. The engine sends them
/// only when the server lists the feature, so a client that's ahead of the
/// deployed Worker never gets its ops rejected (the base server rejects a whole
/// op for one unknown field).
enum SyncFeatures {
    static let gatedFields: [String: String] = Dictionary(uniqueKeysWithValues: Page.syncedFields.compactMap { f in f.feature.map { (f.name, $0) } })
        .merging([Page.bodyBaseField: "bodyBase", BodyLineage.field: "bodyVV"]) { a, _ in a }
    /// Field prefixes (`props.<key>`, one field per property).
    static let gatedPrefixes: [String: String] = [Page.propsPrefix: Page.propsFeature]
    static let gatedEntities: [String: String] = ["revision": "revisions"]
    /// What an older server rejects outright: a page of a new kind, a
    /// property of a new type. A rejected op is dropped, with whatever was
    /// coalesced into it, so these are *held* in the outbox, not stripped,
    /// until the server lists the feature (`heldFields`).
    static let heldKinds: [String: String] = [PageKind.search.rawValue: "searches"]
    static let heldPropTypes: [String: String] = [PropType.page.rawValue: "pageLinks"]
    static let all: Set<String> = Set(gatedFields.values).union(gatedEntities.values).union(gatedPrefixes.values)
        .union(heldKinds.values).union(heldPropTypes.values)

    /// The kinds whose pages wait for the server (it lacks their feature).
    static func heldKinds(supported: Set<String>) -> [String] {
        heldKinds.filter { !supported.contains($0.value) }.map(\.key)
    }

    /// The fields of `op` that must wait: all of them for a page of a held
    /// kind (`heldPages`, or the op creates one), else the properties whose
    /// value has a held type. Empty: send it.
    static func heldFields(_ op: SyncOp, heldPages: Set<String>, supported: Set<String>) -> Set<String> {
        guard op.entity == "page" else { return [] }
        let kinds = Set(heldKinds(supported: supported))
        if heldPages.contains(op.id) || op.fields["kind"].map({ if case .string(let k) = $0 { kinds.contains(k) } else { false } }) == true {
            // A tombstone for a page the server never had is harmless; anything else waits.
            return op.fields["deleted"] == .bool(true) ? [] : Set(op.fields.keys)
        }
        let types = Set(heldPropTypes.filter { !supported.contains($0.value) }.map(\.key))
        guard !types.isEmpty else { return [] }
        return Set(op.fields.compactMap { key, value -> String? in
            guard key.hasPrefix(Page.propsPrefix), case .object(let o) = value, case .string(let t)? = o["type"], types.contains(t) else { return nil }
            return key
        })
    }

    /// The op as the server may see it, or nil if nothing of it is supported yet.
    static func filter(_ op: SyncOp, supported: Set<String>) -> SyncOp? {
        if let f = gatedEntities[op.entity], !supported.contains(f) { return nil }
        var op = op
        for (field, feature) in gatedFields where !supported.contains(feature) { op.fields.removeValue(forKey: field) }
        for (prefix, feature) in gatedPrefixes where !supported.contains(feature) {
            for key in op.fields.keys where key.hasPrefix(prefix) { op.fields.removeValue(forKey: key) }
        }
        return op.fields.isEmpty ? nil : op
    }
}
