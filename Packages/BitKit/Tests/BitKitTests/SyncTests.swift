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
        state.enqueue(op(0, device: "mac"))
        #expect(state.apply(.ops([op(11)], head: 11)).map(\.seq) == [11])
        #expect(state.lastSeq == 11)

        // Our op got seq 13; 12 (someone else's) hasn't arrived yet.
        _ = state.apply(.ack([SyncAck(opId: "op0", seq: 13)]))
        #expect(state.pending.isEmpty)
        #expect(state.lastSeq == 11 && state.hasGap)

        // 12 arrives late; duplicates and stale ops are ignored.
        #expect(state.apply(.ops([op(12), op(11)], head: 13)).map(\.seq) == [12])
        #expect(state.lastSeq == 13 && !state.hasGap)
        #expect(state.apply(.ops([op(13)], head: 13)).isEmpty)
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
