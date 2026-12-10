import UIKit
import SwiftUI
import BackgroundTasks
import BitKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    static let refreshTask = "dev.ij5.bit.refresh"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // The store opens before anything touches it. When it can't (locked until first
        // unlock, damaged, disk full) the scene explains and tries again (`openStore`).
        if (try? App.open()) != nil { AppSetup.install() }
        SoftEdges.install()
        #if DEBUG && targetEnvironment(simulator)
        HotReload.install()
        #endif
        // Background app refresh: a short catch-up when iOS allows one (no APNs).
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: .main) { task in
            guard App.isOpen else { task.setTaskCompleted(success: false); return }
            Self.scheduleRefresh()
            let work = Task { @MainActor in
                let ok = await SyncController.shared.backgroundRefresh()
                task.setTaskCompleted(success: ok)
            }
            task.expirationHandler = { work.cancel() }
        }
        return true
    }

    private static var startup: Task<Void, Never>?
    private static var opening: Task<Void, Never>?

    /// Opens the store, or waits until it opens: while the device is locked (data protection
    /// before first unlock) it waits for the unlock; any other failure keeps a copy of the file
    /// and shows an alert with Try Again. Never an empty new store.
    static func openStore(alertIn window: UIWindow) -> Task<Void, Never> {
        if let opening { return opening }
        let task = Task { @MainActor in
            while !App.isOpen {
                if !UIApplication.shared.isProtectedDataAvailable {
                    await protectedDataAvailable()
                    continue
                }
                do {
                    try App.open()
                } catch {
                    StoreOpenFailure.keepCopy()
                    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                        let alert = UIAlertController(title: StoreOpenFailure.title, message: StoreOpenFailure.message(for: error), preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: "Try Again", style: .default) { _ in done.resume() })
                        window.rootViewController?.present(alert, animated: true)
                    }
                }
            }
            AppSetup.install()
        }
        opening = task
        return task
    }

    private static func protectedDataAvailable() async {
        final class Token: @unchecked Sendable { var value: (any NSObjectProtocol)? }
        let token = Token()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            token.value = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                                                 object: nil, queue: .main) { _ in
                if let t = token.value { NotificationCenter.default.removeObserver(t); token.value = nil; done.resume() }
            }
            if UIApplication.shared.isProtectedDataAvailable, let t = token.value {
                NotificationCenter.default.removeObserver(t)
                token.value = nil
                done.resume()
            }
        }
    }

    /// Once per process, from the first scene that connects (a second iPad
    /// window doesn't seed, purge or start sync again): quick actions, seeding
    /// and the trash purge, then sync and share links.
    static func startOnce() -> Task<Void, Never> {
        if let startup { return startup }
        SceneDelegate.installQuickActions()
        let task = Task { @MainActor in
            await App.prepare()
            if LaunchOptions.current.startsSync { SyncController.shared.launch(); ShareService.shared.start() }
        }
        startup = task
        return task
    }

    static func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// Scene lifecycle is mandatory with the iOS 27 SDK.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var library: LibraryViewController?
    private var placeActivity: PlaceActivity?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        switch LaunchOptions.current.appearance {
        case "dark": window.overrideUserInterfaceStyle = .dark
        case "light": window.overrideUserInterfaceStyle = .light
        default: break
        }
        self.window = window
        LaunchAnimation.play(over: window)
        guard App.isOpen else {
            // Nothing that reads notes is built until the store opens.
            let blank = UIViewController()
            blank.view.backgroundColor = .systemBackground
            window.rootViewController = blank
            window.makeKeyAndVisible()
            Task { @MainActor in
                await AppDelegate.openStore(alertIn: window).value
                self.build(scene: windowScene, window: window, session: session, connectionOptions: connectionOptions)
            }
            return
        }
        build(scene: windowScene, window: window, session: session, connectionOptions: connectionOptions)
    }

    private func build(scene: UIWindowScene, window: UIWindow, session: UISceneSession, connectionOptions: UIScene.ConnectionOptions) {
        let library = LibraryViewController()
        self.library = library
        let nav = RootNavigationController(rootViewController: library)
        nav.navigationBar.prefersLargeTitles = true
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        placeActivity = PlaceActivity(scene: scene, nav: nav)
        // A nearby device's Open on <iPhone>: only while bit is on screen.
        PeerController.shared.onOpen = { [weak self] page, line in
            guard UIApplication.shared.applicationState == .active, let place = PlaceActivity.target(page: page) else { return }
            self?.show(place, line: line)
        }

        let restored = session.stateRestorationActivity
        // Launched to continue a page from the Mac (Handoff).
        let handoff = connectionOptions.userActivities.first { $0.activityType == PlaceActivity.type }
        let launchAction = connectionOptions.shortcutItem
        let startup = AppDelegate.startOnce()
        Task { @MainActor in
            await startup.value
            EditorPrewarm.schedule()
            if await LaunchHooks.start(library: library) { return }
            if let launchAction {
                self.perform(launchAction)
            } else if let place = await App.launchPage() {
                library.open(place, animated: false)
            } else if let (place, line) = PlaceActivity.target(handoff) ?? PlaceActivity.target(restored) {
                library.open(place, animated: false, line: line)
            } else if Settings.openToToday {
                if let today = try? await App.store.dailyPage(DailyNotes.today()) { library.open(today.id, animated: false) }
            }
            await LaunchHooks.afterLaunch(library: library, window: window)
            // Launched by a pairing QR code scanned with the Camera app.
            if let url = connectionOptions.urlContexts.first?.url { self.openPairing(url) }
        }
    }

    // MARK: - Pairing links (a QR code from Add Device, scanned with the Camera app)

    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
        guard App.isOpen, let url = contexts.first?.url else { return }
        openPairing(url)
    }

    /// Asks before joining: a link can come from any web page or app, so the alert says it came
    /// from a link, shows the server's full address, and never the name the link claims.
    private func openPairing(_ url: URL) {
        guard let link = PairingLink(url.absoluteString), var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let sc = SyncController.shared
        let title: String, message: String
        switch link {
        case .server(let server, _):
            title = "Join a Server From a Link?"
            message = "A pairing link asks this iPhone to sync with \(server.absoluteString). Join only if it came from your own device."
                + (sc.isSignedIn ? " This iPhone signs out of its current server once it joins. Notes on it upload to the new one."
                                 : " Notes on this iPhone upload to the server.")
        case .local:
            title = "Sync Nearby From a Link?"
            message = "A pairing link asks this iPhone to sync directly with the device that showed it. Join only if it came from your own device."
                + (sc.isSignedIn ? " This iPhone signs out of its server. Your notes stay."
                   : sc.replacesLocalVault(link) ? " It stops syncing with the devices it’s paired with now. Your notes stay." : "")
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Join", style: .default) { _ in
            Task { @MainActor in
                do {
                    // Redeemed before anything changes: a bad code leaves this iPhone signed in where it was.
                    if let recovery = try await sc.join(link) { self.showRecovery(recovery) }
                } catch {
                    if let failed = error as? VaultMove.JoinFailed, let recovery = failed.recovery { self.showRecovery(recovery) }
                    AppAlert.show("Couldn’t Join", (error as? LocalizedError)?.errorDescription ?? "Check your connection, then scan the code again.")
                }
            }
        })
        top.present(alert, animated: true)
    }

    /// The vault's new recovery code (a pasted setup or recovery code), shown once.
    private func showRecovery(_ code: String) {
        guard var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let sheet = UIHostingController(rootView: RecoveryCodeSheet(code: code, server: SyncController.serverURL?.host() ?? ""))
        sheet.isModalInPresentation = true
        top.present(sheet, animated: true)
    }

    // MARK: - Home Screen quick actions (best-in-class p1337)

    /// Touch and hold the icon: Today, New Page, Search.
    static func installQuickActions() {
        UIApplication.shared.shortcutItems = [
            UIApplicationShortcutItem(type: "today", localizedTitle: Place.todayTitle, localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: Place.todaySymbol), userInfo: nil),
            UIApplicationShortcutItem(type: "new", localizedTitle: "New Page", localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "square.and.pencil"), userInfo: nil),
            UIApplicationShortcutItem(type: "search", localizedTitle: "Search", localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"), userInfo: nil),
        ]
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(perform(shortcutItem))
    }

    @discardableResult
    private func perform(_ item: UIApplicationShortcutItem) -> Bool {
        guard let library, let nav = window?.rootViewController as? UINavigationController else { return false }
        nav.dismiss(animated: false)
        switch item.type {
        case "today":
            library.openToday()
        case "new":
            nav.popToRootViewController(animated: false)
            library.newPage(parent: nil)
        case "search":
            nav.popToRootViewController(animated: false)
            DispatchQueue.main.async { library.navigationItem.searchController?.isActive = true }
        default:
            return false
        }
        return true
    }

    /// The screen on top comes back after the system ends the app: a page
    /// (the editor or a collection, which keeps its own view tab), Journal or
    /// Tasks. Ids only (best-in-class p923). The same activity Handoff
    /// offers the Mac.
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        placeActivity?.current
    }

    // MARK: - Continuing (Handoff from the Mac)

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard App.isOpen, let (place, line) = PlaceActivity.target(userActivity) else { return }
        show(place, line: line)
    }

    /// Opens a place another device names (Handoff, or an `open` signal from
    /// a nearby device): pushed onto the Library's stack, or, when it is
    /// already on top, only its line revealed. A sheet holding unsaved input
    /// (`isModalInPresentation`) keeps the screen; any other sheet closes.
    func show(_ place: Place, line: Int?) {
        guard let library, let nav = window?.rootViewController as? UINavigationController else { return }
        if let sheet = nav.presentedViewController {
            if sheet.isModalInPresentation { return }
            nav.dismiss(animated: false)
        }
        if placeActivity?.place == place {
            if let line, let editor = nav.topViewController?.pageEditor { editor.textView.revealLine(line) }
            return
        }
        library.open(place, animated: true, line: line)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        guard App.isOpen else { return }      // still waiting for the store (`openStore`)
        PageSession.saveAll()
        // Waits for those saves, sends them, then lets go of the socket.
        SyncController.shared.didEnterBackground()
        AppDelegate.scheduleRefresh()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        guard App.isOpen else { return }
        SyncController.shared.willEnterForeground()
        // Peers only in the foreground; going away flushes them in sync's background task.
        PeerController.shared.setActive(true)
    }

    func sceneWillResignActive(_ scene: UIScene) {
        PageSession.saveAll()
        placeActivity?.refresh()
    }
}

/// Local settings (per device).
enum Settings {
    /// Q-A: "Open to: Library / Today".
    static var openToToday: Bool {
        get { UserDefaults.standard.bool(forKey: "BitOpenToToday") }
        set { UserDefaults.standard.set(newValue, forKey: "BitOpenToToday") }
    }
}
