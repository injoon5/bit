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
/// - Signed out until a device token exists. Sign-in opens the server's
///   `/api/auth/device` in an `ASWebAuthenticationSession`; Cloudflare Access
///   asks for the ij5.dev login, the Worker mints a token and redirects to
///   `bit://auth?token=…`.
/// - The token lives in the Keychain. A scratch store (`-BitDatabase`) keeps
///   its own token in its `meta` table instead, so tests never touch the
///   Keychain or your real sign-in.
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

    nonisolated static let defaultServer = URL(string: "https://bit.ij5.dev")!

    /// `-BitServer http://127.0.0.1:8787` (or the `BitServer` default) for `wrangler dev`.
    nonisolated static var serverURL: URL { LaunchOptions.current.server ?? defaultServer }

    private(set) var credentials: Credentials?
    private(set) var engine: SyncEngine?
    private var pathMonitor: NWPathMonitor?
    private var authSession: ASWebAuthenticationSession?
    /// Posted when this device signs in or out (Settings and share links follow it).
    static let accountChanged = Notification.Name("bit.syncAccountChanged")

    var isSignedIn: Bool { credentials != nil }

    private override init() {
        super.init()
        credentials = TokenStore.load(server: Self.serverURL)
    }

    // MARK: - Lifecycle

    /// At launch: dev sign-in if asked (`-BitDevSignIn YES`, wrangler dev only), then start.
    func launch() {
        if credentials == nil, LaunchOptions.current.devSignIn {
            Task {
                do {
                    let r = try await HTTPSyncTransport.devSignIn(base: Self.serverURL, name: Self.deviceName)
                    self.save(Credentials(token: r.token, device: r.device))
                    self.start()
                } catch {
                    print("bit: dev sign-in failed: \(error)")
                }
            }
        }
        start()
        watchNetwork()
    }

    func start() {
        guard let credentials else { return }
        if engine == nil {
            let engine = SyncEngine(store: App.store, transport: HTTPSyncTransport(base: Self.serverURL, token: credentials.token))
            self.engine = engine
            Task {
                // Revoked from another device: forget the token. Notes stay; unsent ops stay in the outbox.
                await engine.setOnUnauthorized { Task { @MainActor in SyncController.shared.clear() } }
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

    /// Opens the server's sign-in (Access → ij5.dev) and keeps the device token it returns.
    func signIn() async throws {
        var c = URLComponents(url: Self.serverURL.appendingPathComponent("api/auth/device"), resolvingAgainstBaseURL: false)!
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
        save(Credentials(token: token, device: device))
        start()
    }

    /// Signs this device out: revokes its token on the server (best effort) and forgets it.
    func signOut() async {
        if let engine { await engine.stop() }
        if let credentials {
            try? await HTTPSyncTransport(base: Self.serverURL, token: credentials.token).revoke(credentials.device)
        }
        clear()
    }

    private func save(_ c: Credentials) {
        credentials = c
        TokenStore.save(c, server: Self.serverURL)
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
    }

    private func clear() {
        engine = nil
        credentials = nil
        TokenStore.delete(server: Self.serverURL)
        NotificationCenter.default.post(name: Self.accountChanged, object: nil)
    }

    func transport() -> HTTPSyncTransport? {
        credentials.map { HTTPSyncTransport(base: Self.serverURL, token: $0.token) }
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
                                  kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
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
