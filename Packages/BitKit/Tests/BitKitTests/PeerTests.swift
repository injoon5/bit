import Foundation
import Testing
@testable import BitKit

/// Nearby: two stores exchanging peer frames, with the server in the
/// picture where it matters. Each test fails without the rule it names.
@Suite(.serialized) struct PeerTests {

    struct World {
        let clock = SimClock()
        let server = SimServer()
        let a: Store, b: Store
        let la: SimServerLink, lb: SimServerLink
        let peer: SimPeerLink

        init() throws {
            a = try .sim("aaaa0001", clock: clock)
            b = try .sim("bbbb0002", clock: clock)
            la = SimServerLink(store: a, server: server)
            lb = SimServerLink(store: b, server: server)
            peer = SimPeerLink(a, b)
        }

        func tick() { clock.advance(7) }

        /// Delivers everything on every open channel until nothing moves.
        func drain() async throws {
            for _ in 0..<500 {
                try await la.send()
                try await lb.send()
                await peer.push()
                guard la.busy || lb.busy || peer.busy else { return }
                la.deliverUp(); lb.deliverUp()
                try await la.deliverDown(); try await lb.deliverDown()
                try await peer.deliver(toB: true); try await peer.deliver(toB: false)
            }
            Issue.record("still busy after 500 rounds")
        }

        func online() async throws {
            try await la.connect()
            try await lb.connect()
        }
    }

    /// Concurrent edits while the server is away: different fields and the
    /// same body converge over the peer link, and text both already had (a
    /// line the other passed along) is kept once, not twice.
    @Test func concurrentEditsConverge() async throws {
        let w = try World()
        try await w.online()
        let page = try await w.a.createPage(body: "# Trip\nflights\nhotel")
        try await w.drain()
        w.la.disconnect(); w.lb.disconnect()
        await w.peer.connect()

        w.tick(); _ = try await w.a.updateBody(page.id, body: "# Trip\nflights\nhotel\npack shoes")
        try await w.drain()
        #expect(w.b.page(page.id)?.body == "# Trip\nflights\nhotel\npack shoes")

        // Both type at once at the end (both unsent: the server is away), and B changes the icon.
        w.tick(); _ = try await w.a.updateBody(page.id, body: "# Trip\nflights\nhotel\npack shoes\nbook train")
        w.tick(); _ = try await w.b.updateBody(page.id, body: "# Trip\nflights\nhotel\npack shoes\ncharger")
        w.tick(); try await w.b.setIcon(page.id, symbol: "airplane", color: nil)
        try await w.drain()
        let merged = "# Trip\nflights\nhotel\npack shoes\nbook train\ncharger"
        #expect(w.a.page(page.id)?.body == merged)
        #expect(w.b.page(page.id)?.body == merged)
        #expect(w.a.page(page.id)?.icon == "airplane")

        // The server comes back: nothing changes, everything agrees.
        try await w.online()
        try await w.drain()
        for s in [w.a, w.b] {
            #expect(s.page(page.id)?.body == merged)
            #expect(s.page(page.id)?.syncedBody == merged, "\(s.deviceId): \(String(describing: s.page(page.id)?.syncedBody)) server \(String(describing: w.server.entities[page.id]?.fields["body"]))")
            #expect(s.outboxCount == 0)
        }
        #expect(w.server.entities[page.id]?.fields["body"] == .string(merged))
    }

