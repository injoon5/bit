import Foundation
import Testing
@testable import BitKit

/// Sync setup without Access: pairing links, the local-only Nearby key, the
/// server's protocol version, and moving a store into a new vault.
@Suite(.serialized) struct SetupTests {

    // MARK: Pairing links

    @Test func pairingLinksRoundTrip() throws {
        let server = PairingLink.server(URL(string: "https://bit-server.you.workers.dev")!, code: "7Q4K-M2XD-9TPA-XYZ1")
        #expect(PairingLink(server.url.absoluteString) == server)
        #expect(server.url.absoluteString.hasPrefix("bit://pair?server="))

        let vault = LocalVault.make()
        let local = PairingLink.local(secret: vault.secret, name: "Injoon’s Mac & co")
        #expect(PairingLink(local.url.absoluteString) == local)
        // Pasted with whitespace around it, as a copied link often is.
        #expect(PairingLink("  \(local.url.absoluteString)\n") == local)

        // Not a pairing link: another scheme, a short secret, a server that isn't http(s), nothing.
        #expect(PairingLink("https://pair?server=https://x.dev&code=A") == nil)
        #expect(PairingLink("bit://pair?secret=AAAA") == nil)
        #expect(PairingLink("bit://pair?server=javascript:alert(1)&code=A") == nil)
        #expect(PairingLink("bit://pair?server=https://x.dev") == nil)
        #expect(PairingLink("7Q4K-M2XD-9TPA") == nil)
        // Plain http only to this machine or the local network.
        #expect(PairingLink("bit://pair?server=http://evil.example&code=A") == nil)
        #expect(PairingLink("bit://pair?server=http://203.0.113.9:8787&code=A") == nil)
        for local in ["http://127.0.0.1:8787", "http://192.168.1.20:8787", "http://10.0.0.2", "http://172.20.1.1",
                      "http://nas.local:8787", "http://localhost:8787", "http://[::1]:8787"] {
            #expect(PairingLink("bit://pair?server=\(local)&code=A") != nil, "\(local)")
        }
        #expect(PairingLink("bit://pair?server=http://172.32.0.1&code=A") == nil)
    }

    // MARK: Local only

    /// Both devices derive the same vault id and key from the shared secret; another secret gives
    /// others; the secret itself is never what is advertised or used as the key.
    @Test func localVaultDerivesTheNearbyKey() throws {
        let a = LocalVault.make()
        let b = LocalVault(secret: a.secret)
        #expect(a.secret.count == 32)
        #expect(a.key == b.key && a.vault == b.vault)
        #expect(a.key.count == 32)
        #expect(a.key != a.secret)
        #expect(a.vault.hasPrefix("local-") && !a.vault.contains(a.secret.base64URL))
        let other = LocalVault.make()
        #expect(other.key != a.key && other.vault != a.vault)
        // Fixed vector: a change to the derivation would strand every paired device.
        let fixed = LocalVault(secret: Data(repeating: 7, count: 32))
        #expect(fixed.vault == LocalVault(secret: Data(repeating: 7, count: 32)).vault)
        #expect(fixed.key.base64EncodedString() == Self.fixedKey)
        #expect(fixed.vault == Self.fixedVault)
    }

    static let fixedKey = "HOInh8k8mBjBm1RlE1v6sAfzIW+24GzNTC7R9QiFgxA="
    static let fixedVault = "local-a839df7fa5995a3e38bc28d12cb29392"

    // MARK: Server info

