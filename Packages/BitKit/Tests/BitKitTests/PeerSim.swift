import Foundation
import Synchronization
@testable import BitKit

/// A deterministic world for Nearby tests (M9-6): stores on a simulated
/// clock, an in-memory server with the Durable Object's rules, a server link
/// per device that behaves as `SyncEngine` does, and peer links that run the
/// real `PeerSession` over in-memory queues. Everything is driven one step at
/// a time from the test, so a seed reproduces a run exactly.

/// Milliseconds since 1970, advanced only by the test.
final class SimClock: Sendable {
    private let ms = Mutex<UInt64>(1_790_000_000_000)
    func advance(_ by: UInt64) { ms.withLock { $0 += by } }
    var now: UInt64 { ms.withLock { $0 } }
    var source: @Sendable () -> UInt64 { { [self] in self.now } }
}

/// SplitMix64: a small seeded generator.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func chance(_ p: Double) -> Bool { Double(next() % 10_000) / 10_000 < p }
    mutating func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[Int(next() % UInt64(a.count))] }
}

/// The Vault's rules (Server/src/index.ts): a seq per new opId, dedupe, ack to
/// the sender, broadcast to the others, per-field LWW snapshot where a
/// tombstone is final except for a newer full create.
final class SimServer {
    private(set) var log: [SyncOp] = []
    private var seqByOpId: [String: Int] = [:]
    /// Weak: each link holds the server (a strong pair would keep every seed's world alive).
    private var linkRefs: [Weak] = []
    struct Weak { weak var link: SimServerLink? }
    var links: [SimServerLink] { linkRefs.compactMap(\.link) }
    func add(_ l: SimServerLink) { linkRefs.append(Weak(link: l)) }

    struct Entity: Equatable {
        var entity: String
        var fields: [String: JSONValue] = [:]
        var clocks: [String: String] = [:]
        var deleted = false
    }
    private(set) var entities: [String: Entity] = [:]

    func push(_ ops: [SyncOp], from sender: SimServerLink) {
        var acks: [SyncAck] = []
        var fresh: [SyncOp] = []
        for var op in ops {
            if let seq = seqByOpId[op.opId] { acks.append(SyncAck(opId: op.opId, seq: seq)); continue }
            op.seq = log.count + 1
            append(op)
            acks.append(SyncAck(opId: op.opId, seq: op.seq))
            fresh.append(op)
        }
        sender.inbox.append(.ack(acks))
        broadcast(fresh, except: sender)
    }

    /// A write the server makes itself (the agent API, M8-4).
    func inject(_ ops: [SyncOp]) {
        var fresh: [SyncOp] = []
        for var op in ops {
            op.seq = log.count + 1
            append(op)
            fresh.append(op)
        }
        broadcast(fresh, except: nil)
    }

    private func broadcast(_ ops: [SyncOp], except: SimServerLink?) {
        guard !ops.isEmpty else { return }
        for l in links where l !== except && l.online { l.inbox.append(.ops(ops, head: log.count)) }
    }

    private func append(_ op: SyncOp) {
        log.append(op)
        seqByOpId[op.opId] = op.seq
        var e = entities[op.id] ?? Entity(entity: op.entity)
        // The Worker's `fold` (M9-c): a delete is a floor (fields older than it go); the entity is
        // deleted while no create newer than its last delete survives; newer fields stay, hidden.
        if op.fields["deleted"] == .bool(true) {
            let floor = max(e.clocks["deleted"] ?? "", op.hlc)
            e.clocks["deleted"] = floor
            for (k, c) in e.clocks where k != "deleted" && c < floor {
                e.clocks.removeValue(forKey: k)
                e.fields.removeValue(forKey: k)
            }
            e.deleted = e.fields["createdAt"] == nil
        } else {
            guard op.hlc > (e.clocks["deleted"] ?? "") else { return }
            for (k, v) in op.fields where e.clocks[k].map({ op.hlc > $0 }) ?? true {
                e.fields[k] = v
                e.clocks[k] = op.hlc
            }
            if e.deleted, op.fields["kind"] != nil, op.fields["createdAt"] != nil { e.deleted = false }
        }
        entities[op.id] = e
    }