    /// A body a peer gave us, then edited here in the same paragraph: the server's later copy of
    /// the peer's op is a no-op (no merge, no revision, no new outbox op, no body change).
    /// Watermarks persist: after a reconnect only what changed since goes out, and nothing is
    /// offered back that the other device already has, nor what both got from the server.
    @Test func nothingComesBackTwice() async throws {
        do {
            let w = try World()
            try await w.online()
            let page = try await w.a.createPage(body: "# Notes\nmilk")
            try await w.drain()
            await w.peer.connect()
            try await w.drain()

            w.tick(); _ = try await w.a.updateBody(page.id, body: "# Notes\nmilk, eggs")
            try await w.la.send()
            w.la.deliverUp()                       // the server has A's op; its copy to B waits
            await w.peer.push()
            try await w.peer.deliver(toB: true)     // B gets it from A first
            #expect(w.b.page(page.id)?.body == "# Notes\nmilk, eggs")

            w.tick(); _ = try await w.b.updateBody(page.id, body: "# Notes\nmilk, eggs, bread")
            let before = w.b.pendingOps(includeInFlight: true)
            #expect(w.lb.inbox.count == 1)
            try await w.lb.deliverDown()            // now the server's copy of A's op
            #expect(w.b.page(page.id)?.body == "# Notes\nmilk, eggs, bread")
            #expect(w.b.revisions(page.id).filter { $0.reason == .sync }.isEmpty)
            #expect(w.b.pendingOps(includeInFlight: true) == before)
            #expect(w.b.page(page.id)?.syncedBody == "# Notes\nmilk, eggs")   // the server has A's now

            try await w.drain()
            for s in [w.a, w.b] {
                #expect(s.page(page.id)?.body == "# Notes\nmilk, eggs, bread")
                #expect(s.page(page.id)?.syncedBody == "# Notes\nmilk, eggs, bread")
                #expect(s.revisions(page.id).filter { $0.reason == .sync }.isEmpty)
                #expect(s.outboxCount == 0)
            }
        }
        do {
            do {
                let w = try World()
                var ids: [String] = []
                for i in 0..<20 { ids.append(try await w.a.createPage(body: "# Page \(i)\ntext").id) }
                await w.peer.connect()
                try await w.drain()
                #expect(w.b.allPages().count == 20)
                await w.peer.cut()

                w.tick(); _ = try await w.a.createPage(body: "# New one")
                w.tick(); _ = try await w.a.updateBody(ids[3], body: "# Page 3\nchanged")
                await w.peer.connect()
                try await w.drain()
                let sent = Set(w.peer.aToB.sentOps.flatMap { $0 }.map(\.id))
                #expect(sent.count == 2)
                #expect(sent.contains(ids[3]))
                // B's copies came from A: nothing goes back.
                #expect(w.peer.bToA.sentOps.isEmpty)
                #expect(w.b.page(ids[3])?.body == "# Page 3\nchanged")
            }
            do {
                let w = try World()
                try await w.online()
                // A page B made, which both have from an earlier connection (A's watermark covers it).
                await w.peer.connect()
                let page = try await w.b.createPage(body: "# Echo\none")
                try await w.drain()
                await w.peer.cut()
                await w.peer.connect()
                try await w.drain()
                func sent(_ q: FrameQueue) -> Int { q.sentOpCount }

                // Edits on A, one at a time, each delivered everywhere.
                let back = sent(w.peer.bToA)
                for i in 0..<5 {
                    w.tick(); _ = try await w.a.updateBody(page.id, body: "# Echo\none\nline \(i)")
                    w.tick(); try await w.a.setIcon(page.id, symbol: i % 2 == 0 ? "star" : "leaf", color: nil)
                    try await w.drain()
                }
                #expect(sent(w.peer.bToA) - back == 0, "B offered \(sent(w.peer.bToA) - back) ops back")

                // The peer link drops; both get C's edits... here, an agent's, from the server; then the
                // peers meet again: neither offers the other what the server gave both.
                await w.peer.cut()
                w.tick()
                let e = try #require(w.server.entities[page.id])
                w.server.inject([SyncOp(opId: "agent-1", entity: "page", id: page.id, fields: ["body": .string("# Echo\nfrom the server"),
                                                                                              BodyLineage.field: BodyLineage.encode(Fuzz.serverLineage(e))],
                                        hlc: HLC(wallMs: w.clock.now + 1_000, counter: 0, node: "agent-x"), device: "agent-x")])
                try await w.drain()
                #expect(w.a.page(page.id)?.body == "# Echo\nfrom the server" && w.b.page(page.id)?.body == "# Echo\nfrom the server")
                await w.peer.connect()
                try await w.drain()
                #expect(sent(w.peer.aToB) + sent(w.peer.bToA) == 0, "re-offered \(sent(w.peer.aToB)) + \(sent(w.peer.bToA)) ops")
            }
        }
    }

    /// A tombstone from a peer is final; an unsent edit to the deleted page
    /// survives as a new page; the server's copy of the tombstone changes nothing.
    @Test func peerTombstone() async throws {
        let w = try World()
        try await w.online()
        let gone = try await w.a.createPage(body: "# Old\nbye")
        let edited = try await w.a.createPage(body: "# Plans\ndraft")
        try await w.drain()
        w.lb.disconnect()
        await w.peer.connect()
        try await w.drain()

        w.tick(); _ = try await w.b.updateBody(edited.id, body: "# Plans\ndraft\nkeep this")
        w.tick(); try await w.a.deleteForever(gone.id)
        w.tick(); try await w.a.deleteForever(edited.id)
        try await w.la.send(); w.la.deliverUp()
        await w.peer.push()
        try await w.peer.deliver(toB: true)
        #expect(w.b.page(gone.id) == nil)
        #expect(w.b.page(edited.id) == nil)
        let recovered = w.b.allPages().first { $0.body.contains("keep this") }
        #expect(recovered != nil)
        let count = w.b.allPages().count

        try await w.lb.connect()
        try await w.drain()
        #expect(w.b.allPages().count == count)
        #expect(w.b.page(gone.id) == nil && w.a.page(gone.id) == nil)
        #expect(w.a.allPages().contains { $0.body.contains("keep this") })
        #expect(w.a.outboxCount == 0 && w.b.outboxCount == 0)
    }