    @Test func serverInfoReadsTheHealthAnswer() throws {
        let setup = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"ok":true,"protocol":2,"features":["pairing"],"auth":"setup","claimed":true}"#.utf8))
        #expect(setup.protocol == 2 && setup.auth == .setup && setup.claimed)
        let access = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"ok":true,"protocol":2,"auth":"access"}"#.utf8))
        #expect(access.protocol == 2 && access.auth == .access && !access.claimed)
        // An auth this build doesn't know: treated as a web sign-in, not a failure.
        let odd = try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"protocol":9,"auth":"invite"}"#.utf8))
        #expect(odd.protocol == 9 && odd.auth == .access)
        // No protocol: not a server this build syncs with.
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ServerInfo.self, from: Data(#"{"ok":true,"features":["blobs"]}"#.utf8)) }
        #expect(SyncProtocol.minimum == 2, "today's Workers speak 2 (Server/src/setup.ts PROTOCOL)")
    }

    private func store() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-setup-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    private func settle(_ pairs: [(Store, SyncEngine)]) async {
        for _ in 0..<4 {
            for (_, e) in pairs { await e.start() }
            for (_, e) in pairs { _ = await e.waitUntilIdle(timeout: .seconds(5)) }
            try? await Task.sleep(for: .milliseconds(80))
            if pairs.allSatisfy({ $0.0.outboxCount == 0 }) { break }
        }
    }

    /// A server older than this build needs: nothing is sent or received, the edit waits, and
    /// the app hears so; once the server is updated, the same engine resumes on its own.
    @Test func tooOldServerWaitsThenResumes() async throws {
        let vault = FakeVault()
        await vault.setProtocol(1)
        let a = try store()
        let engine = SyncEngine(store: a, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05, minimumProtocol: 2)
        let heard = Heard()
        await engine.setOnServerTooOld { v in heard.add(v) }
        let page = try await a.createPage(title: "Waits")
        await engine.start()
        #expect(await engine.waitUntilIdle(timeout: .milliseconds(400)) == false)
        #expect(await vault.log.isEmpty)
        #expect(a.outboxCount > 0)
        #expect(heard.values.first == .some(1))

        await vault.setProtocol(2)
        await engine.reconnectNow()
        #expect(await engine.waitUntilIdle(timeout: .seconds(5)))
        #expect(await vault.log.contains { $0.id == page.id })
        #expect(a.outboxCount == 0)
        #expect(heard.values.last == .some(nil))
        await engine.stop()
    }

    final class Heard: @unchecked Sendable {
        private let lock = NSLock()
        private var _values: [Int?] = []
        func add(_ v: Int?) { lock.withLock { _values.append(v) } }
        var values: [Int?] { lock.withLock { _values } }
    }

    // MARK: Moving modes

    /// Local only → a server: two devices paired by Nearby each hold pages the other made. The
    /// first to join a vault uploads its whole store (the other device's pages too, which were
    /// never in its outbox); a new device on the vault gets everything; the second joins later
    /// and all three converge with no duplicates and nothing left to send.
    @Test func localOnlyStoreUploadsWholeIntoANewVault() async throws {
        let a = try store(), b = try store()
        let pa = try await a.createPage(title: "From A", body: "# From A\nfirst")
        let pb = try await b.createPage(title: "From B", body: "# From B\nsecond")
        let gone = try await b.createPage(title: "Gone")
        try await b.trash(gone.id)
        // Nearby, both ways.
        try await b.applyPeer(a.peerChanges(after: 0, for: b.deviceId).ops, from: a.deviceId)
        try await a.applyPeer(b.peerChanges(after: 0, for: a.deviceId).ops, from: b.deviceId)
        #expect(a.page(pb.id)?.body == "# From B\nsecond" && b.page(pa.id)?.body == "# From A\nfirst")

        let vault = FakeVault()
        await vault.setProtocol(2)
        let queued = try await a.prepareForNewVault()
        #expect(queued >= 3)
        let ea = SyncEngine(store: a, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, ea)])
        #expect(a.outboxCount == 0)

        let c = try store()
        let ec = SyncEngine(store: c, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(c, ec)])
        #expect(c.page(pa.id)?.body == "# From A\nfirst")
        #expect(c.page(pb.id)?.body == "# From B\nsecond", "B's page came through A's upload")

        // B moves to the same vault later, with an edit made meanwhile.
        try await b.updateBody(pb.id, body: "# From B\nsecond, edited")
        try await b.prepareForNewVault()
        let eb = SyncEngine(store: b, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, ea), (b, eb), (c, ec)])
        for s in [a, b, c] {
            #expect(s.page(pb.id)?.body == "# From B\nsecond, edited")
            #expect(s.page(pa.id)?.body == "# From A\nfirst")
            #expect(s.outboxCount == 0)
        }
        #expect(Set(a.pagesForExport().map(\.id)) == Set(c.pagesForExport().map(\.id)))
        #expect(Set(b.pagesForExport().map(\.id)) == Set(c.pagesForExport().map(\.id)))
        for e in [ea, eb, ec] { await e.stop() }
    }

    /// Joining a vault that already has this store's notes (signing in again, a device re-added
    /// after Remove) adds nothing to its log: the upload's op ids are the same each time.
    @Test func joiningTheSameVaultAgainAddsNothing() async throws {
        let vault = FakeVault()
        await vault.setProtocol(2)
        let a = try store()
        _ = try await a.createPage(title: "One", body: "# One\nbody")
        let gone = try await a.createPage(title: "Gone")
        try await a.trash(gone.id)
        try await a.prepareForNewVault()
        let ea = SyncEngine(store: a, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, ea)])
        await ea.stop()
        let first = await vault.log.count
        #expect(first > 0)

        try await a.forgetVault()
        #expect(try await a.prepareForNewVault() > 0)
        // Twice before a connect: queued once.
        #expect(try await a.prepareForNewVault() == 0)
        await settle([(a, ea)])
        #expect(a.outboxCount == 0)
        #expect(await vault.log.count == first)
        await ea.stop()
    }

    /// A store moving from one server to another sends its attachments to the new vault too, and
    /// its share pages count as not published there.
    @Test func attachmentsReachANewVault() async throws {
        let old = FakeVault(), new = FakeVault()
        let a = try store()
        let png = Data((0..<4096).map { UInt8($0 % 13) })
        let markdown = try await a.addBlob(png, mime: "image/png", name: "pic")
        _ = try await a.createPage(title: "Pic", body: "# Pic\n\(markdown)\n")
        let sha = Store.sha256(png)
        let e1 = SyncEngine(store: a, transport: old, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, e1)])
        try await waitFor { await old.hasBlob(sha) }
        await e1.stop()
        a.setMeta(ShareSync.metaKey("page"), "slug|1|live")

        try await a.prepareForNewVault()
        #expect(a.meta(ShareSync.metaKey("page")) == nil)
        let e2 = SyncEngine(store: a, transport: new, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, e2)])
        try await waitFor { await new.hasBlob(sha) }
        #expect(await new.hasBlob(sha))
        await e2.stop()
    }

    private func waitFor(_ condition: () async -> Bool) async throws {
        for _ in 0..<40 where !(await condition()) { try await Task.sleep(for: .milliseconds(50)) }
    }

    // MARK: Joining and leaving (VaultMove)

    final class Events: @unchecked Sendable {
        private let lock = NSLock()
        private var _list: [String] = []
        func add(_ e: String) { lock.withLock { _list.append(e) } }
        var list: [String] { lock.withLock { _list } }
    }

    static let newServer = URL(string: "https://new.example")!

    /// A code that doesn't work (used, expired, no network) changes nothing: the device stays
    /// signed in to its server, which is never told to revoke it.
    @MainActor @Test func aBadCodeLeavesTheOldSignIn() async throws {
        let a = try store()
        _ = try await a.createPage(title: "Here")
        a.setMeta("syncServer", "https://old.example")
        let before = a.outboxCount
        let events = Events()
        await #expect(throws: HTTPSyncTransport.RedeemError.self) {
            try await VaultMove.join(store: a, server: Self.newServer, addressKey: "syncServer",
                                     redeem: { events.add("redeem"); throw HTTPSyncTransport.RedeemError(status: 403, message: "used") },
                                     keep: { _ in events.add("keep") }, leaveOld: { events.add("leaveOld") })
        }
        #expect(events.list == ["redeem"])
        #expect(a.meta("syncServer") == "https://old.example")
        #expect(a.outboxCount == before)
    }

    /// A store that can't be written after the server spent the code: the token is kept, the
    /// recovery code comes back with the error, the old address and outbox stay, and the old
    /// server is not left.
    @MainActor @Test func aFailedJoinKeepsTheTokenAndTheRecoveryCode() async throws {
        let a = try store()
        _ = try await a.createPage(title: "Here")
        a.setMeta("syncServer", "https://old.example")
        try await a.pool.write { db in
            try db.execute(sql: "CREATE TEMP TRIGGER full BEFORE INSERT ON main.outbox BEGIN SELECT RAISE(ABORT, 'disk full'); END")
        }
        let before = a.outboxCount
        let events = Events()
        do {
            try await VaultMove.join(store: a, server: Self.newServer, addressKey: "syncServer",
                                     redeem: { .init(device: "d2", token: "t2", recovery: "RCVR-CODE") },
                                     keep: { r in events.add("keep \(r.token)") }, leaveOld: { events.add("leaveOld") })
            Issue.record("the join should fail")
        } catch let e as VaultMove.JoinFailed {
            #expect(e.recovery == "RCVR-CODE")
        }
        #expect(events.list == ["keep t2"])
        #expect(a.meta("syncServer") == "https://old.example")
        #expect(a.outboxCount == before)
    }

    /// A join that works: token kept, store queued and the address switched, then the old server
    /// left, and the recovery code returned.
    @MainActor @Test func aJoinSwitchesLastAndLeavesTheOldServerAfter() async throws {
        let a = try store()
        _ = try await a.createPage(title: "Here")
        a.setMeta("syncServer", "https://old.example")
        let events = Events()
        let r = try await VaultMove.join(store: a, server: Self.newServer, addressKey: "syncServer",
                                         redeem: { events.add("redeem"); return .init(device: "d2", token: "t2", recovery: "RCVR") },
                                         keep: { _ in events.add("keep \(a.meta("syncServer") ?? "")") },
                                         leaveOld: { events.add("leaveOld \(a.meta("syncServer") ?? "")") })
        #expect(r.recovery == "RCVR")
        #expect(events.list == ["redeem", "keep https://old.example", "leaveOld https://new.example"])
        #expect(a.outboxCount > 0)
    }

    /// A sign-out (or a revocation heard from an old engine) that finds another sign-in in place
    /// once sync has stopped leaves that one alone.
    @MainActor @Test func leavingSkipsASignInThatReplacedIt() async throws {
        let a = try store()
        var current = "t1"
        let mine = current
        let events = Events()
        let left = await VaultMove.leave(store: a, isCurrent: { current == mine },
                                         stop: { current = "t2" }, forget: { events.add("forget") })
        #expect(!left && events.list.isEmpty && current == "t2")
        let again = await VaultMove.leave(store: a, isCurrent: { current == "t2" }, stop: {}, forget: { events.add("forget") })
        #expect(again && events.list == ["forget"])
    }

    // MARK: Redeem over HTTP

    /// `POST /api/redeem` with JSON and a request id; a lost reply is retried once with the same id.
    @Test func redeemRetriesALostReplyWithTheSameRequest() async throws {
        let stub = StubHTTP.session { n, request, body in
            if n == 0 { throw URLError(.networkConnectionLost) }
            return (200, #"{"device":"d","token":"t","recovery":"R"}"#)
        }
        let r = try await HTTPSyncTransport.redeem(base: Self.newServer, code: "C", name: "Phone", session: stub)
        #expect(r == .init(device: "d", token: "t", recovery: "R"))
        let seen = StubHTTP.seen
        #expect(seen.count == 2)
        #expect(seen.allSatisfy { $0.path == "/api/redeem" && $0.contentType == "application/json" })
        let ids = seen.map { $0.body["request"] ?? "" }
        #expect(ids[0] == ids[1] && ids[0].count >= 16 && ids[0].count <= 64)
        #expect(ids[0].allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        #expect(seen[0].body["code"] == "C" && seen[0].body["name"] == "Phone")
    }

    /// No `/api/redeem` there (404): not a bit server, asked once.
    @Test func redeemWithoutTheRouteIsNotABitServer() async throws {
        let none = StubHTTP.session { _, _, _ in (404, "Not found") }
        await #expect(throws: SetupServerError.notABitServer) {
            try await HTTPSyncTransport.redeem(base: Self.newServer, code: "C", name: "Mac", session: none)
        }
        #expect(StubHTTP.seen.map(\.path) == ["/api/redeem"])
    }

    /// A sign-in page (Cloudflare Access answers 200 with HTML) isn't "couldn't reach"; a JSON
    /// error is the server's words.
    @Test func redeemTellsASignInPageFromAnError() async throws {
        let page = StubHTTP.session { _, _, _ in (200, "<html>Sign in</html>") }
        await #expect(throws: SetupServerError.notABitServer) {
            try await HTTPSyncTransport.redeem(base: Self.newServer, code: "C", name: "Mac", session: page)
        }
        await #expect(throws: SetupServerError.notABitServer) {
            try await HTTPSyncTransport.serverInfo(base: Self.newServer, session: page)
        }
        let used = StubHTTP.session { _, _, _ in (403, #"{"error":"That code isn’t valid."}"#) }
        await #expect(throws: HTTPSyncTransport.RedeemError(status: 403, message: "That code isn’t valid.")) {
            try await HTTPSyncTransport.redeem(base: Self.newServer, code: "C", name: "Mac", session: used)
        }
        #expect(StubHTTP.seen.count == 1, "an HTTP error isn't retried")
    }

    /// Signing out keeps every note and unsent edit; the next vault starts from its snapshot.
    @Test func signingOutKeepsTheNotes() async throws {
        let vault = FakeVault()
        let a = try store()
        let page = try await a.createPage(title: "Kept")
        let ea = SyncEngine(store: a, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05)
        await settle([(a, ea)])
        #expect(a.lastSeq > 0)
        await ea.stop()
        try await a.updateBody(page.id, body: "# Kept\nunsent")
        try await a.forgetVault()
        #expect(a.lastSeq == 0)
        #expect(a.page(page.id)?.body == "# Kept\nunsent")
        #expect(a.outboxCount > 0)
    }
}

/// A URLSession whose replies come from a closure: (attempt number, request, JSON body) → (status, body).
final class StubHTTP: URLProtocol, @unchecked Sendable {
    struct Seen: Sendable { var path: String; var contentType: String?; var body: [String: String] }
    typealias Handler = @Sendable (Int, URLRequest, [String: String]) throws -> (Int, String)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?
    nonisolated(unsafe) private static var _seen: [Seen] = []
    static var seen: [Seen] { lock.withLock { _seen } }

    /// A new session; what it sent so far is cleared. Tests using it run one at a time (the suite is serialized).
    static func session(_ handler: @escaping Handler) -> URLSession {
        lock.withLock { self.handler = handler; _seen = [] }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubHTTP.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
        }
        let body = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        let (n, handler) = Self.lock.withLock { () -> (Int, Handler?) in
            let n = Self._seen.count
            Self._seen.append(Seen(path: request.url?.path ?? "", contentType: request.value(forHTTPHeaderField: "Content-Type"), body: body))
            return (n, Self.handler)
        }
        do {
            guard let handler else { throw URLError(.unknown) }
            let (status, text) = try handler(n, request, body)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
