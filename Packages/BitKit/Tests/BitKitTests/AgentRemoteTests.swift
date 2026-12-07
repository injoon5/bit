import Foundation
import Testing
import Synchronization
@testable import BitKit

/// A remote agent's write through the real Worker: two sync engines against `wrangler dev`, an
/// agent token, one device's clock running ahead. Opt-in, since it needs the local Worker (never
/// a deployed one: it signs in with DEV_AUTH):
///
///     cd Server && npx wrangler dev --port 8787
///     cd Packages/BitKit && BIT_WRANGLER=http://127.0.0.1:8787 swift test --filter AgentRemoteTests
///
/// Each device has its own clock that starts at a fixed point and moves 1 ms per read, a fixed
/// device id, and seeded page ids, and every step waits for the state it needs (the Worker's
/// broadcast can land after an engine reports idle) instead of a fixed number of rounds.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BIT_WRANGLER"] != nil))
struct AgentRemoteTests {

    let base = URL(string: ProcessInfo.processInfo.environment["BIT_WRANGLER"] ?? "http://127.0.0.1:8787")!

    /// A store clock that only moves when read.
    final class TestClock: Sendable {
        private let ms: Mutex<UInt64>
        init(start: UInt64) { ms = Mutex(start) }
        var source: @Sendable () -> UInt64 { { self.ms.withLock { $0 += 1; return $0 } } }
    }

    struct Device {
        let store: Store
        let engine: SyncEngine
        let token: String
    }

