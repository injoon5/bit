import CryptoKit
import Foundation

/// Hybrid logical clock (PLAN §4). Its string form sorts in causal order, so
/// per-field last-writer-wins is a plain string comparison everywhere
/// (Swift, the Durable Object, SQLite).
public struct HLC: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var wallMs: UInt64
    public var counter: UInt32
    public var node: String

    public init(wallMs: UInt64, counter: UInt32, node: String) {
        self.wallMs = wallMs
        self.counter = counter
        self.node = node
    }

    /// `0001764374400000-0000-node`: zero-padded so lexical order == clock order.
    public var description: String {
        String(format: "%016llu-%04x-", wallMs, counter) + node
    }

    public init?(_ string: String) {
        let parts = string.split(separator: "-", maxSplits: 2)
        guard parts.count == 3, let w = UInt64(parts[0]), let c = UInt32(parts[1], radix: 16) else { return nil }
        self.init(wallMs: w, counter: c, node: String(parts[2]))
    }

    public static func < (a: HLC, b: HLC) -> Bool {
        (a.wallMs, a.counter, a.node) < (b.wallMs, b.counter, b.node)
    }
}

/// The clock of one device.
public struct HybridClock: Sendable {
    public private(set) var last: HLC

    public init(node: String) { last = HLC(wallMs: 0, counter: 0, node: node) }

    /// A timestamp for a local event.
    public mutating func tick(now: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)) -> HLC {
        if now > last.wallMs { last = HLC(wallMs: now, counter: 0, node: last.node) } else { last.counter += 1 }
        return last
    }

    /// Merge a remote timestamp so later local events sort after it.
    public mutating func receive(_ remote: HLC, now: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000)) {
        let wall = max(now, last.wallMs, remote.wallMs)
        var counter: UInt32 = 0
        if wall == last.wallMs && wall == remote.wallMs { counter = max(last.counter, remote.counter) + 1 }
        else if wall == last.wallMs { counter = last.counter + 1 }
        else if wall == remote.wallMs { counter = remote.counter + 1 }
        last = HLC(wallMs: wall, counter: counter, node: last.node)
    }
}

/// A JSON value for op fields.
public enum JSONValue: Codable, Sendable, Hashable {
    case string(String), number(Double), bool(Bool), null
    case array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// One change: some fields of one entity, stamped with an HLC.
public struct SyncOp: Codable, Sendable, Hashable {
    public var opId: String
    public var entity: String
    public var id: String
    public var fields: [String: JSONValue]
    public var hlc: String
    public var device: String
    /// Assigned by the server.
    public var seq: Int?

    public init(opId: String = UUID().uuidString, entity: String, id: String,
                fields: [String: JSONValue], hlc: HLC, device: String) {
        self.opId = opId
        self.entity = entity
        self.id = id
        self.fields = fields
        self.hlc = hlc.description
        self.device = device
    }
}

public struct SyncAck: Codable, Sendable, Hashable {
    public var opId: String
    /// nil when the server rejected the op (`error`): it will never be accepted, so drop it.
    public var seq: Int?
    public var error: String?

    public init(opId: String, seq: Int?, error: String? = nil) {
        self.opId = opId
        self.seq = seq
        self.error = error
    }
}

/// Messages from the Vault Durable Object.
public enum ServerMessage: Sendable, Decodable {
    case ack([SyncAck])
    case ops([SyncOp], head: Int)
    /// The `since` we asked for was compacted away: bootstrap from the snapshot.
    case reset(floor: Int)
    case error(String)

    private enum Keys: String, CodingKey { case type, acks, ops, head, error, floor }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "ack": self = .ack(try c.decode([SyncAck].self, forKey: .acks))
        case "ops": self = .ops(SyncOp.reading(try c.decode([Readable<SyncOp>].self, forKey: .ops)), head: try c.decode(Int.self, forKey: .head))
        case "reset": self = .reset(floor: try c.decode(Int.self, forKey: .floor))
        default: self = .error((try? c.decode(String.self, forKey: .error)) ?? "unknown")
        }
    }
}

