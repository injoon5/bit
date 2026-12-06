import UIKit
import BackgroundTasks
import BitKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    static let refreshTask = "dev.ij5.bit.refresh"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        AppSetup.install()
        #if DEBUG && targetEnvironment(simulator)
        HotReload.install()
        #endif
        // Background app refresh: a short catch-up when iOS allows one (no APNs, M2-13).
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTask, using: .main) { task in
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
        let library = LibraryViewController()
        self.library = library
        let nav = RootNavigationController(rootViewController: library)
        nav.navigationBar.prefersLargeTitles = true
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window
        placeActivity = PlaceActivity(scene: scene, nav: nav)
        // A nearby device's Open on <iPhone> (M9-4): only while bit is on screen.
        PeerController.shared.onOpen = { [weak self] page, line in
            guard UIApplication.shared.applicationState == .active, let place = PlaceActivity.target(page: page) else { return }
            self?.show(place, line: line)
        }

        let restored = session.stateRestorationActivity
        // Launched to continue a page from the Mac (Handoff, M9-5).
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
        }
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
    /// offers the Mac (M9-5).
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        placeActivity?.current
    }

    // MARK: - Continuing (Handoff from the Mac, M9-5)

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard let (place, line) = PlaceActivity.target(userActivity) else { return }
        show(place, line: line)
    }

    /// Opens a place another device names (Handoff, or an `open` signal from
    /// a nearby device, M9-4): pushed onto the Library's stack, or, when it is
    /// already on top, only its line revealed. A sheet holding unsaved input
    /// (`isModalInPresentation`) keeps the screen; any other sheet closes.
    func show(_ place: Place, line: Int?) {
        guard let library, let nav = window?.rootViewController as? UINavigationController else { return }
        if let sheet = nav.presentedViewController {
            if sheet.isModalInPresentation { return }
            nav.dismiss(animated: false)
        }
        if placeActivity?.place == place {
            if let line, let editor = nav.topViewController as? EditorViewController { editor.textView.revealLine(line) }
            return
        }
        library.open(place, animated: true, line: line)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        PageSession.saveAll()
        // Waits for those saves, sends them, then lets go of the socket.
        SyncController.shared.didEnterBackground()
        AppDelegate.scheduleRefresh()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        SyncController.shared.willEnterForeground()
        // Peers only in the foreground (M9-1); going away flushes them in sync's background task.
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
