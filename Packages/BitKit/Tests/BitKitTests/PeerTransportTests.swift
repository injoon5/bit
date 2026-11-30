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

    private func sync(_ s: Store, key: Data) -> PeerSync {
        PeerSync(store: s, config: .init(serviceType: PeerSync.testServiceType, vault: "test-vault", key: key,
                                         hello: PeerHello(device: s.deviceId, serverDevice: nil, name: s.deviceId)),
                 pushDelay: .milliseconds(20))
    }

    private func pair(keyA: Data, keyB: Data) async throws -> (Store, Store, PeerSync, PeerSync) {
        let a = try store("a0000001"), b = try store("b0000002")
        let pa = sync(a, key: keyA), pb = sync(b, key: keyB)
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

    @Test func wrongKeyCantConnect() async throws {
        let (a, b, pa, pb) = try await pair(keyA: Data(repeating: 1, count: 32), keyB: Data(repeating: 2, count: 32))
        let page = try await a.createPage(body: "# Secret")
        try await Task.sleep(for: .milliseconds(800))
        #expect(b.page(page.id) == nil)
        #expect(await pa.peers.isEmpty)
        #expect(await pb.peers.isEmpty)
        await pa.stop(); await pb.stop()
    }
}
