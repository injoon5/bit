import Foundation
import AuthenticationServices
import Network
import Security
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Sync in the app (§17): who we are to the server, and when the
/// engine runs. No UI shows any of it (§0.3) except Settings ▸ Sync.
///
/// Two modes, as Settings ▸ Sync names them:
/// - **Local only**: no server. Devices paired by a QR code (`LocalVault`)
///   sync over Nearby; with none paired, notes stay on this device.
/// - **Self-hosted**: a device token for the server at `serverURL`. A
///   setup-code server (`ServerInfo.auth == .setup`) is joined with its setup
///   code (the reply carries a recovery code, shown once) or a recovery code;
///   a server behind Cloudflare Access with a web sign-in
///   (`ASWebAuthenticationSession` → `/api/auth/device` → `bit://auth?token=…`).
///   Either kind adds devices with a pairing code (Add Device).
/// - Joining a vault uploads the whole store into it (`prepareForNewVault`);
///   signing out keeps the notes.
/// - The token lives in the Keychain. A scratch store (`-BitDatabase`) keeps
///   its own token in its `meta` table instead, so tests never touch the
///   Keychain or your real sign-in. The server address is in the store's `meta`.
/// - iPhone: runs in the foreground; going to the background flushes the
///   outbox in a background task, then stops; background app refresh does a
///   short catch-up. Mac: runs while the app runs and reconnects on wake or
///   when the network comes back.
@MainActor
final class SyncController: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SyncController()

    struct Credentials: Codable, Equatable {
        var token: String
        var device: String
    }

    nonisolated static let serverKey = "syncServer"

    /// The server this device signed in to; else `-BitServer http://127.0.0.1:8787` (or the
    /// `BitServer` default) for `wrangler dev`; nil: no server.
    nonisolated static var serverURL: URL? {
        App.store.meta(serverKey).flatMap(URL.init(string:)) ?? LaunchOptions.current.server
    }

    private(set) var credentials: Credentials?
    /// Local only, paired with another device: Nearby's shared secret.
    private(set) var localVault: LocalVault?
    /// The server's protocol while it is too old for this build (syncing waits), else nil.
    private(set) var serverTooOld: Int?
    private(set) var engine: SyncEngine?
    private var pathMonitor: NWPathMonitor?
    private var authSession: ASWebAuthenticationSession?
    /// Posted when this device signs in or out (Settings and share links follow it).
    static let accountChanged = Notification.Name("bit.syncAccountChanged")

    var isSignedIn: Bool { credentials != nil }

    private override init() {
        super.init()
        credentials = Self.serverURL.flatMap { TokenStore.load(server: $0) }
        if credentials == nil { localVault = LocalVaultStore.load() }
    }

    var mode: SyncMode { isSignedIn ? .selfHosted : .localOnly }

    // MARK: - Lifecycle

    /// At launch: dev sign-in if asked (`-BitDevSignIn YES`, wrangler dev only), then start.
    func launch() {
        if credentials == nil, LaunchOptions.current.devSignIn, let server = Self.serverURL {
            Task {
                do {
                    let r = try await HTTPSyncTransport.devSignIn(base: server, name: Self.deviceName)
                    try await self.adopt(server: server) { .init(device: r.device, token: r.token) }
                } catch {
                    print("bit: dev sign-in failed: \(error)")
                }
            }
        }
        start()
        watchNetwork()
    }

    func start() {
        guard let credentials, let server = Self.serverURL else { return }
        if engine == nil {
            let engine = SyncEngine(store: App.store, transport: HTTPSyncTransport(base: server, token: credentials.token),
                                    minimumProtocol: LaunchOptions.current.minProtocol ?? SyncProtocol.minimum)
            self.engine = engine
            Task {
                // Revoked from another device: forget the token (only this one: a later sign-in
                // may be in place by the time this runs). Notes stay; unsent ops stay in the outbox.
                await engine.setOnUnauthorized { Task { @MainActor in await SyncController.shared.clear(ifStill: credentials) } }
                await engine.setOnServerTooOld { v in Task { @MainActor in SyncController.shared.setServerTooOld(v) } }
                if let log = self.logHandler { await engine.setLog(log) }
                await engine.start()
            }
            PeerController.shared.refresh()
        } else if let engine {
            Task { await engine.start() }
        }
    }

    /// Try the server now, backoff started over, without refreshing peers (a nearby device
    /// connected or reaches the server). No-op while connected.
    func retryNow() {
        guard let engine else { return }
        Task { await engine.reconnectNow() }
    }

    /// Reconnect now instead of waiting out the backoff (wake, network back).
    func reconnect() {
        guard let engine else { return }
        Task { await engine.reconnectNow() }
        PeerController.shared.refresh()
    }

    /// `-BitSyncLog YES`: sync's (and Nearby's) log on stderr, and in a file next to a scratch
    /// store (the Simulator's stderr isn't kept). Never shown in the UI.
    private(set) lazy var logHandler: (@Sendable (String) -> Void)? = {
        guard LaunchOptions.current.syncLog else { return nil }
        let file = LaunchOptions.current.syncLogURL
        if let file { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let handle = file.flatMap { try? FileHandle(forWritingTo: $0) }
        let lock = NSLock()
        return { line in
            let data = Data("sync \(String(format: "%.3f", Date().timeIntervalSince1970)) \(line)\n".utf8)
            lock.withLock {
                FileHandle.standardError.write(data)
                handle?.seekToEndOfFile()
                handle?.write(data)
            }
        }
    }()

    #if os(iOS)
    private var inBackground = false

    /// Coming back: (re)start, and skip any backoff wait (the network may
    /// have changed while we were away).
    func willEnterForeground() {
        inBackground = false
        start()
        reconnect()
    }

    /// Going to the background: once the editors' last saves are in the
    /// store, send what's left, then let go of the socket, unless the app came
    /// back meanwhile (found on the phone: returning within those seconds left
    /// sync stopped in the foreground).
    func didEnterBackground() {
        guard let engine else { return }
        inBackground = true
        var task: UIBackgroundTaskIdentifier = .invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "bit sync") {
            UIApplication.shared.endBackgroundTask(task)
        }
        Task {
            await PageSession.writesFinished()
            // Nearby devices get the last writes too, alongside the server.
            async let peers = PeerController.shared.flush(timeout: .seconds(3))
            _ = await engine.waitUntilIdle(timeout: .seconds(8))
            _ = await peers
            // Live share pages go up before the app sleeps, not on the next launch.
            await ShareService.shared.flushNow()
            if self.inBackground {
                await engine.stop()
                PeerController.shared.setActive(false)
            }
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    /// Background app refresh: a short catch-up (best effort, no APNs),
    /// then any Live share whose page changed elsewhere is rendered again.
    func backgroundRefresh() async -> Bool {
        guard let engine else { return true }
        let ok = await engine.syncOnce(timeout: .seconds(20))
        await ShareService.shared.flushNow()
        return ok
    }
    #endif

    #if os(macOS)
    private var outboxObservation: StoreObservation?
    private var activity: NSObjectProtocol?

    /// While edits wait to be sent, App Nap must not stall the socket or the
    /// send timer (an app you just switched away from is napped quickly).
    private func holdActivityWhileUnsent() {
        outboxObservation = App.store.observeOutboxCount { [weak self] count in
            guard let self else { return }
            if count > 0, self.activity == nil, self.isSignedIn {
                self.activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Sending edits")
            } else if count == 0, let a = self.activity {
                ProcessInfo.processInfo.endActivity(a)
                self.activity = nil
            }
        }
    }
    #endif

    private func watchNetwork() {
        #if os(macOS)
        holdActivityWhileUnsent()
        #endif
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                SyncController.shared.reconnect()
                ShareService.shared.retryNow()
                AttachmentServices.networkBack()
            }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
        #if os(macOS)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SyncController.shared.reconnect() }
        }
        #endif
    }

    // MARK: - Account

    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    /// Posted when the server turns too old for this build, or fine again.
    static let statusChanged = Notification.Name("bit.syncStatusChanged")

    private func setServerTooOld(_ v: Int?) {
        guard v != serverTooOld else { return }
        serverTooOld = v
        NotificationCenter.default.post(name: Self.statusChanged, object: nil)
    }

    /// What someone typed as a server address: `bit.example.com` gets https://; a path or
    /// query is dropped. Nil if it isn't an address.
    nonisolated static func serverAddress(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("://") { t = "https://" + t }
        guard var c = URLComponents(string: t), let scheme = c.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = c.host, !host.isEmpty else { return nil }
        c.scheme = scheme
        c.path = ""
        c.query = nil
        c.fragment = nil
        return c.url
    }

    /// Self-hosted: joins the server at `server`. A setup-code server takes `code` (a setup or
    /// recovery code); one behind Cloudflare Access opens its web sign-in when `code` is empty.
    /// Returns the recovery code to show once, if the server gave one.
    func connect(server: URL, code: String) async throws -> String? {
        let info = try await HTTPSyncTransport.serverInfo(base: server)
        guard info.protocol >= (LaunchOptions.current.minProtocol ?? SyncProtocol.minimum) else { throw SetupError.serverTooOld }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.isEmpty {
            guard info.auth == .access else { throw SetupError.needsCode(claimed: info.claimed) }
            try await signIn(server: server)
            return nil
        }
        return try await adopt(server: server) {
            try await HTTPSyncTransport.redeem(base: server, code: code, name: Self.deviceName)
        }.recovery
    }

    /// A pairing link from another device's Add Device (scanned or pasted): its server, or its
    /// local-only vault. Returns the recovery code to show once (a pasted setup or recovery code).
    func join(_ link: PairingLink) async throws -> String? {
        switch link {
        case .server(let server, let code):
            return try await connect(server: server, code: code)
        case .local(let secret, _):
            if isSignedIn { await signOut() }
            offeredLocalVault = nil
            setLocalVault(LocalVault(secret: secret))
            return nil
        }
    }

    /// Local only, unpaired, Add Device open: the vault its QR code offers. Nearby runs with it
    /// while the sheet is open; it's kept once a device connects (`localPeerConnected`).
    private(set) var offeredLocalVault: LocalVault?
    /// The local-only vault Nearby runs with: the paired one, else the one Add Device offers.
    var activeLocalVault: LocalVault? { localVault ?? offeredLocalVault }

    /// Local only ▸ Add Device: the link for the QR code. Unpaired, a new vault is offered (not
    /// kept until a device joins it).
    func localPairingLink() -> PairingLink {
        let vault = activeLocalVault ?? LocalVault.make()
        if localVault == nil, offeredLocalVault == nil {
            offeredLocalVault = vault
            PeerController.shared.refresh()
        }
        return .local(secret: vault.secret, name: Self.deviceName)
    }

    /// Add Device closed: an offered vault nobody joined is dropped, and Nearby stops.
    func endLocalOffer() {
        guard offeredLocalVault != nil else { return }
        offeredLocalVault = nil
        PeerController.shared.refresh()
    }

    /// A nearby device connected: an offered vault is now this device's.
    func localPeerConnected() {
        guard localVault == nil, let offered = offeredLocalVault else { return }
        offeredLocalVault = nil
        setLocalVault(offered)
    }

    /// Joining `link` would replace this device's local-only pairing with another one.
    func replacesLocalVault(_ link: PairingLink) -> Bool {
        guard case .local(let secret, _) = link, let localVault else { return false }
        return localVault.secret != secret
    }

    /// Local only: stops Nearby on this device and forgets the pairing. Notes stay.
    func leaveLocalVault() {
        setLocalVault(nil)
    }

    private func setLocalVault(_ v: LocalVault?) {
        localVault = v
        LocalVaultStore.save(v)
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
    }

    /// Opens the server's sign-in (Cloudflare Access) and keeps the device token it returns.
    func signIn(server: URL) async throws {
        var c = URLComponents(url: server.appendingPathComponent("api/auth/device"), resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "name", value: Self.deviceName), URLQueryItem(name: "redirect", value: "bit://auth")]
        let callback: URL = try await withCheckedThrowingContinuation { cont in
            // The completion runs on a background XPC queue: it must not be
            // main-actor isolated (the app's default), or Swift traps.
            let completion: @Sendable (URL?, (any Error)?) -> Void = { url, error in
                if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? SyncError.unauthorized) }
            }
            let session = ASWebAuthenticationSession(url: c.url!, callback: .customScheme("bit"), completionHandler: completion)
            session.presentationContextProvider = self
            authSession = session
            session.start()
        }
        authSession = nil
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let token = items.first(where: { $0.name == "token" })?.value,
              let device = items.first(where: { $0.name == "device" })?.value else { throw SyncError.unauthorized }
        try await adopt(server: server) { .init(device: device, token: token) }
    }

    /// A new token for `server` (`VaultMove.join` keeps the order): redeemed while this device
    /// still syncs where it was; then kept, the whole store queued for the vault and the address
    /// switched; then the old server's token revoked and the local-only pairing dropped. A failure
    /// after the redeem leaves the old sign-in running, and its error carries the recovery code.
    @discardableResult
    private func adopt(server: URL, redeem: () async throws -> HTTPSyncTransport.Redeemed) async throws -> HTTPSyncTransport.Redeemed {
        let oldServer = Self.serverURL, old = credentials
        do {
            let r = try await VaultMove.join(store: App.store, server: server, addressKey: Self.serverKey, redeem: {
                let r = try await redeem()
                if let engine { await engine.stop() }
                engine = nil
                return r
            }, keep: { r in
                TokenStore.save(Credentials(token: r.token, device: r.device), server: server)
            }, leaveOld: {
                guard let old, let oldServer else { return }
                try? await HTTPSyncTransport(base: oldServer, token: old.token).revoke(old.device)
                if oldServer.host() != server.host() { TokenStore.delete(server: oldServer) }
            })
            if localVault != nil || offeredLocalVault != nil {
                localVault = nil
                offeredLocalVault = nil
                LocalVaultStore.save(nil)
            }
            setServerTooOld(nil)
            save(Credentials(token: r.token, device: r.device), server: server)
            start()
            return r
        } catch {
            start()     // the old sign-in, if there was one, syncs on
            throw error
        }
    }

    /// Settings ▸ Change Address: the same server at another address (a custom domain). The
    /// address must answer as a bit server and take this device's token.
    func changeAddress(to server: URL) async throws {
        guard let c = credentials, let old = Self.serverURL else { return }
        guard server != old else { return }
        _ = try await HTTPSyncTransport.serverInfo(base: server)
        let list: HTTPSyncTransport.DeviceList
        do {
            list = try await HTTPSyncTransport(base: server, token: c.token).devices()
        } catch SyncError.unauthorized {
            throw SetupError.notThisServer
        }
        guard list.current == c.device else { throw SetupError.notThisServer }
        if let engine { await engine.stop() }
        engine = nil
        TokenStore.save(c, server: server)
        App.store.setMeta(Self.serverKey, server.absoluteString)
        if old.host() != server.host() { TokenStore.delete(server: old) }
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
        start()
    }

    /// Signs this device out: revokes its token on the server (best effort) and forgets it.
    /// Notes and unsent edits stay.
    func signOut() async {
        guard let mine = credentials, let server = Self.serverURL else { return }
        await VaultMove.leave(store: App.store, isCurrent: { self.credentials == mine }, stop: {
            if let engine { await engine.stop() }
            try? await HTTPSyncTransport(base: server, token: mine.token).revoke(mine.device)
        }, forget: { forget(server: server) })
    }

    private func save(_ c: Credentials, server: URL) {
        credentials = c
        TokenStore.save(c, server: server)
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
    }

    /// The token was revoked: forgets `mine` unless another sign-in has replaced it meanwhile.
    private func clear(ifStill mine: Credentials) async {
        guard let server = Self.serverURL else { return }
        await VaultMove.leave(store: App.store, isCurrent: { self.credentials == mine }, stop: {
            if let engine { await engine.stop() }
        }, forget: { forget(server: server) })
    }

    /// The token and engine gone; the next vault (this one again, or another) starts from its
    /// snapshot (`VaultMove.leave` resets the position).
    private func forget(server: URL) {
        engine = nil
        credentials = nil
        TokenStore.delete(server: server)
        setServerTooOld(nil)
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
    }

    func transport() -> HTTPSyncTransport? {
        guard let credentials, let server = Self.serverURL else { return nil }
        return HTTPSyncTransport(base: server, token: credentials.token)
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            #if os(macOS)
            NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible } ?? ASPresentationAnchor()
            #else
            UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
            #endif
        }
    }
}

