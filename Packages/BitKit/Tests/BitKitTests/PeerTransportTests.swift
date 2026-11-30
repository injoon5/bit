import Foundation
import Testing
@testable import BitKit

/// The Network.framework transport on loopback (M9-6): TLS with the vault's
/// peer key. The right key connects and a page goes across; a wrong key
/// can't connect, so nothing does.
@Suite(.serialized) struct PeerTransportTests {

    private func store(_ device: String) throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-peernet-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"), device: device, nowMs: nil)
    }

    private func sync(_ s: Store, key: Data, pushDelay: Duration = .milliseconds(20)) -> PeerSync {
        PeerSync(store: s, config: .init(serviceType: PeerSync.testServiceType, vault: "test-vault", key: key,
                                         hello: PeerHello(device: s.deviceId, serverDevice: nil, name: s.deviceId)),
                 pushDelay: pushDelay)
    }

    private func pair(keyA: Data, keyB: Data, pushDelay: Duration = .milliseconds(20)) async throws -> (Store, Store, PeerSync, PeerSync) {
        let a = try store("a0000001"), b = try store("b0000002")
        let pa = sync(a, key: keyA, pushDelay: pushDelay), pb = sync(b, key: keyB)
        let port = try #require(await pb.startLoopback())
        await pa.dialLoopback(port)
        return (a, b, pa, pb)
    }

    @Test func rightKeySyncs() async throws {
        let key = Data((0..<32).map { UInt8($0) })
        let (a, b, pa, pb) = try await pair(keyA: key, keyB: key)
        let page = try await a.createPage(body: "# Over the air\nhello")
        var got: Page?
        for _ in 0..<300 where got == nil {
            got = b.page(page.id)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(got?.body == "# Over the air\nhello")
        #expect(await pa.peers.map(\.device) == ["b0000002"])
        await pa.stop(); await pb.stop()
    }

    /// The iPhone leaving the foreground (M9-1): a write made just before is
    /// on the other device once `flush` returns, without waiting `pushDelay`.
    @Test func flushDeliversBeforeStop() async throws {
        let key = Data((0..<32).map { UInt8($0) })
        let (a, b, pa, pb) = try await pair(keyA: key, keyB: key, pushDelay: .seconds(30))
        for _ in 0..<300 where await pa.peers.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let page = try await a.createPage(body: "# Leaving\nlast words")
        #expect(await pa.flush(timeout: .seconds(5)))
        #expect(b.page(page.id)?.body == "# Leaving\nlast words")
        await pa.stop(); await pb.stop()
    }

    @Test func wrongKeyCantConnect() async throws {
        let (a, b, pa, pb) = try await pair(keyA: Data(repeating: 1, count: 32), keyB: Data(repeating: 2, count: 32))
        let page = try await a.createPage(body: "# Secret")
        try await Task.sleep(for: .milliseconds(800))
        #expect(b.page(page.id) == nil)
        #expect(await pa.peers.isEmpty)
        #expect(await pb.peers.isEmpty)
        await pa.stop(); await pb.stop()
    }

    /// M9-c: an attachment comes from a connected device without waiting for the server to fail
    /// (before: server first, ~2 s with it unreachable), and from the server at once when the
    /// device says it doesn't have it.
    @Test func blobFromThePeerFirst() async throws {
        let clock = ContinuousClock()
        let unreachable: @Sendable () async -> Bool = { try? await Task.sleep(for: .seconds(2)); return false }
        var start = clock.now
        #expect(await BlobFetch.fetch(peer: { try? await Task.sleep(for: .milliseconds(50)); return true }, server: unreachable))
        let fromPeer = clock.now - start
        #expect(fromPeer < .milliseconds(500), "\(fromPeer)")

        start = clock.now
        #expect(await BlobFetch.fetch(peer: { false }, server: { try? await Task.sleep(for: .milliseconds(50)); return true }))
        let fromServer = clock.now - start
        #expect(fromServer < .milliseconds(300), "\(fromServer)")
        #expect(await !BlobFetch.fetch(peer: { false }, server: { false }))
    }
}