    var snapshot: SyncSnapshot {
        SyncSnapshot(entities: entities.map { SyncSnapshot.Entity(entity: $0.value.entity, id: $0.key, fields: $0.value.fields,
                                                                   clocks: $0.value.clocks, deleted: $0.value.deleted) },
                     seq: log.count)
    }
}

/// One device's WebSocket to the server, as `SyncEngine` uses it: backlog on
/// connect, send once caught up (in-flight rows again after a reconnect),
/// acks remove outbox rows, a gap or a drop reconnects.
final class SimServerLink {
    let store: Store
    let server: SimServer
    private(set) var online = false
    var inbox: [ServerMessage] = []
    private(set) var outbound: [[SyncOp]] = []
    private var state = SyncState()
    private var caughtUp = false
    private var resendInFlight = true
    private var awaiting = Set<String>()
    /// An older build (before M9): its body ops carry no base and no lineage.
    var legacy = false

    init(store: Store, server: SimServer) {
        self.store = store
        self.server = server
        server.add(self)
    }

    func connect() async throws {
        guard !online else { return }
        if store.lastSeq == 0, !server.log.isEmpty {
            let snap = server.snapshot
            try await store.applySnapshot(snap.entities, seq: snap.seq)
        }
        online = true
        state = SyncState(lastSeq: store.lastSeq)
        caughtUp = false
        resendInFlight = true
        awaiting = []
        inbox = [.ops(server.log.filter { ($0.seq ?? 0) > state.lastSeq }, head: server.log.count)]
        outbound = []
    }

    func disconnect() {
        online = false
        inbox = []
        outbound = []
        caughtUp = false
    }

    var busy: Bool { online && (!inbox.isEmpty || !outbound.isEmpty) }

    /// The engine's send: unsent (and after a reconnect, in-flight) rows.
    func send() async throws {
        guard online, caughtUp else { return }
        let rows = store.pendingOps(includeInFlight: resendInFlight).filter { !awaiting.contains($0.opId) }
        resendInFlight = false
        guard !rows.isEmpty else { return }
        try await store.markSent(rows.map(\.opId))
        awaiting.formUnion(rows.map(\.opId))
        outbound.append(rows.map { row in
            var op = row.op
            if legacy { op.fields.removeValue(forKey: Page.bodyBaseField); op.fields.removeValue(forKey: BodyLineage.field) }
            return op
        })
    }

    /// Delivers the next frame device → server.
    func deliverUp() {
        guard online, !outbound.isEmpty else { return }
        server.push(outbound.removeFirst(), from: self)
    }

    /// Handles the next frame server → device.
    func deliverDown() async throws {
        guard online, !inbox.isEmpty else { return }
        let message = inbox.removeFirst()
        switch message {
        case .ops(_, let head):
            let fresh = state.apply(message)
            if !fresh.isEmpty || store.lastSeq != state.lastSeq {
                try await store.applyRemote(fresh, lastSeq: state.lastSeq)
            }
            if state.hasGap { disconnect(); try await connect(); return }
            if state.lastSeq >= head, !caughtUp {
                caughtUp = true
                try await send()
            }
        case .ack(let acks):
            for a in acks { awaiting.remove(a.opId) }
            try await store.acknowledge(acks)
            _ = state.apply(message)
            try await store.setLastSeq(state.lastSeq)
            if !store.pendingOps(includeInFlight: false, limit: 1).isEmpty { try await send() }
        case .reset, .error:
            break
        }
    }
}