/// Settings ▸ Sync's two modes.
enum SyncMode: Hashable {
    case localOnly, selfHosted
}

enum SetupError: LocalizedError {
    case serverTooOld
    case needsCode(claimed: Bool)
    case notAnAddress
    case notThisServer

    var errorDescription: String? {
        switch self {
        case .serverTooOld: "This server is too old for this version of bit. Update the server, then try again."
        case .needsCode(let claimed): claimed
            ? "Enter your recovery code, or scan a pairing code from Add Device on a signed-in device."
            : "Enter the setup code. Open the server’s address in a browser to see it."
        case .notAnAddress: "Enter the server’s address, like bit-server.you.workers.dev."
        case .notThisServer: "That address doesn’t know this device. Enter another address of the server it’s signed in to."
        }
    }
}

/// Where a local-only vault's secret is kept: the Keychain, or a scratch store's `meta`.
@MainActor
enum LocalVaultStore {
    private static let service = "dev.ij5.bit.local"
    private static let metaKey = "localVault"

    static func load() -> LocalVault? {
        let data: Data?
        if LaunchOptions.current.isScratch {
            data = App.store.meta(metaKey).map { Data($0.utf8) }
        } else {
            var result: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "vault", kSecReturnData: true]
            data = SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
        }
        return data.flatMap { try? JSONDecoder().decode(LocalVault.self, from: $0) }
    }

    static func save(_ v: LocalVault?) {
        let data = v.flatMap { try? JSONEncoder().encode($0) }
        if LaunchOptions.current.isScratch {
            App.store.setMeta(metaKey, data.map { String(decoding: $0, as: UTF8.self) })
            return
        }
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "vault"]
        SecItemDelete(q as CFDictionary)
        guard let data else { return }
        var add = q
        add[kSecValueData] = data
        // New items stay on this device (not in backups or on a new phone); one saved before is left as it is.
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Where the device token is kept: the Keychain, or a scratch store's own `meta`.
/// Read from the Keychain once per launch, then cached: each read of a Mac
/// keychain item can ask for your password when its access list doesn't
/// trust this build (stable signing, project.yml `macSigning`, keeps it trusted).
@MainActor
enum TokenStore {
    private static let service = "dev.ij5.bit.sync"
    private static var scratch: Bool { LaunchOptions.current.isScratch }
    private static func metaKey(_ server: URL) -> String { "syncCredentials:\(server.host() ?? "")" }
    /// What this launch has read or written, by server host.
    private static var cache: [String: SyncController.Credentials?] = [:]