/// The server's snapshot (`GET /api/snapshot`): every entity's latest state
/// and the seq it covers, for a device that starts over.
public struct SyncSnapshot: Codable, Sendable {
    /// One entity: its latest fields and each field's clock.
    public struct Entity: Codable, Sendable {
        public var entity: String
        public var id: String
        public var fields: [String: JSONValue]
        public var clocks: [String: String]
        public var deleted: Bool
    }

    public var entities: [Entity]
    public var seq: Int
    /// Entities this version couldn't read, as they came: applied as unreadable ops, so they're
    /// parked and the rest bootstraps.
    public var unreadable: [JSONValue] = []

    private enum CodingKeys: String, CodingKey { case entities, seq }

    public init(entities: [Entity], seq: Int) {
        self.entities = entities
        self.seq = seq
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seq = try c.decode(Int.self, forKey: .seq)
        entities = []
        for item in try c.decode([Readable<Entity>].self, forKey: .entities) {
            switch item {
            case .value(let e): entities.append(e)
            case .raw(let raw): unreadable.append(raw)
            }
        }
    }
}

/// One element of a list from the server or a nearby device: read, or kept as it came. One
/// this version can't read is parked by the store (never dropped) and never stops the rest.
enum Readable<T: Decodable & Sendable>: Decodable, Sendable {
    case value(T)
    case raw(JSONValue)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(T.self) { self = .value(v) } else { self = .raw(try c.decode(JSONValue.self)) }
    }
}

extension SyncOp {
    /// The entity of an op that couldn't be read: the store parks it as it came.
    static let unreadableEntity = "_unreadable"

    /// An op (or snapshot entity) that couldn't be read. Its server seq still counts, so the
    /// log moves on past it.
    init(unreadable raw: JSONValue) {
        var fields: [String: JSONValue] = [:]
        if case .object(let o) = raw { fields = o }
        let text = String(decoding: (try? JSONEncoder.sorted.encode(raw)) ?? Data(), as: UTF8.self)
        let opId = fields["opId"].flatMap { if case .string(let s) = $0 { s } else { nil } } ?? "unreadable-" + SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        self.init(opId: opId, entity: Self.unreadableEntity, id: "", fields: ["raw": raw], hlc: HLC(wallMs: 0, counter: 0, node: "unreadable"), device: "")
        if case .number(let n)? = fields["seq"], n >= 0, n < 1e15 { seq = Int(n) }
    }

    static func reading(_ items: [Readable<SyncOp>]) -> [SyncOp] {
        items.map { switch $0 { case .value(let op): op; case .raw(let raw): SyncOp(unreadable: raw) } }
    }
}

extension JSONEncoder {
    /// Keys sorted: the same value always encodes to the same text.
    static var sorted: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return e
    }
}

/// Client-side bookkeeping for the op log, independent of the transport.
///
/// - `lastSeq` only advances over a contiguous run of seen seqs, so a missed
///   broadcast (e.g. during a reconnect) shows up as `hasGap` and the client
///   catches up with `?since=lastSeq`.
struct SyncState: Sendable {
    private(set) var lastSeq: Int
    private var ahead = Set<Int>()

    init(lastSeq: Int = 0) { self.lastSeq = lastSeq }

    var hasGap: Bool { !ahead.isEmpty }

    /// Applies a server message. Returns the remote ops that are new to this
    /// device, in seq order (to merge into the local store).
    mutating func apply(_ message: ServerMessage) -> [SyncOp] {
        switch message {
        case .ack(let acks):
            acks.forEach { if let seq = $0.seq { observe(seq) } }
            return []
        case .ops(let ops, _):
            var fresh: [SyncOp] = []
            for op in ops.sorted(by: { ($0.seq ?? 0) < ($1.seq ?? 0) }) {
                guard let seq = op.seq, seq > lastSeq, !ahead.contains(seq) else { continue }
                observe(seq)
                fresh.append(op)
            }
            return fresh
        case .error, .reset:
            return []
        }
    }

    private mutating func observe(_ seq: Int) {
        guard seq > lastSeq else { return }
        ahead.insert(seq)
        while ahead.remove(lastSeq + 1) != nil { lastSeq += 1 }
    }
}
