import Foundation
import Network
import CryptoKit
import GRDB

/// Nearby (M9-1, M9-2): finds this vault's other devices on the same network
/// (or none: AWDL) and keeps one connection to each, running a `PeerSession`
/// on it. Network.framework only. Nothing shows in the UI (§0.3).
///
/// - **Discovery**: Bonjour `_bit-peer._tcp` (a test store uses its own type,
///   so it never even sees a real device), peer to peer included. The service
///   is named by the device id; its TXT record carries only a hash of the
///   vault id (`h`) and the device id (`d`), so other vaults' devices are
///   skipped without connecting.
/// - **One connection per pair**: the device with the lower id dials; an
///   accidental second connection is closed (the lower id's dial is kept).
/// - **Who may talk**: TLS with the vault's peer key as the pre-shared key
///   (ECDHE-PSK, so a recorded session can't be read later even with the
///   key). A device that isn't signed in to the vault can't connect or read.
///   Network.framework offers external pre-shared keys only with TLS 1.2
///   (checked on macOS 27: a TLS 1.3 PSK handshake fails), so it is 1.2 with
///   `TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256`.
/// - **Framing**: a 4-byte big-endian length, then one JSON `PeerFrame`.
/// - **Idle**: only the listener and the browser run; frames move only after a
///   write (throttled to `pushDelay`) or when a device appears. A dropped
///   connection is dialed again with backoff (1 s … 60 s) while the device is
///   still being advertised.
/// - **Local network permission** denied (or anything else failing): it
///   stops quietly; the server still syncs everything.
public actor PeerSync {

    public struct Config: Sendable {
        /// `_bit-peer._tcp`, or `_bit-peer-test._tcp` for a scratch store.
        public var serviceType: String
        /// The vault's id (from `GET /api/peer-key`); only its hash is advertised.
        public var vault: String
        /// The vault's 32-byte peer key.
        public var key: Data
        /// Who this device is (`device` must be the store's device id).
        public var hello: PeerHello

        public init(serviceType: String, vault: String, key: Data, hello: PeerHello) {
            self.serviceType = serviceType
            self.vault = vault
            self.key = key
            self.hello = hello
        }
    }

    /// A connected device.
    public struct Peer: Sendable, Hashable {
        public let device: String
        public let serverDevice: String?
        public let name: String
    }

    public static let serviceType = "_bit-peer._tcp"
    public static let testServiceType = "_bit-peer-test._tcp"

    private let store: Store
    private var config: Config
    /// How long writes settle before they are offered to peers.
    let pushDelay: Duration
    private let queue = DispatchQueue(label: "dev.ij5.bit.peers")
    private var running = false
    private var listener: NWListener?
    private var browser: NWBrowser?
    /// Advertised devices of this vault, by device id.
    private var seen: [String: NWEndpoint] = [:]
    private var links: [String: Link] = [:]
    private var pending: [ObjectIdentifier: NWConnection] = [:]
    private var backoff: [String: Double] = [:]
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var observation: AnyDatabaseCancellable?
    private var pushTask: Task<Void, Never>?
    private var onPeersChanged: (@Sendable ([Peer]) -> Void)?
    private var onOpen: (@Sendable (Peer, String, Int?) -> Void)?
    private var log: (@Sendable (String) -> Void)?

    private final class Link: Sendable {
        let connection: NWConnection
        let session: PeerSession
        let peer: Peer
        /// The lower device id dialed this one (kept if two connections race).
        let dialedByLower: Bool
        init(connection: NWConnection, session: PeerSession, peer: Peer, dialedByLower: Bool) {
            self.connection = connection
            self.session = session
            self.peer = peer
            self.dialedByLower = dialedByLower
        }
    }

    public init(store: Store, config: Config, pushDelay: Duration = .milliseconds(250)) {
        self.store = store
        self.config = config
        self.pushDelay = pushDelay
    }

    public func setOnPeersChanged(_ handler: @escaping @Sendable ([Peer]) -> Void) { onPeersChanged = handler }
    /// An `open` signal from a device (M9-4): its page id and caret line.
    public func setOnOpen(_ handler: @escaping @Sendable (Peer, String, Int?) -> Void) { onOpen = handler }
    /// A device connected, or one reaches the server (it has more of its log): a good moment for
    /// the sync engine to try the server now (M9-c).
    private var onServerHint: (@Sendable () -> Void)?
    public func setOnServerHint(_ handler: @escaping @Sendable () -> Void) { onServerHint = handler }
    public func setLog(_ handler: @escaping @Sendable (String) -> Void) { log = handler }

    /// A new key or vault (rotated after a revoke): reconnects with it.
    public func update(_ config: Config) {
        guard config.key != self.config.key || config.vault != self.config.vault || config.serviceType != self.config.serviceType else {
            self.config = config
            return
        }
        let wasRunning = running
        stop()
        self.config = config
        if wasRunning { start() }
    }

    public var peers: [Peer] { links.values.map(\.peer).sorted { $0.name < $1.name } }

    // MARK: - Lifecycle

    /// Advertises, browses and connects (idempotent).
    public func start() {
        guard !running else { return }
        running = true
        log?("peers: started as \(config.hello.device) on \(config.serviceType)")
        startListener(advertise: true)
        startBrowser()
        observeChanges()
    }

    /// Stops everything (sleep, background, sign-out). Watermarks stay.
    public func stop() {
        guard running else { return }
        running = false
        listener?.cancel(); listener = nil
        browser?.cancel(); browser = nil
        observation?.cancel(); observation = nil
        pushTask?.cancel(); pushTask = nil
        for t in retryTasks.values { t.cancel() }
        retryTasks = [:]
        for c in pending.values { c.cancel() }
        pending = [:]
        let closing = links.values
        links = [:]
        seen = [:]
        for l in closing {
            l.connection.cancel()
            Task { await l.session.close() }
        }
        if !closing.isEmpty { peersChanged() }
    }

    /// Tests: listens on a loopback port without advertising (no Bonjour, no
    /// local network prompt) and returns the port once ready.
    func startLoopback() async -> UInt16? {
        running = true
        observeChanges()
        guard let l = startListener(advertise: false) else { return nil }
        for _ in 0..<200 {
            if let port = l.port, l.state == .ready { return port.rawValue }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    /// Tests: dials a loopback port.
    func dialLoopback(_ port: UInt16) {
        running = true
        if observation == nil { observeChanges() }
        dial(device: nil, endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
    }

    // MARK: - Presence and blobs

    /// Asks a connected device to open a page (M9-4). False if it isn't connected.
    @discardableResult
    public func open(page: String, line: Int?, on device: String) async -> Bool {
        guard let link = links[device] else { return false }
        return await link.session.sendOpen(page: page, line: line)
    }

    /// An attachment from any connected device that has it (M9-3). True once it is here.
    public func fetchBlob(_ sha: String) async -> Bool {
        if store.localBlob(sha) != nil { return true }
        for link in links.values where await link.session.fetchBlob(sha) { return true }
        return false
    }

    // MARK: - Parameters

    /// TLS-PSK over TCP, peer to peer allowed. The TLS key is derived from the
    /// vault key, so the raw key is only ever an input.
    static func parameters(key: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        let derived = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: key), info: Data("bit peer tls v1".utf8), outputByteCount: 32)
        let psk = derived.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data("bit-peer".utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(sec, psk as __DispatchData, identity as __DispatchData)
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(sec, tls_ciphersuite_t(rawValue: 0xCCAC)!)   // TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.connectionTimeout = 10
        let p = NWParameters(tls: tls, tcp: tcp)
        p.includePeerToPeer = true
        return p
    }

    /// What the TXT record says about the vault (a hash: the id itself never goes on the air).
    static func vaultHash(_ vault: String) -> String {
        SHA256.hash(data: Data("bit-vault:\(vault)".utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Listener and browser

    /// Listens (advertising the service, or on a loopback port for tests). Returns the port once ready.
    @discardableResult
    func startListener(advertise: Bool, port: NWEndpoint.Port = .any) -> NWListener? {
        let params = Self.parameters(key: config.key)
        guard let l = try? NWListener(using: params, on: port) else { log?("peers: no listener"); return nil }
        if advertise {
            let txt = NWTXTRecord(["v": "1", "h": Self.vaultHash(config.vault), "d": config.hello.device])
            l.service = NWListener.Service(name: config.hello.device, type: config.serviceType, txtRecord: txt)
        }
        l.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { await self.listenerState(state) }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self else { c.cancel(); return }
            Task { await self.accept(c) }
        }
        listener = l
        l.start(queue: queue)
        return l
    }

    private func listenerState(_ state: NWListener.State) {
        switch state {
        case .failed(let e), .waiting(let e):
            // Local network denied, or no network: quietly nothing (the server syncs).
            log?("peers: listener \(e)")
            if case .failed = state { listener?.cancel(); listener = nil }
        default: break
        }
    }

    private func startBrowser() {
        let params = NWParameters()
        params.includePeerToPeer = true
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: config.serviceType, domain: nil), using: params)
        b.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            Task { await self.browserState(state) }
        }
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            let found = results.compactMap { r -> (String, NWEndpoint)? in
                guard case .bonjour(let txt) = r.metadata, let d = txt["d"], let h = txt["h"] else { return nil }
                return (h + " " + d, r.endpoint)
            }
            Task { await self.browsed(found) }
        }
        browser = b
        b.start(queue: queue)
    }

    private func browserState(_ state: NWBrowser.State) {
        if case .failed(let e) = state { log?("peers: browser \(e)"); browser?.cancel(); browser = nil }
        if case .waiting(let e) = state { log?("peers: browser waiting \(e)") }
    }

    private func browsed(_ found: [(String, NWEndpoint)]) {
        guard running else { return }
        let mine = Self.vaultHash(config.vault)
        var now: [String: NWEndpoint] = [:]
        for (key, endpoint) in found {
            let parts = key.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, parts[0] == mine, parts[1] != config.hello.device else { continue }
            now[parts[1]] = endpoint
        }
        seen = now
        for (device, endpoint) in now where config.hello.device < device && links[device] == nil && retryTasks[device] == nil {
            dial(device: device, endpoint: endpoint)
        }
    }

    // MARK: - Connections

    /// Dials a device (the lower id dials, M9-1).
    func dial(device: String?, endpoint: NWEndpoint) {
        let c = NWConnection(to: endpoint, using: Self.parameters(key: config.key))
        log?("peers: dialing \(device ?? "\(endpoint)")")
        run(c, dialed: true, expected: device)
    }

    private func accept(_ c: NWConnection) {
        guard running || listener != nil else { c.cancel(); return }
        run(c, dialed: false, expected: nil)
    }

    private func run(_ c: NWConnection, dialed: Bool, expected: String?) {
        pending[ObjectIdentifier(c)] = c
        let ready = AsyncStream.makeStream(of: Bool.self)
        c.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.continuation.yield(true); ready.continuation.finish()
            case .failed, .cancelled: ready.continuation.yield(false); ready.continuation.finish()
            case .waiting(let e):
                // A TLS failure (a wrong key) or no route: give up on this one.
                if case .tls = e { c.cancel() } else if dialed { c.cancel() }
            default: break
            }
        }
        c.start(queue: queue)
        Task {
            var ok = false
            for await r in ready.stream { ok = r; break }
            await self.connected(c, ok: ok, dialed: dialed, expected: expected)
        }
    }

    private func connected(_ c: NWConnection, ok: Bool, dialed: Bool, expected: String?) async {
        pending.removeValue(forKey: ObjectIdentifier(c))
        guard ok, running || listener != nil else {
            c.cancel()
            if let expected { retry(expected) }
            return
        }
        // Hello first, both ways.
        var hello = config.hello
        hello.lastSeq = store.lastSeq
        guard await Self.write(c, .hello(hello)), let first = try? await Self.read(c), case .hello(let hello) = first,
              hello.v == 1, hello.device != config.hello.device, expected == nil || hello.device == expected else {
            log?("peers: no hello from \(expected ?? "a connection")")
            c.cancel()
            if let expected { retry(expected) }
            return
        }
        let lowerDialed = dialed ? config.hello.device < hello.device : hello.device < config.hello.device
        if let existing = links[hello.device] {
            // Two connections raced: keep the one the lower id dialed.
            if existing.dialedByLower || !lowerDialed { c.cancel(); return }
            drop(hello.device)
        }
        let peer = Peer(device: hello.device, serverDevice: hello.serverDevice, name: hello.name)
        let session = PeerSession(store: store, peer: hello, send: { frame in await Self.write(c, frame) })
        if let log { await session.setLog(log) }
        let onOpen = self.onOpen
        await session.setOnOpen { page, line in onOpen?(peer, page, line) }
        let hint = onServerHint
        if let hint { await session.setOnServerAhead(hint) }
        links[hello.device] = Link(connection: c, session: session, peer: peer, dialedByLower: lowerDialed)
        backoff[hello.device] = nil
        log?("peers: connected to \(hello.name) (\(hello.device))")
        peersChanged()
        hint?()
        c.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                guard let self else { return }
                Task { await self.lost(hello.device, c) }
            default: break
            }
        }
        await session.start()
        // Frames until the connection goes.
        while true {
            guard let frame = try? await Self.read(c) else { break }
            do { try await session.receive(frame) } catch { log?("peers: \(error)"); break }
        }
        c.cancel()
        lost(hello.device, c)
    }

    private func lost(_ device: String, _ c: NWConnection) {
        guard let link = links[device], link.connection === c else { return }
        drop(device)
        log?("peers: lost \(link.peer.name)")
        peersChanged()
        retry(device)
    }

    private func drop(_ device: String) {
        guard let link = links.removeValue(forKey: device) else { return }
        link.connection.cancel()
        Task { await link.session.close() }
    }

    /// Dials again later, if we are the dialer and the device is still advertised.
    private func retry(_ device: String) {
        guard running, config.hello.device < device, retryTasks[device] == nil else { return }
        let delay = min((backoff[device] ?? 0.5) * 2, 60)
        backoff[device] = delay
        retryTasks[device] = Task {
            try? await Task.sleep(for: .seconds(delay * Double.random(in: 0.8...1.2)))
            self.retried(device)
        }
    }

    private func retried(_ device: String) {
        retryTasks[device] = nil
        guard running, links[device] == nil, let endpoint = seen[device] else { return }
        dial(device: device, endpoint: endpoint)
    }

    private func peersChanged() {
        onPeersChanged?(peers)
    }

    // MARK: - Local writes

    /// Every committed change (any writer: the editor, sync, the agent socket)
    /// is offered to connected devices `pushDelay` later.
    private func observeChanges() {
        // One statement on one table: the region is that table, declared, so the writer doesn't run this in every commit.
        let observation = ValueObservation.tracking(region: Table<Row>("peer_change")) { db in
            try Int64.fetchOne(db, sql: "SELECT coalesce(max(seq), 0) FROM peer_change") ?? 0
        }.removeDuplicates()
        self.observation = observation.start(in: store.pool, scheduling: .async(onQueue: queue), onError: { _ in }, onChange: { [weak self] _ in
            guard let self else { return }
            Task { await self.schedulePush() }
        })
    }

    private func schedulePush() {
        guard pushTask == nil, !links.isEmpty else { return }
        pushTask = Task {
            try? await Task.sleep(for: pushDelay)
            self.pushTask = nil
            for link in self.links.values { await link.session.push() }
        }
    }

    /// Sends what's left now, without the `pushDelay`, and waits (up to
    /// `timeout`) until every connected device has acknowledged it: the iPhone
    /// leaving the foreground (M9-1), before `stop()`. True if all settled.
    public func flush(timeout: Duration) async -> Bool {
        pushTask?.cancel(); pushTask = nil
        let deadline = ContinuousClock.now + timeout
        while true {
            var settled = true
            for link in links.values {
                await link.session.push()
                if await !link.session.isSettled { settled = false }
            }
            if settled { return true }
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: - Framing

    static func write(_ c: NWConnection, _ frame: PeerFrame) async -> Bool {
        guard let body = try? JSONEncoder().encode(frame), body.count <= PeerFrame.maxFrameBytes else { return false }
        var data = Data(capacity: body.count + 4)
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { data.append(contentsOf: $0) }
        data.append(body)
        return await withCheckedContinuation { cont in
            c.send(content: data, completion: .contentProcessed { error in cont.resume(returning: error == nil) })
        }
    }

    static func read(_ c: NWConnection) async throws -> PeerFrame {
        let head = try await receive(c, 4)
        let n = Int(head.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
        guard n > 0, n <= PeerFrame.maxFrameBytes else { throw PeerError.badFrame }
        return try JSONDecoder().decode(PeerFrame.self, from: try await receive(c, n))
    }

    private static func receive(_ c: NWConnection, _ n: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            c.receive(minimumIncompleteLength: n, maximumLength: n) { data, _, _, error in
                if let error { cont.resume(throwing: error) }
                else if let data, data.count == n { cont.resume(returning: data) }
                else { cont.resume(throwing: PeerError.closed) }
            }
        }
    }

    enum PeerError: Error { case closed, badFrame }
}
