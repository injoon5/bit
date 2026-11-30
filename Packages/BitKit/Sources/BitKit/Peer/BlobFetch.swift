import Foundation

/// Where an attachment this device lacks comes from (M9-c): a connected nearby device first
/// (it answers in milliseconds on the local network and has what it just added before the
/// server does), the server a beat later, or at once if the device says it doesn't have it.
/// The first that has it wins; the other's answer is ignored. Before, the server was asked
/// first, and with it unreachable a nearby image waited for that request to fail (~2 s).
public enum BlobFetch {

    /// True once the attachment is here. `peer` nil: no device is connected.
    public static func fetch(peer: (@Sendable () async -> Bool)?, server: @escaping @Sendable () async -> Bool,
                             serverAfter: Duration = .milliseconds(400)) async -> Bool {
        guard let peer else { return await server() }
        let race = Race()
        return await withCheckedContinuation { cont in
            Task { await race.begin(cont) }
            Task { await race.peer(await peer()) }
            Task {
                await race.wait(serverAfter)
                guard await race.wantsServer else { return }
                await race.server(await server())
            }
        }
    }

    private actor Race {
        private var cont: CheckedContinuation<Bool, Never>?
        private var result: Bool?
        private var peerSaidNo = false, serverSaidNo = false
        private var beat: Task<Void, Never>?

        func begin(_ c: CheckedContinuation<Bool, Never>) {
            if let result { c.resume(returning: result) } else { cont = c }
        }

        private func finish(_ ok: Bool) {
            guard result == nil else { return }
            result = ok
            cont?.resume(returning: ok)
            cont = nil
            beat?.cancel()
        }

        func peer(_ ok: Bool) {
            if ok { finish(true); return }
            peerSaidNo = true
            beat?.cancel()
            if serverSaidNo { finish(false) }
        }

        func server(_ ok: Bool) {
            if ok { finish(true); return }
            serverSaidNo = true
            if peerSaidNo { finish(false) }
        }

        /// The beat before the server is asked; cut short when the device says no.
        func wait(_ d: Duration) async {
            guard result == nil, !peerSaidNo else { return }
            let t = Task { _ = try? await Task.sleep(for: d) }
            beat = t
            await t.value
        }

        var wantsServer: Bool { result == nil }
    }
}
