import Foundation
import Testing
@testable import BitKit

/// A remote agent's write (M8-4, M8-5, M8-7) through the real Worker: two
/// sync engines against `wrangler dev`, an agent token, one device's clock
/// running ahead. Opt-in, since it needs the local Worker (never a deployed
/// one: it signs in with DEV_AUTH):
///
///     cd Server && npx wrangler dev --port 8787
///     cd Packages/BitKit && BIT_WRANGLER=http://127.0.0.1:8787 swift test --filter AgentRemoteTests
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["BIT_WRANGLER"] != nil))
struct AgentRemoteTests {

    let base = URL(string: ProcessInfo.processInfo.environment["BIT_WRANGLER"] ?? "http://127.0.0.1:8787")!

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

    /// A device signed in to the local Worker; `clockAhead`: its clock runs that far ahead of the wall.
    private func device(_ name: String, clockAhead: TimeInterval = 0) async throws -> Device {
        precondition(!base.absoluteString.contains("ij5.dev"), "only against wrangler dev")
        var c = URLComponents(url: base.appendingPathComponent("api/auth/device"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "format", value: "json")]
        let (data, _) = try await URLSession.shared.data(from: c.url!)
        let token = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["token"] as? String)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bit-agent-\(UUID().uuidString)/bit.sqlite")
        if clockAhead > 0 {
            // A store remembers its clock (meta `hlc`); one that ran ahead keeps stamping from there.
            let s = try Store(url: url)
            s.setMeta("hlc", HLC(wallMs: UInt64((Date().timeIntervalSince1970 + clockAhead) * 1000), counter: 0, node: s.deviceId).description)
        }
        let store = try Store(url: url)
        let engine = SyncEngine(store: store, transport: HTTPSyncTransport(base: base, token: token), sendDelay: .milliseconds(10), initialBackoff: 0.05)
        return Device(store: store, engine: engine, token: token)
    }

    private func settle(_ devices: [Device]) async {
        for _ in 0..<4 {
            for d in devices { await d.engine.start() }
            for d in devices { _ = await d.engine.waitUntilIdle(timeout: .seconds(10)) }
            try? await Task.sleep(for: .milliseconds(300))
            if devices.allSatisfy({ $0.store.outboxCount == 0 }) { break }
        }
        for d in devices { _ = await d.engine.waitUntilIdle(timeout: .seconds(10)) }
    }

    /// An agent's body edit reaches both devices once each: the one whose
    /// clock runs ahead takes it (the Worker stamps after the clock it
    /// replaces), the one offline with an unsent edit merges it per
    /// paragraph (M2), and the body before it is a revision on both
    /// (reason `agent`, M8-5), so Revert To undoes it anywhere.
    @Test func remoteAgentWriteAppliedOnceOnTwoDevices() async throws {
        let mac = try await device("mac (ahead)", clockAhead: 600)
        let phone = try await device("phone")
        let stamp = UUID().uuidString.prefix(8)
        let page = try await mac.store.createPage(body: "# Plan \(stamp)\none\ntwo\nthree\n")
        await settle([mac, phone])
        #expect(phone.store.page(page.id)?.body == "# Plan \(stamp)\none\ntwo\nthree\n")

        // The phone goes offline and edits the last paragraph; the Mac edits the first (its clock 10 minutes ahead).
        await phone.engine.stop()
        try await phone.store.updateBody(page.id, body: "# Plan \(stamp)\none\ntwo\nTHREE (phone)\n")
        try await mac.store.updateBody(page.id, body: "# Plan \(stamp)\nONE (mac)\ntwo\nthree\n")
        await settle([mac])

        // The agent reads and rewrites the middle paragraph.
        let (_, headBefore) = try await json("GET", "api/ops", token: mac.token, query: [URLQueryItem(name: "since", value: "999999999")])
        let head = (headBefore as? [String: Any])?["head"] as? Int ?? 0
        let (_, minted) = try await json("POST", "api/agents", token: mac.token, body: ["name": "Remote Test", "scope": "write"])
        let agent = try #require((minted as? [String: Any])?["token"] as? String)
        let (_, read) = try await json("POST", "api/agent/read_page", token: agent, body: ["id": page.id])
        let readPage = try #require(read as? [String: Any])
        let before = try #require(readPage["body"] as? String)
        #expect(before == "# Plan \(stamp)\nONE (mac)\ntwo\nthree\n")
        let (status, _) = try await json("POST", "api/agent/update_page", token: agent,
                                         body: ["id": page.id, "body": "# Plan \(stamp)\nONE (mac)\ntwo, said the agent\nthree\n",
                                                "baseUpdated": readPage["updated"] as Any])
        #expect(status == 200)

        // The Mac takes it on its own (its newer-looking clock doesn't win over the agent's later write)…
        await settle([mac])
        #expect(mac.store.page(page.id)?.body == "# Plan \(stamp)\nONE (mac)\ntwo, said the agent\nthree\n")
        // …and the phone, back online, merges it with its unsent edit.
        await settle([mac, phone])
        let merged = "# Plan \(stamp)\nONE (mac)\ntwo, said the agent\nTHREE (phone)\n"
        #expect(mac.store.page(page.id)?.body == merged)
        #expect(phone.store.page(page.id)?.body == merged)
        for d in [mac, phone] {
            let kept = d.store.revisions(page.id).filter { $0.reason.rawValue == "agent" }
            #expect(kept.count == 1)
            #expect(kept.first?.body == before)
        }

        // Once: the Worker logged one body op from the agent, and a reconnect applies nothing again.
        let (_, ops) = try await json("GET", "api/ops", token: mac.token, query: [URLQueryItem(name: "since", value: String(head))])
        let agentOps = ((ops as? [String: Any])?["ops"] as? [[String: Any]] ?? [])
            .filter { ($0["device"] as? String) == "agent-remote-test" && ($0["id"] as? String) == page.id }
        #expect(agentOps.count == 1)
        await phone.engine.stop()
        try await phone.store.setLastSeq(0)
        await settle([phone])
        #expect(phone.store.page(page.id)?.body == merged)
        #expect(phone.store.revisions(page.id).filter { $0.reason.rawValue == "agent" }.count == 1)
        await mac.engine.stop()
        await phone.engine.stop()
    }

    /// asks-3: a remote agent's burst of changes keeps one revision on every device, the body from
    /// before it, as a local agent's does; your edit in between starts a new one.
    @Test func remoteAgentBurstKeepsOneRevision() async throws {
        let mac = try await device("mac")
        let stamp = UUID().uuidString.prefix(8)
        let page = try await mac.store.createPage(body: "# Log \(stamp)\nyours\n")
        await settle([mac])
        let (_, minted) = try await json("POST", "api/agents", token: mac.token, body: ["name": "Burst Test", "scope": "write"])
        let agent = try #require((minted as? [String: Any])?["token"] as? String)
        func append(_ text: String) async throws {
            let (status, _) = try await json("POST", "api/agent/update_page", token: agent, body: ["id": page.id, "append": text])
            #expect(status == 200)
        }
        for n in 1...5 { try await append("line \(n)") }
        await settle([mac])
        var kept = mac.store.revisions(page.id).filter { $0.reason == .agent }
        #expect(kept.map(\.body) == ["# Log \(stamp)\nyours\n"])

        let yours = try #require(mac.store.page(page.id)).body + "and you\n"
        try await mac.store.updateBody(page.id, body: yours)
        await settle([mac])
        try await append("after you")
        try await append("and on")
        await settle([mac])
        kept = mac.store.revisions(page.id).filter { $0.reason == .agent }
        #expect(kept.map(\.body) == [yours, "# Log \(stamp)\nyours\n"])
        #expect(mac.store.page(page.id)?.body == yours + "after you\nand on\n")
        await mac.engine.stop()
    }
}