    static func load(server: URL) -> SyncController.Credentials? {
        if let hit = cache[server.host() ?? ""] { return hit }
        let c = read(server: server)
        cache[server.host() ?? ""] = .some(c)
        return c
    }

    private static func read(server: URL) -> SyncController.Credentials? {
        let data: Data?
        if scratch {
            data = App.store.meta(metaKey(server)).map { Data($0.utf8) }
        } else {
            var result: CFTypeRef?
            let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecAttrAccount: server.host() ?? "", kSecReturnData: true]
            data = SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
        }
        return data.flatMap { try? JSONDecoder().decode(SyncController.Credentials.self, from: $0) }
    }

    static func save(_ c: SyncController.Credentials, server: URL) {
        cache[server.host() ?? ""] = .some(c)
        guard let data = try? JSONEncoder().encode(c) else { return }
        if scratch {
            App.store.setMeta(metaKey(server), String(decoding: data, as: UTF8.self))
            return
        }
        delete(server: server)
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                  kSecAttrAccount: server.host() ?? "", kSecValueData: data,
                                  // Only new sign-ins write this: the item an existing sign-in has is never rewritten.
                                  kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func delete(server: URL) {
        cache[server.host() ?? ""] = .some(nil)
        if scratch {
            App.store.setMeta(metaKey(server), nil)
            return
        }
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: server.host() ?? ""]
        SecItemDelete(q as CFDictionary)
    }
}
