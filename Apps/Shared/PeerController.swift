import Foundation
import Security
import BitKit

/// Nearby in the app: when peers run, with which key, and what the menus
/// show. Both apps use it; only `setActive` differs (Mac: awake; iPhone: in
/// the foreground). Invisible (§0.3): nothing here has UI except the quiet
/// Open on <Device> menu items while a device is connected.
///
/// - Peers run only by `PeerPolicy`: signed in, the server lists `peers`, the
///   vault key is here, and the vault has another device. So a one-device
///   vault never meets the local network permission prompt.
/// - Local only (no server): paired by QR code, the key and vault id come
///   from the shared secret (`LocalVault`), not `/api/peer-key`.
/// - The key (`GET /api/peer-key`) and the device count (`GET /api/devices`)
///   are cached (the Keychain, or a scratch store's `meta`) and refreshed at
///   launch, on wake, when the network comes back and on sign-in; a revoked
///   device's key is rotated by the server, and the others pick up the new
///   one the next time they refresh.
/// - A scratch store (`-BitDatabase`) advertises a test service type, so a
///   test build never even sees a real device.
@MainActor
final class PeerController {
    static let shared = PeerController()

    /// Posted when connected devices change (the menus rebuild from `peers`).
    static let peersChanged = Notification.Name("bit.peersChanged")

    /// Connected devices, by name.
    private(set) var peers: [PeerSync.Peer] = []
    /// An `open` signal: the app opens the page (and the caret's line).
    var onOpen: ((String, Int?) -> Void)?

    private var sync: PeerSync?
    private var active = true
    /// While the vault has no other device known: look again now and then (one may sign in).
    private var lonelyTimer: Timer?
    private var refreshing = false
    private var state: Cached

    /// What a refresh learned, kept across launches.
    struct Cached: Codable, Equatable {
        var key: HTTPSyncTransport.PeerKey?
        /// Other devices of the vault, by server device id → name (Settings ▸ Devices).
        var devices: [String: String] = [:]
    }

