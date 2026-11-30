import Foundation

/// One message between two nearby devices (M9). JSON, one per length-prefixed
/// frame on the wire (`PeerSync`), inside TLS with the vault's peer key.
///
/// - `hello`: the first frame each side sends (who it is).
/// - `ops`: the changes after the receiver's watermark (`Store.peerChanges`);
///   answered with `ack` once applied.
/// - `ack`: "I have applied your changes up to `upTo`" (the sender's new watermark for us).
/// - `blobGet` / `blob`: an attachment the asker lacks (capped at 50 MB); `data` nil = not here either.
/// - `open`: presence (M9-4): open this page (and line) on the receiving device.
public enum PeerFrame: Sendable, Equatable {
    case hello(PeerHello)
    case ops([SyncOp], upTo: Int64)
    /// `seq`: the sender's server `lastSeq` (M9-c), so values it already has from the server aren't offered to it.
    case ack(upTo: Int64, seq: Int? = nil)
    case blobGet(sha: String)
    case blob(sha: String, mime: String, data: Data?)
    case open(page: String, line: Int?)

    /// The largest attachment a peer sends (as the server's cap, M3-16).
    public static let maxBlobBytes = 50 * 1024 * 1024
    /// The largest frame either side accepts (a 50 MB attachment as base64 in JSON, and headroom).
    public static let maxFrameBytes = 72 * 1024 * 1024
}

/// Who is on the other end. `device` is the store's device id (the HLC
/// node); `serverDevice` is the id Settings ▸ Devices lists it under, whose
/// name the menus use; `name` is a fallback.
public struct PeerHello: Codable, Sendable, Equatable {
    public var v: Int
    public var device: String
    public var serverDevice: String?
    public var name: String
    /// How far the device has applied the server's log when it connected (M9-c; nil from older builds).
    public var lastSeq: Int?

    public init(device: String, serverDevice: String?, name: String) {
        self.v = 1
        self.device = device
        self.serverDevice = serverDevice
        self.name = name
    }
}

extension PeerFrame: Codable {
    private enum Keys: String, CodingKey { case type, hello, ops, upTo, seq, sha, mime, data, page, line }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "hello": self = .hello(try c.decode(PeerHello.self, forKey: .hello))
        case "ops": self = .ops(SyncOp.reading(try c.decode([Readable<SyncOp>].self, forKey: .ops)), upTo: try c.decode(Int64.self, forKey: .upTo))
        case "ack": self = .ack(upTo: try c.decode(Int64.self, forKey: .upTo), seq: try c.decodeIfPresent(Int.self, forKey: .seq))
        case "blobGet": self = .blobGet(sha: try c.decode(String.self, forKey: .sha))
        case "blob": self = .blob(sha: try c.decode(String.self, forKey: .sha), mime: try c.decode(String.self, forKey: .mime),
                                  data: try c.decodeIfPresent(Data.self, forKey: .data))
        case "open": self = .open(page: try c.decode(String.self, forKey: .page), line: try c.decodeIfPresent(Int.self, forKey: .line))
        case let t: throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "unknown frame \(t)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .hello(let h): try c.encode("hello", forKey: .type); try c.encode(h, forKey: .hello)
        case .ops(let ops, let upTo): try c.encode("ops", forKey: .type); try c.encode(ops, forKey: .ops); try c.encode(upTo, forKey: .upTo)
        case .ack(let upTo, let seq): try c.encode("ack", forKey: .type); try c.encode(upTo, forKey: .upTo); try c.encodeIfPresent(seq, forKey: .seq)
        case .blobGet(let sha): try c.encode("blobGet", forKey: .type); try c.encode(sha, forKey: .sha)
        case .blob(let sha, let mime, let data):
            try c.encode("blob", forKey: .type); try c.encode(sha, forKey: .sha); try c.encode(mime, forKey: .mime)
            try c.encodeIfPresent(data, forKey: .data)
        case .open(let page, let line): try c.encode("open", forKey: .type); try c.encode(page, forKey: .page); try c.encodeIfPresent(line, forKey: .line)
        }
    }
}
