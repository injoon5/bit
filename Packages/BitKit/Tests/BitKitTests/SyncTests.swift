import Foundation
import Testing
@testable import BitKit

@Suite struct SyncTests {

    private func op(_ seq: Int, device: String = "iphone") -> SyncOp {
        var o = SyncOp(opId: "op\(seq)", entity: "page", id: "p", fields: [:],
                       hlc: HLC(wallMs: 1, counter: 0, node: device), device: device)
        o.seq = seq
        return o
    }

    /// Acks for our own ops and broadcasts of others' ops interleave; lastSeq
    /// must only advance over a contiguous run, and a missing seq is a gap.
    @Test func lastSeqIsContiguousAcrossAcksAndBroadcasts() {
        var state = SyncState(lastSeq: 10)
        #expect(state.apply(.ops([op(11)], head: 11)).map(\.seq) == [11])
        #expect(state.lastSeq == 11)

        // Our op got seq 13; 12 (someone else's) hasn't arrived yet.
        _ = state.apply(.ack([SyncAck(opId: "op0", seq: 13)]))
        #expect(state.lastSeq == 11 && state.hasGap)

        // 12 arrives late; duplicates and stale ops are ignored.
        #expect(state.apply(.ops([op(12), op(11)], head: 13)).map(\.seq) == [12])
        #expect(state.lastSeq == 13 && !state.hasGap)
        #expect(state.apply(.ops([op(13)], head: 13)).isEmpty)
    }

    /// One entity that can't be stored or read never stops a sync (soak). A vault where a script
    /// had written several pages for one day stopped every new device: each first sync threw
    /// `UNIQUE constraint failed: page.dailyDate` and started over, forever. Now the day's own
    /// page keeps the day and the others become notes (text kept, sent as local edits so the
    /// server and the other devices agree), an entity this version can't read is parked, and
    /// the rest arrives. A live op that can't be applied is parked too, and the log moves on.
    @Test func syncGetsPastABadEntity() async throws {
        let day = "2026-12-01", own = PageID.daily(day), t0: UInt64 = 1_790_000_000_000
        func entity(_ id: String, _ kind: String, _ body: String, at ms: UInt64, day: String? = nil) -> JSONValue {
            var fields: [String: JSONValue] = ["kind": .string(kind), "createdAt": .number(Double(t0 + ms)),
                                               "sortKey": .string(day ?? "a0"), "body": .string(body)]
            if let day { fields["dailyDate"] = .string(day) }
            let clock = HLC(wallMs: t0 + ms, counter: 0, node: "script").description
            return .object(["entity": .string("page"), "id": .string(id), "fields": .object(fields),
                            "clocks": .object(fields.mapValues { _ in .string(clock) }), "deleted": .bool(false)])
        }
        let json: JSONValue = .object(["seq": .number(9), "entities": .array([
            entity("fold-a", "daily", "# Tuesday\n\nfrom a script\n", at: 1, day: day),   // before the day's own page
            entity(own, "daily", "# Tuesday\n\nmine\n", at: 2, day: day),
            entity("fold-0", "daily", "# Tuesday\n\nanother\n", at: 3, day: day),       // after it
            entity("n1", "note", "# Plans\n", at: 4),
            .object(["entity": .string("page"), "id": .string("n2"), "fields": .string("?")]),   // can't be read
        ])])
        let snap = try JSONDecoder().decode(SyncSnapshot.self, from: JSONEncoder().encode(json))
        let store = try Store.sim("aaaa0001", clock: SimClock())
        try await store.applySnapshot(snap.entities, seq: snap.seq, unreadable: snap.unreadable)

        #expect(store.lastSeq == 9)
        #expect(store.page(own)?.dailyDate == day && store.page(own)?.body == "# Tuesday\n\nmine\n")
        for (id, text) in [("fold-a", "from a script"), ("fold-0", "another")] {
            let p = try #require(store.page(id))
            #expect(p.kind == .note && p.dailyDate == nil && p.parentId == nil && p.body.contains(text))
            #expect(store.pendingOps(includeInFlight: true).contains {
                $0.entityId == id && $0.fields["kind"] == .string("note") && $0.fields["dailyDate"] == .null
            })
        }
        #expect(store.page("n1") != nil)
        #expect(store.parkedCount == 1)

        // Live: a revision op without its body is parked; the page op after it still lands.
        func live(_ seq: Int, _ entity: String, _ id: String, _ fields: [String: JSONValue]) -> SyncOp {
            var op = SyncOp(entity: entity, id: id, fields: fields, hlc: HLC(wallMs: t0 + 10 + UInt64(seq), counter: 0, node: "mac"), device: "mac")
            op.seq = seq
            return op
        }
        try await store.applyRemote([live(10, "revision", "r1", ["pageId": .string("n1")]),
                                     live(11, "page", "n1", ["body": .string("# Plans\n\nmore\n")])], lastSeq: 11)
        #expect(store.lastSeq == 11 && store.page("n1")?.body == "# Plans\n\nmore\n")
        #expect(store.parkedCount == 2)
    }

    /// Agents on two devices that edit the same version keep the body before their edits once,
    /// not twice (soak: two identical "before the agent's edit" entries in Revert To).
    @Test func agentsEditingOneVersionKeepItOnce() async throws {
        let clock = SimClock()
        let a = try Store.sim("aaaa0001", clock: clock), b = try Store.sim("bbbb0002", clock: clock)
        func deliver(_ from: Store, to: Store) async throws {
            let rows = from.pendingOps(includeInFlight: true, limit: 1_000)
            try await from.acknowledge(rows.map { SyncAck(opId: $0.opId, seq: 1) })
            try await to.applyRemote(rows.map(\.op), lastSeq: nil)
        }
        let page = try await a.createPage(title: "Plan", body: "# Plan\n\nfirst\n")
        try await deliver(a, to: b)
        clock.advance(1_000)
        for (s, line) in [(a, "from a"), (b, "from b")] {
            try await Store.$agent.withValue("claude") {
                _ = try await s.modify(page.id) { p, tx in p.setBody(p.body + line + "\n", now: tx.now) }
            }
        }
        try await deliver(a, to: b)
        try await deliver(b, to: a)
        for s in [a, b] {
            #expect(s.revisionBodies(page.id).filter { $0 == "# Plan\n\nfirst\n" }.count == 1)
        }
        // The Worker names the ones its agents keep the same way (`agentRevisionId`).
        #expect(PageID.agentRevision(pageId: "page", body: "# Plan\n\nfirst\n") == "b2681b92-4f78-51cc-8471-e1b204bd52f4")
    }

    @Test func hybridClockOrdersAfterRemoteAndSortsAsString() {
        var mac = HybridClock(node: "mac")
        var phone = HybridClock(node: "iphone")
        let a = mac.tick(now: 1_000)
        // The phone's wall clock is behind; receiving `a` still moves it past `a`.
        phone.receive(a, now: 500)
        let b = phone.tick(now: 600)
        #expect(b > a)
        #expect(b.description > a.description)               // lexical order == clock order
        #expect(HLC(b.description) == b)
        // Same wall time: the counter breaks the tie.
        let c = mac.tick(now: 1_000)
        #expect(c > a && c.counter == a.counter + 1)
    }
}