/// Frames one way over a peer connection (a TCP stream: in order, lost when cut).
final class FrameQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [PeerFrame] = []
    private var up = true
    /// The last 64 `ops` frames that went through (a long fuzz run sends many), and how many ops in all.
    private(set) var sentOps: [[SyncOp]] = []
    private(set) var sentOpCount = 0

    func push(_ f: PeerFrame) -> Bool {
        lock.withLock {
            guard up else { return false }
            // A round trip through JSON, as on the wire.
            let wire = try! JSONDecoder().decode(PeerFrame.self, from: JSONEncoder().encode(f))
            frames.append(wire)
            if case .ops(let ops, _) = wire {
                sentOps.append(ops)
                if sentOps.count > 64 { sentOps.removeFirst() }
                sentOpCount += ops.count
            }
            return true
        }
    }
    func pop() -> PeerFrame? { lock.withLock { frames.isEmpty ? nil : frames.removeFirst() } }
    func cut() { lock.withLock { up = false; frames = [] } }
    var count: Int { lock.withLock { frames.count } }
}

/// A connection between two nearby devices, each end a real `PeerSession`.
final class SimPeerLink {
    let a: Store, b: Store
    private(set) var sa: PeerSession?, sb: PeerSession?
    private(set) var aToB = FrameQueue(), bToA = FrameQueue()
    var up: Bool { sa != nil }

    init(_ a: Store, _ b: Store) {
        self.a = a
        self.b = b
    }

    private static func hello(_ s: Store) -> PeerHello {
        var h = PeerHello(device: s.deviceId, serverDevice: nil, name: s.deviceId)
        h.lastSeq = s.lastSeq
        return h
    }

    func connect() async {
        guard !up else { return }
        let ab = FrameQueue(), ba = FrameQueue()
        aToB = ab
        bToA = ba
        let sa = PeerSession(store: a, peer: Self.hello(b), send: { ab.push($0) })
        let sb = PeerSession(store: b, peer: Self.hello(a), send: { ba.push($0) })
        self.sa = sa
        self.sb = sb
        await sa.start()
        await sb.start()
    }

    func cut() async {
        aToB.cut()
        bToA.cut()
        await sa?.close()
        await sb?.close()
        sa = nil
        sb = nil
    }

    var busy: Bool { up && (aToB.count > 0 || bToA.count > 0) }

    /// What a write triggers in `PeerSync` (after its short delay).
    func push() async {
        await sa?.push()
        await sb?.push()
    }

    /// Delivers the next frame in one direction (`toB`), or the other if that one is empty.
    func deliver(toB: Bool) async throws {
        guard let sa, let sb else { return }
        let (q, receiver) = (toB && aToB.count > 0) || bToA.count == 0 ? (aToB, sb) : (bToA, sa)
        guard let f = q.pop() else { return }
        try await receiver.receive(f)
    }
}

/// This process's physical footprint (what the system charges it: resident, compressed and
/// swapped), in bytes. The fuzz fails a seed whose run goes past `Fuzz.maxFootprint`.
func physFootprint() -> UInt64 {
    var info = rusage_info_v4()
    let kr = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return kr == 0 ? info.ri_phys_footprint : 0
}

extension Store {
    /// A scratch store on the simulated clock with a fixed device id.
    static func sim(_ device: String, clock: SimClock) throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-peer-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"), device: device, nowMs: clock.source)
    }

    /// Synced revisions of every page (uid → page and body).
    nonisolated func syncedRevisions() -> [String: (page: String, body: String, reason: String)] {
        let rows = (try? pool.read { db in try RevisionRow.fetchAll(db, sql: "SELECT * FROM revision WHERE uid IS NOT NULL") }) ?? []
        return Dictionary(rows.map { ($0.uid!, ($0.pageId, $0.body, $0.reason)) }, uniquingKeysWith: { a, _ in a })
    }

    nonisolated func allPages() -> [Page] {
        (try? pool.read { db in try Page.fetchAll(db, sql: "SELECT * FROM page ORDER BY id") }) ?? []
    }

    nonisolated func tombstones() -> Set<String> {
        Set((try? pool.read { db in try String.fetchAll(db, sql: "SELECT id FROM tombstone") }) ?? [])
    }

    nonisolated func revisionBodies(_ pageId: String) -> [String] {
        (try? pool.read { db in try String.fetchAll(db, sql: "SELECT body FROM revision WHERE pageId = ?", arguments: [pageId]) }) ?? []
    }
}