    /// Both devices merge the same conflict (each had its edit unsent): the
    /// losing version is kept as a revision, once per device and once on the
    /// server, not once per merge.
    @Test func mergeLoserKeptOnce() async throws {
        let w = try World()
        try await w.online()
        let page = try await w.a.createPage(body: "# Draft\nThe first line")
        try await w.drain()
        w.la.disconnect(); w.lb.disconnect()

        w.tick(); _ = try await w.a.updateBody(page.id, body: "# Draft\nThe first line, from A")
        w.tick(); _ = try await w.b.updateBody(page.id, body: "# Draft\nThe first line, from B")
        await w.peer.connect()
        try await w.drain()
        for s in [w.a, w.b] {
            #expect(s.page(page.id)?.body == "# Draft\nThe first line, from B")
            #expect(s.revisions(page.id).filter { $0.reason == .sync }.map(\.body) == ["# Draft\nThe first line, from A"], "\(s.deviceId): \(s.revisions(page.id).map { ($0.body, $0.reason.rawValue) })")
        }
        try await w.online()
        try await w.drain()
        for s in [w.a, w.b] {
            #expect(s.revisions(page.id).filter { $0.reason == .sync }.map(\.body) == ["# Draft\nThe first line, from A"])
            #expect(s.outboxCount == 0)
        }
        #expect(w.server.entities.values.filter { $0.entity == "revision" }.count == 1)
    }

    /// A child whose parent comes in a later batch stays under it (a parent
    /// that hasn't arrived yet isn't a deleted one).
    @Test func childBeforeParentStaysNested() async throws {
        let w = try World()
        let parent = try await w.a.createPage(body: "# Parent")
        let child = try await w.a.createPage(body: "# Child", parentId: parent.id)
        // The parent changes last and is big: it travels in a batch of its own, after the child.
        w.tick(); _ = try await w.a.updateBody(parent.id, body: "# Parent\n" + String(repeating: "long line of text\n", count: 30_000))
        await w.peer.connect()
        try await w.drain()
        #expect(w.peer.aToB.sentOps.count >= 2)
        #expect(w.b.page(child.id)?.parentId == parent.id)
        #expect(w.b.outboxCount == 0)
    }
    /// A delete for good is a floor, the same rule on every device and the server. Today's
    /// note moved (newer by clock than a delete made elsewhere), deleted and made again: in
    /// whatever order the four ops arrive, the move survives the delete and the new create
    /// (it is the newest), and a property older than the delete is gone.
    @Test func deleteIsAFloorInAnyOrder() async throws {
        let id = PageID.daily("2026-12-01")
        func hlc(_ ms: UInt64, _ node: String) -> HLC { HLC(wallMs: 1_790_000_000_000 + ms, counter: 0, node: node) }
        func create(_ ms: UInt64, _ node: String) -> SyncOp {
            SyncOp(opId: "c\(ms)", entity: "page", id: id, fields: [
                "kind": .string("daily"), "createdAt": .number(Double(1_790_000_000_000 + ms)), "sortKey": .string("2026-12-01"),
                "dailyDate": .string("2026-12-01"), "body": .string("# Tuesday, December 1\n"), BodyLineage.field: .object([:]),
            ], hlc: hlc(ms, node), device: node)
        }
        let made = create(10, "aaaa0001")
        let tagged = SyncOp(opId: "p", entity: "page", id: id, fields: ["props.Status": .object(["type": .string("text"), "value": .string("old")])],
                            hlc: hlc(15, "aaaa0001"), device: "aaaa0001")
        let deleted = SyncOp(opId: "d", entity: "page", id: id, fields: ["deleted": .bool(true)], hlc: hlc(20, "bbbb0002"), device: "bbbb0002")
        let madeAgain = create(30, "bbbb0002")
        let moved = SyncOp(opId: "m", entity: "page", id: id, fields: ["sortKey": .string("moved")], hlc: hlc(40, "cccc0003"), device: "cccc0003")
        let server = SimServer()
        var seen: [(String?, PropValue?)] = []
        for order in [[made, tagged, moved, deleted, madeAgain], [made, tagged, deleted, madeAgain, moved], [made, tagged, deleted, moved, madeAgain]] {
            let store = try Store.sim("dddd0004", clock: SimClock())
            for op in order { try await store.applyRemote([op], lastSeq: nil) }
            seen.append((store.page(id)?.sortKey, store.page(id)?.props["Status"]))
        }
        server.inject([made, tagged, moved, deleted, madeAgain])
        #expect(seen.allSatisfy { $0.0 == "moved" && $0.1 == nil }, "\(seen)")
        #expect(server.entities[id]?.fields["sortKey"] == .string("moved") && server.entities[id]?.fields["props.Status"] == nil)
    }
}