    private init() {
        state = PeerStore.load() ?? Cached()
        NotificationCenter.default.addObserver(forName: SyncController.accountChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PeerController.shared.accountChanged() }
        }
    }

    // MARK: - When it runs

    /// The app is active (Mac: awake, iPhone: in the foreground) or not.
    func setActive(_ on: Bool) {
        active = on
        if on { refresh() } else { apply() }
    }

    /// Fetches the key and the device list again (cheap), then starts or stops peers.
    func refresh() {
        apply()
        guard !refreshing, SyncController.shared.activeLocalVault == nil, let transport = SyncController.shared.transport() else { return }
        refreshing = true
        Task {
            defer { self.refreshing = false }
            var next = self.state
            if let list = try? await transport.devices() {
                next.devices = Dictionary(list.devices.filter { $0.id != list.current }.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            }
            if let key = try? await transport.peerKey(), key.keyData != nil { next.key = key }
            if next != self.state {
                self.state = next
                PeerStore.save(next)
            }
            self.apply()
        }
    }

    private func accountChanged() {
        if !SyncController.shared.isSignedIn {
            state = Cached()
            PeerStore.save(nil)
        }
        refresh()
    }

    /// Starts, updates or stops `PeerSync` by the policy.
    private func apply() {
        let sc = SyncController.shared
        if let local = sc.activeLocalVault {
            lonelyTimer?.invalidate()
            lonelyTimer = nil
            guard PeerPolicy.shouldRunLocal(paired: true, active: active) else { stopPeers(); return }
            run(PeerSync.Config(serviceType: PeerPolicy.serviceType(scratch: LaunchOptions.current.isScratch),
                                vault: local.vault, key: local.key,
                                hello: PeerHello(device: App.store.deviceId, serverDevice: nil, name: SyncController.deviceName)))
            return
        }
        let lonely = sc.isSignedIn && state.devices.isEmpty && active
        if lonely, lonelyTimer == nil {
            lonelyTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in
                MainActor.assumeIsolated { PeerController.shared.refresh() }
            }
        } else if !lonely {
            lonelyTimer?.invalidate()
            lonelyTimer = nil
        }
        let run = PeerPolicy.shouldRun(signedIn: sc.isSignedIn, hasKey: state.key?.keyData != nil, otherDevices: state.devices.count, active: active)
        guard run, let key = state.key, let keyData = key.keyData, let credentials = sc.credentials else {
            stopPeers()
            return
        }
        self.run(PeerSync.Config(serviceType: PeerPolicy.serviceType(scratch: LaunchOptions.current.isScratch),
                                 vault: key.vault, key: keyData,
                                 hello: PeerHello(device: App.store.deviceId, serverDevice: credentials.device, name: SyncController.deviceName)))
    }

    private func stopPeers() {
        if let sync {
            Task { await sync.stop() }
            setPeers([])
        }
    }

    private func run(_ config: PeerSync.Config) {
        if let sync {
            Task { await sync.update(config); await sync.start() }
            return
        }
        let sync = PeerSync(store: App.store, config: config)
        self.sync = sync
        let log = SyncController.shared.logHandler
        Task {
            if let log { await sync.setLog(log) }
            await sync.setOnPeersChanged { peers in Task { @MainActor in PeerController.shared.setPeers(peers) } }
            await sync.setOnOpen { _, page, line in Task { @MainActor in PeerController.shared.onOpen?(page, line) } }
            // A nearby device connected, or it reaches the server: try the server now.
            await sync.setOnServerHint { Task { @MainActor in SyncController.shared.retryNow() } }
            await sync.start()
        }
    }

    private func setPeers(_ p: [PeerSync.Peer]) {
        guard p != peers else { return }
        peers = p
        // Add Device's offered local-only vault becomes this device's once a device joins it.
        if !p.isEmpty { SyncController.shared.localPeerConnected() }
        NotificationCenter.default.post(name: Self.peersChanged, object: nil)
    }

    // MARK: - Presence and attachments

    /// A connected device's name as Settings ▸ Devices lists it.
    func name(of peer: PeerSync.Peer) -> String {
        peer.serverDevice.flatMap { state.devices[$0] } ?? peer.name
    }

    /// Open on <Device>.
    func open(page: String, line: Int?, on peer: PeerSync.Peer) {
        guard let sync else { return }
        Task { await sync.open(page: page, line: line, on: peer.device) }
    }

    /// The iPhone leaving the foreground: the last writes to connected
    /// devices now, waiting for their acks (up to `timeout`), before `setActive(false)`.
    @discardableResult
    func flush(timeout: Duration) async -> Bool {
        guard let sync, !peers.isEmpty else { return true }
        return await sync.flush(timeout: timeout)
    }

    /// An attachment from a connected device (the server may not have it yet).
    func fetchBlob(_ sha: String) async -> Bool {
        guard let sync, !peers.isEmpty else { return false }
        return await sync.fetchBlob(sha)
    }
}

/// Where the peer key is kept: the Keychain, or a scratch store's `meta`.
@MainActor
private enum PeerStore {
    private static let service = "dev.ij5.bit.peer"
    private static var account: String { SyncController.serverURL?.host() ?? "" }
    private static var metaKey: String { "peerState:\(account)" }

    static func load() -> PeerController.Cached? {
        let data: Data?
        if LaunchOptions.current.isScratch {
            data = App.store.meta(metaKey).map { Data($0.utf8) }
        } else {
            var result: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account, kSecReturnData: true]
            data = SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
        }
        return data.flatMap { try? JSONDecoder().decode(PeerController.Cached.self, from: $0) }
    }

    static func save(_ c: PeerController.Cached?) {
        let data = c.flatMap { try? JSONEncoder().encode($0) }
        if LaunchOptions.current.isScratch {
            App.store.setMeta(metaKey, data.map { String(decoding: $0, as: UTF8.self) })
            return
        }
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(q as CFDictionary)
        guard let data else { return }
        var add = q
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