    private func json(_ method: String, _ path: String, token: String?, body: [String: Any]? = nil,
                      query: [URLQueryItem] = []) async throws -> (Int, Any?) {
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query }
        var r = URLRequest(url: c.url!)
        r.httpMethod = method
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, try? JSONSerialization.jsonObject(with: data))
    }

    /// A device signed in to the local Worker, its clock `ahead` ms past the wall clock at the start.
    private func device(_ name: String, id: String, ahead: UInt64 = 0) async throws -> Device {
        precondition(["127.0.0.1", "localhost"].contains(base.host() ?? ""), "only against wrangler dev")
        var c = URLComponents(url: base.appendingPathComponent("api/auth/device"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "format", value: "json")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        let token = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["token"] as? String)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bit-agent-\(UUID().uuidString)/bit.sqlite")
        let clock = TestClock(start: UInt64(Date().timeIntervalSince1970 * 1000) + ahead)
        let store = try Store(url: url, device: id, nowMs: clock.source)
        let engine = SyncEngine(store: store, transport: HTTPSyncTransport(base: base, token: token), sendDelay: .milliseconds(10), initialBackoff: 0.05)
        return Device(store: store, engine: engine, token: token)
    }

    /// Starts the engines and waits until each is connected, caught up and has sent everything.
    private func settle(_ devices: [Device]) async -> Bool {
        for d in devices { await d.engine.start() }
        for d in devices where !(await d.engine.waitUntilIdle(timeout: .seconds(30))) { return false }
        return true
    }

    /// Waits up to 30 s for `condition`.
    private func until(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    /// An agent's body edit reaches both devices once each: the one whose clock runs ahead takes
    /// it (the Worker stamps after the clock it replaces), the one offline with an unsent edit
    /// merges it per paragraph, and the body before it is a revision on both (reason `agent`),
    /// so Revert To undoes it anywhere.
    @Test func remoteAgentWriteAppliedOnceOnTwoDevices() async throws {
        try await PageID.$testBytes.withValue(PageID.SeededBytes(seed: 1)) {
            let mac = try await device("mac (ahead)", id: "aaaa0001", ahead: 600_000)
            let phone = try await device("phone", id: "bbbb0002")
            let page = try await mac.store.createPage(body: "# Plan\none\ntwo\nthree\n")
            try #require(await settle([mac, phone]))
            try #require(await until { phone.store.page(page.id)?.body == "# Plan\none\ntwo\nthree\n" })

            // The phone goes offline and edits the last paragraph; the Mac edits the first (its clock 10 minutes ahead).
            await phone.engine.stop()
            try await phone.store.updateBody(page.id, body: "# Plan\none\ntwo\nTHREE (phone)\n")
            try await mac.store.updateBody(page.id, body: "# Plan\nONE (mac)\ntwo\nthree\n")
            try #require(await settle([mac]))

            // The agent reads and rewrites the middle paragraph.
            let (_, headBefore) = try await json("GET", "api/ops", token: mac.token, query: [URLQueryItem(name: "since", value: "999999999")])
            let head = (headBefore as? [String: Any])?["head"] as? Int ?? 0
            let (_, minted) = try await json("POST", "api/agents", token: mac.token, body: ["name": "Remote Test", "scope": "write"])
            let agent = try #require((minted as? [String: Any])?["token"] as? String)
            let (readStatus, read) = try await json("POST", "api/agent/read_page", token: agent, body: ["id": page.id])
            let readPage = try #require(read as? [String: Any], "read_page answered \(readStatus): \(String(describing: read))")
            let before = try #require(readPage["body"] as? String)
            #expect(before == "# Plan\nONE (mac)\ntwo\nthree\n")
            let (status, answer) = try await json("POST", "api/agent/update_page", token: agent,
                                                  body: ["id": page.id, "body": "# Plan\nONE (mac)\ntwo, said the agent\nthree\n",
                                                         "baseUpdated": readPage["updated"] as Any])
            #expect(status == 200, "update_page answered \(status): \(String(describing: answer))")

            // The Mac takes it on its own (its newer-looking clock doesn't win over the agent's later write)…
            let fromAgent = "# Plan\nONE (mac)\ntwo, said the agent\nthree\n"
            #expect(await until { mac.store.page(page.id)?.body == fromAgent }, "Mac: \(String(describing: mac.store.page(page.id)?.body))")
            // …and the phone, back online, merges it with its unsent edit.
            let merged = "# Plan\nONE (mac)\ntwo, said the agent\nTHREE (phone)\n"
            try #require(await settle([mac, phone]))
            for d in [mac, phone] {
                let kept = { d.store.revisions(page.id).filter { $0.reason == .agent } }
                #expect(await until { d.store.page(page.id)?.body == merged && kept().count == 1 },
                        "\(d.store.deviceId): \(String(describing: d.store.page(page.id)?.body)), \(kept().count) agent revisions")
                #expect(kept().first?.body == before)
            }

            // Once: the Worker logged one body op from the agent, and a reconnect applies nothing again.
            let (_, ops) = try await json("GET", "api/ops", token: mac.token, query: [URLQueryItem(name: "since", value: String(head))])
            let agentOps = ((ops as? [String: Any])?["ops"] as? [[String: Any]] ?? [])
                .filter { ($0["device"] as? String) == "agent-remote-test" && ($0["id"] as? String) == page.id }
            #expect(agentOps.count == 1)
            await phone.engine.stop()
            try await phone.store.setLastSeq(0)
            try #require(await settle([phone]))
            #expect(phone.store.page(page.id)?.body == merged)
            #expect(phone.store.revisions(page.id).filter { $0.reason == .agent }.count == 1)
            await mac.engine.stop()
            await phone.engine.stop()
        }
    }

    /// A remote agent's burst of changes keeps one revision on every device, the body from
    /// before it, as a local agent's does; your edit in between starts a new one.
    @Test func remoteAgentBurstKeepsOneRevision() async throws {
        try await PageID.$testBytes.withValue(PageID.SeededBytes(seed: 2)) {
            let mac = try await device("mac", id: "aaaa0003")
            let page = try await mac.store.createPage(body: "# Log\nyours\n")
            try #require(await settle([mac]))
            let (_, minted) = try await json("POST", "api/agents", token: mac.token, body: ["name": "Burst Test", "scope": "write"])
            let agent = try #require((minted as? [String: Any])?["token"] as? String)
            func append(_ text: String) async throws {
                let (status, answer) = try await json("POST", "api/agent/update_page", token: agent, body: ["id": page.id, "append": text])
                #expect(status == 200, "update_page answered \(status): \(String(describing: answer))")
            }
            let kept = { mac.store.revisions(page.id).filter { $0.reason == .agent }.map(\.body) }
            for n in 1...5 { try await append("line \(n)") }
            #expect(await until { mac.store.page(page.id)?.body.hasSuffix("line 5\n") == true && !kept().isEmpty })
            #expect(kept() == ["# Log\nyours\n"])

            let yours = try #require(mac.store.page(page.id)).body + "and you\n"
            try await mac.store.updateBody(page.id, body: yours)
            try #require(await settle([mac]))
            try await append("after you")
            try await append("and on")
            #expect(await until { mac.store.page(page.id)?.body == yours + "after you\nand on\n" && kept().count == 2 })
            #expect(kept() == [yours, "# Log\nyours\n"])
            await mac.engine.stop()
        }
    }
}
