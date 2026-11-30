import Foundation

/// The protocol with one nearby device over one connection (M9-3), apart from
/// any transport: `PeerSync` feeds it frames from the network, tests feed it
/// frames from memory.
///
/// - `start()` sends what changed after the device's watermark. At most one
///   `ops` frame is unacknowledged at a time; its `ack` moves the watermark
///   (persisted) and sends the next batch. `push()` sends new changes (the
///   transport calls it shortly after local writes).
/// - Received ops are applied with `Store.applyPeer`, then acked. Their field
///   clocks are remembered for this connection, so they don't echo back.
/// - A reconnect makes a new session; it resumes from the persisted
///   watermark (anything unacknowledged is sent again; applying is idempotent).
public actor PeerSession {

    public nonisolated let peer: PeerHello
    private let store: Store
    /// Writes a frame; false when the connection is gone.
    private let send: @Sendable (PeerFrame) async -> Bool
    private var sentUpTo: Int64 = 0
    private var inFlight = false
    private var started = false
    private var closed = false
    private var known: Store.PeerKnown = [:]
    /// How far the device has applied the server's log (it says so in its hello and acks).
    private var peerLastSeq: Int
    private var blobWaiters: [String: [CheckedContinuation<Bool, Never>]] = [:]
    private var onOpen: (@Sendable (String, Int?) -> Void)?
    private var log: (@Sendable (String) -> Void)?

    public init(store: Store, peer: PeerHello, send: @escaping @Sendable (PeerFrame) async -> Bool) {
        self.store = store
        self.peer = peer
        self.send = send
        peerLastSeq = peer.lastSeq ?? 0
    }

    /// An `open` signal from the device (M9-4): the page id and the caret's line.
    public func setOnOpen(_ handler: @escaping @Sendable (String, Int?) -> Void) { onOpen = handler }
    public func setLog(_ handler: @escaping @Sendable (String) -> Void) { log = handler }

    /// Begins: everything after the device's watermark goes out.
    public func start() async {
        guard !started else { return }
        started = true
        sentUpTo = store.peerWatermark(peer.device)
        await push()
    }

    /// Sends changes not sent yet, if no batch is waiting for its ack.
    public func push() async {
        while started, !closed, !inFlight {
            let batch = store.peerChanges(after: sentUpTo, for: peer.device, known: known, serverSeq: peerLastSeq)
            guard batch.upTo > sentUpTo else { return }
            if batch.ops.isEmpty {
                // All of it came from this device: it has it.
                sentUpTo = batch.upTo
                try? await store.setPeerWatermark(peer.device, batch.upTo)
                continue
            }
            inFlight = true
            sentUpTo = batch.upTo
            log?("peer \(peer.device): sent \(batch.ops.count) ops up to \(batch.upTo)")
            guard await send(.ops(batch.ops, upTo: batch.upTo)) else { close(); return }
            try? await store.rememberSent(batch.ops)
            return
        }
    }

    /// Handles one frame from the device. Throws when the store can't apply
    /// it: the caller closes the connection (a new one resumes from the watermark).
    public func receive(_ frame: PeerFrame) async throws {
        guard !closed else { return }
        switch frame {
        case .hello:
            break
        case .ops(let ops, let upTo):
            for op in ops {
                if op.entity == "revision" {
                    known[op.id, default: [:]]["revision"] = op.hlc
                } else {
                    for key in op.fields.keys { known[op.id, default: [:]][key] = op.hlc }
                }
            }
            // A page whose last state the device was sent already has everything here now but
            // what a merge here made: nothing of it goes back (M9-c; before, every field the
            // device hadn't sent on this connection echoed back after each edit).
            let pages = Set(ops.filter { $0.entity == "page" }.map(\.id))
            let before = store.peerSeqs(pages)
            let r = try await store.applyPeer(ops, from: peer.device)
            let madeHere = Set(r.merged + r.rehomed)
            for id in pages where (before[id].map { $0 <= sentUpTo } ?? true) && !madeHere.contains(id) {
                for (key, clock) in store.peerClocks(id) { known[id, default: [:]][key] = clock }
            }
            log?("peer \(peer.device): applied \(ops.count) ops up to \(upTo) merged=\(r.merged.count) conflicts=\(r.conflicts)")
            guard await send(.ack(upTo: upTo, seq: store.lastSeq)) else { close(); return }
            // A merge made something new for the device.
            if !r.merged.isEmpty || !r.recovered.isEmpty || !r.rehomed.isEmpty { await push() }
        case .ack(let upTo, let seq):
            inFlight = false
            if let seq { peerLastSeq = max(peerLastSeq, seq) }
            if upTo > store.peerWatermark(peer.device) { try await store.setPeerWatermark(peer.device, upTo) }
            await push()
        case .blobGet(let sha):
            var reply = PeerFrame.blob(sha: sha, mime: "", data: nil)
            if let url = store.localBlob(sha), let info = store.blob(sha), info.size <= PeerFrame.maxBlobBytes,
               let data = try? Data(contentsOf: url) {
                reply = .blob(sha: sha, mime: info.mime, data: data)
            }
            guard await send(reply) else { close(); return }
        case .blob(let sha, let mime, let data):
            if let data, data.count <= PeerFrame.maxBlobBytes {
                try? await store.saveDownloadedBlob(sha, data: data, mime: mime, uploaded: false)
            }
            let have = store.localBlob(sha) != nil
            for w in blobWaiters.removeValue(forKey: sha) ?? [] { w.resume(returning: have) }
        case .open(let page, let line):
            onOpen?(page, line)
        }
    }

    /// Asks the device for an attachment this one lacks. True once it is here.
    public func fetchBlob(_ sha: String) async -> Bool {
        if store.localBlob(sha) != nil { return true }
        guard !closed else { return false }
        let first = blobWaiters[sha] == nil
        return await withCheckedContinuation { cont in
            blobWaiters[sha, default: []].append(cont)
            if first { Task { if await !self.send(.blobGet(sha: sha)) { self.close() } } }
        }
    }

    /// Presence (M9-4): asks the device to open a page.
    @discardableResult
    public func sendOpen(page: String, line: Int?) async -> Bool {
        guard !closed else { return false }
        return await send(.open(page: page, line: line))
    }

    /// The connection is gone: nothing more is sent; waiters give up.
    public func close() {
        closed = true
        for (_, ws) in blobWaiters { ws.forEach { $0.resume(returning: false) } }
        blobWaiters = [:]
    }

    public var isClosed: Bool { closed }

    /// Nothing sent is waiting for its ack (or the connection is gone).
    public var isSettled: Bool { closed || !inFlight }
}
