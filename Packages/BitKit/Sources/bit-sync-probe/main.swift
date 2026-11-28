import Foundation
import BitKit

// M0 server spike probe. Start the server (`cd Server && npm run dev`), then:
//   swift run bit-sync-probe [ws://127.0.0.1:8787]
// Two devices connect, push, receive each other's ops with server-assigned
// seqs, a duplicate is deduped, and a third device catches up from a backlog.

let base = URL(string: CommandLine.arguments.dropFirst().first ?? "ws://127.0.0.1:8787")!
let http = URL(string: base.absoluteString.replacingOccurrences(of: "ws", with: "http", options: .anchored))!

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "  ✓ \(what)" : "  ✗ \(what)")
    if !ok { failures += 1 }
}

/// Collects messages from a socket in the background.
actor Inbox {
    private(set) var messages: [ServerMessage] = []
    func add(_ m: ServerMessage) { messages.append(m) }
    func ops() -> [SyncOp] { messages.flatMap { if case .ops(let o, _) = $0 { return o } else { return [] } } }
    func acks() -> [SyncAck] { messages.flatMap { if case .ack(let a) = $0 { return a } else { return [] } } }
    func waitForOps(_ n: Int, timeout: Duration = .seconds(5)) async -> [SyncOp] {
        let deadline = ContinuousClock.now + timeout
        while ops().count < n, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
        return ops()
    }
    func waitForAcks(_ n: Int, timeout: Duration = .seconds(5)) async -> [SyncAck] {
        let deadline = ContinuousClock.now + timeout
        while acks().count < n, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(2)) }
        return acks()
    }
}

func connect(since: Int) async -> (SyncSocket, Inbox) {
    let socket = SyncSocket(base: base, since: since)
    let inbox = Inbox()
    await socket.connect()
    Task { for await m in socket.messages { await inbox.add(m) } }
    return (socket, inbox)
}

func head() async throws -> Int {
    let (data, _) = try await URLSession.shared.data(from: http.appendingPathComponent("api/ops").appending(queryItems: [.init(name: "since", value: "999999999")]))
    struct R: Decodable { let head: Int }
    return try JSONDecoder().decode(R.self, from: data).head
}

print("bit sync probe → \(base)")
let h0 = try await head()
print("head before: \(h0)")

var clockA = HybridClock(node: "mac")
var clockB = HybridClock(node: "iphone")
let (a, inboxA) = await connect(since: h0)
let (b, inboxB) = await connect(since: h0)
_ = await inboxA.waitForOps(0)
try await Task.sleep(for: .milliseconds(200))   // both connected, backlogs (empty) received

print("1. A pushes 3 ops")
let pageId = UUID().uuidString
let opsA = (1...3).map { i in
    SyncOp(entity: "page", id: pageId, fields: ["body": .string("# Title\nline \(i) 한글")], hlc: clockA.tick(), device: "mac")
}
try await a.push(opsA)
let acksA = await inboxA.waitForAcks(3)
check(acksA.count == 3, "A got 3 acks")
check(acksA.map(\.seq) == [h0 + 1, h0 + 2, h0 + 3], "seqs are \(h0 + 1)…\(h0 + 3) in push order (got \(acksA.map(\.seq)))")
let gotB = await inboxB.waitForOps(3)
check(gotB.map(\.opId) == opsA.map(\.opId), "B received A's ops in order")
check(gotB.compactMap(\.seq) == acksA.map(\.seq), "B sees the same seqs")
check(await inboxA.ops().isEmpty, "A is not echoed its own ops")

print("2. A re-sends op 1 (lost ack)")
try await a.push([opsA[0]])
let acks2 = await inboxA.waitForAcks(4)
check(acks2.last?.seq == h0 + 1, "duplicate acked with its original seq")
try await Task.sleep(for: .milliseconds(300))
check(await inboxB.ops().count == 3, "duplicate not re-broadcast")

print("3. B pushes; A merges with SyncState")
if let remote = gotB.last.flatMap({ HLC($0.hlc) }) { clockB.receive(remote) }
let opB = SyncOp(entity: "page", id: pageId, fields: ["title": .string("From iPhone")], hlc: clockB.tick(), device: "iphone")
try await b.push([opB])
let gotA = await inboxA.waitForOps(1)
var stateA = SyncState(lastSeq: h0)
for m in await inboxA.messages { _ = stateA.apply(m) }
check(gotA.first?.opId == opB.opId && gotA.first?.seq == h0 + 4, "A received B's op as seq \(h0 + 4)")
check(stateA.lastSeq == h0 + 4 && !stateA.hasGap, "A's SyncState is contiguous up to \(h0 + 4)")
check(HLC(opB.hlc)! > HLC(opsA[2].hlc)!, "B's HLC orders after the A ops it had seen")

print("4. C connects later with ?since=\(h0)")
let (c, inboxC) = await connect(since: h0)
let backlog = await inboxC.waitForOps(4)
check(backlog.compactMap(\.seq) == [h0 + 1, h0 + 2, h0 + 3, h0 + 4], "C's backlog is the 4 ops in seq order")
let (data, _) = try await URLSession.shared.data(from: http.appendingPathComponent("api/ops").appending(queryItems: [.init(name: "since", value: String(h0))]))
struct OpsResponse: Decodable { let ops: [SyncOp]; let head: Int }
let rest = try JSONDecoder().decode(OpsResponse.self, from: data)
check(rest.ops.count == 4 && rest.head == h0 + 4, "GET /api/ops?since= returns the same 4 ops")

print("5. Latency: 100 single-op pushes from A")
var ackMs: [Double] = []
var fanoutMs: [Double] = []
for i in 0..<100 {
    let op = SyncOp(entity: "page", id: pageId, fields: ["n": .number(Double(i))], hlc: clockA.tick(), device: "mac")
    let ackCount = await inboxA.acks().count
    let opsB = await inboxB.ops().count
    let t0 = ContinuousClock.now
    try await a.push([op])
    _ = await inboxA.waitForAcks(ackCount + 1)
    ackMs.append(Double((ContinuousClock.now - t0).components.attoseconds) / 1e15)
    _ = await inboxB.waitForOps(opsB + 1)
    fanoutMs.append(Double((ContinuousClock.now - t0).components.attoseconds) / 1e15)
}
func p(_ a: [Double], _ q: Double) -> String { String(format: "%.2f", a.sorted()[min(a.count - 1, Int(Double(a.count) * q))]) }
print("  push→ack     p50 \(p(ackMs, 0.5)) ms  p95 \(p(ackMs, 0.95)) ms")
print("  push→other   p50 \(p(fanoutMs, 0.5)) ms  p95 \(p(fanoutMs, 0.95)) ms")

await a.close(); await b.close(); await c.close()
print(failures == 0 ? "PASS" : "FAIL (\(failures))")
exit(failures == 0 ? 0 : 1)
