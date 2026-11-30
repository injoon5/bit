import Foundation
import QuartzCore
import Testing
@testable import BitKit

/// The optimization audit's sync timings (research/perf), opt-in: `BIT_PERF=1 swift test --filter SyncPerfTests`.
/// Not tests of behaviour (they only check that everything arrived): wall times and the
/// footprint growth of applying a 5,000-op backlog, bootstrapping from a 5,000-page
/// snapshot, and a peer exchange of 1,000 changed pages. Prints `SYNCPERF` lines.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BIT_PERF"] != nil))
struct SyncPerfTests {
    static let pages = Int(ProcessInfo.processInfo.environment["BIT_PERF_PAGES"] ?? "") ?? 5_000

    static func report(_ name: String, _ ms: Double, _ extra: String = "") {
        FileHandle.standardError.write(Data("SYNCPERF \(name) \(String(format: "%.0f", ms)) ms \(extra)\n".utf8))
    }

    static func mb(_ bytes: UInt64) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    /// A source store with `pages` pages of a few lines each (and its outbox of ops).
    static func source(_ clock: SimClock) async throws -> Store {
        let a = try Store.sim("aaaa0001", clock: clock)
        // Under 50 folders, as a real vault is (one parent of 5,000 grows sort keys to ~800 characters).
        var folders: [String] = []
        for f in 0..<50 { folders.append(try await a.createPage(title: "Folder \(f)").id) }
        for i in 0..<pages {
            clock.advance(3)
            if i % 1_000 == 0 { report("seed.progress", 0, "\(i)") }
            _ = try await a.createPage(body: "# Page \(i)\nA paragraph of text for page \(i), with a few words.\n오늘의 기록 \(i).\n- [ ] Task \(i)\n",
                                       parentId: folders[i % folders.count])
        }
        return a
    }

    @Test func backlogSnapshotAndPeers() async throws {
        let clock = SimClock()
        let t0 = CACurrentMediaTime()
        let a = try await Self.source(clock)
        Self.report("seed.createPages", (CACurrentMediaTime() - t0) * 1000, "pages=\(Self.pages)")

        // The ops the server would hold, numbered.
        var ops: [SyncOp] = []
        while true {
            let rows = a.pendingOps(includeInFlight: false, limit: 1_000)
            if rows.isEmpty { break }
            try await a.markSent(rows.map(\.opId))
            ops += rows.map(\.op)
        }
        for i in ops.indices { ops[i].seq = i + 1 }

        // 1. A backlog: a device that was away applies every op, in the server's pages of 1,000.
        let b = try Store.sim("bbbb0002", clock: clock)
        let f0 = physFootprint()
        let t1 = CACurrentMediaTime()
        for start in stride(from: 0, to: ops.count, by: 1_000) {
            let chunk = Array(ops[start..<min(ops.count, start + 1_000)])
            _ = try await b.applyRemote(chunk, lastSeq: chunk.last?.seq)
        }
        Self.report("backlog.apply", (CACurrentMediaTime() - t1) * 1000,
                    "ops=\(ops.count) footprintGrowth=\(Self.mb(physFootprint() &- f0))")
        #expect(b.summaries().count == a.summaries().count)

        // 2. A snapshot: a new device bootstraps from the server's per-field state.
        let server = SimServer()
        let link = SimServerLink(store: a, server: server)
        _ = link
        server.inject(ops)
        let snap = server.snapshot
        let c = try Store.sim("cccc0003", clock: clock)
        let f1 = physFootprint()
        let t2 = CACurrentMediaTime()
        try await c.applySnapshot(snap.entities, seq: snap.seq)
        Self.report("snapshot.apply", (CACurrentMediaTime() - t2) * 1000,
                    "entities=\(snap.entities.count) footprintGrowth=\(Self.mb(physFootprint() &- f1))")
        #expect(c.summaries().count == a.summaries().count)
        let t3 = CACurrentMediaTime()
        let json = try JSONEncoder().encode(snap)
        _ = try JSONDecoder().decode(SyncSnapshot.self, from: json)
        Self.report("snapshot.jsonRoundTrip", (CACurrentMediaTime() - t3) * 1000, "bytes=\(json.count)")

        // 3. Peers: B (caught up) and A meet after A changed 1,000 pages.
        let peer = SimPeerLink(a, b)
        await peer.connect()
        for _ in 0..<10_000 {
            await peer.push()
            guard peer.busy else { break }
            try await peer.deliver(toB: true)
            try await peer.deliver(toB: false)
        }
        let changed = a.summaries().filter { $0.title.hasPrefix("Page ") }.prefix(1_000)
        for s in changed {
            clock.advance(3)
            _ = try await a.updateBody(s.id, body: "# \(s.title)\nChanged while apart.\n")
        }
        let f2 = physFootprint()
        let t4 = CACurrentMediaTime()
        var frames = 0
        for _ in 0..<100_000 {
            await peer.push()
            guard peer.busy else { break }
            try await peer.deliver(toB: true)
            try await peer.deliver(toB: false)
            frames += 1
        }
        Self.report("peer.exchange1000", (CACurrentMediaTime() - t4) * 1000,
                    "rounds=\(frames) opsSent=\(peer.aToB.sentOpCount) footprintGrowth=\(Self.mb(physFootprint() &- f2))")
        #expect(b.page(changed.first!.id)?.body == "# \(changed.first!.title)\nChanged while apart.\n")
        Self.report("footprint.end", 0, Self.mb(physFootprint()))
    }
}
