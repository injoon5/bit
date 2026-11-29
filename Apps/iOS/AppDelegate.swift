import UIKit
import BackgroundTasks
import BitKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    static let refreshTask = "dev.ij5.bit.refresh"

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        AppSetup.install()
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

    static let pageActivity = "dev.ij5.bit.page"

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
        let nav = UINavigationController(rootViewController: library)
        nav.navigationBar.prefersLargeTitles = true
        window.rootViewController = nav
        window.makeKeyAndVisible()
        self.window = window

        let restored = session.stateRestorationActivity?.userInfo?["page"] as? String
        let launchAction = connectionOptions.shortcutItem
        let startup = AppDelegate.startOnce()
        Task { @MainActor in
            await startup.value
            if await LaunchHooks.start(library: library) { return }
            if let launchAction {
                self.perform(launchAction)
            } else if let place = await App.launchPage() {
                library.open(place, animated: false)
            } else if let restored, App.store.page(restored)?.trashedAt == nil, App.store.page(restored) != nil {
                library.open(restored, animated: false)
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
            UIApplicationShortcutItem(type: "today", localizedTitle: "Today", localizedSubtitle: nil,
                                      icon: UIApplicationShortcutIcon(systemImageName: "sun.max"), userInfo: nil),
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

    /// The page on top comes back after the system ends the app.
    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        guard let nav = window?.rootViewController as? UINavigationController,
              let editor = nav.topViewController as? EditorViewController, let id = editor.pageId else { return nil }
        let activity = NSUserActivity(activityType: Self.pageActivity)
        activity.userInfo = ["page": id]
        return activity
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        NotificationCenter.default.post(name: .bitSaveNow, object: nil)
        // After the editors' saves (their writes are awaited there): send them, then let go of the socket.
        DispatchQueue.main.async { SyncController.shared.didEnterBackground() }
        AppDelegate.scheduleRefresh()
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        SyncController.shared.willEnterForeground()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        NotificationCenter.default.post(name: .bitSaveNow, object: nil)
    }
}

extension Notification.Name {
    /// Editors save unsaved edits now (backgrounding).
    static let bitSaveNow = Notification.Name("bit.saveNow")
}

/// Local settings (per device).
enum Settings {
    /// Q-A: "Open to: Library / Today".
    static var openToToday: Bool {
        get { UserDefaults.standard.bool(forKey: "BitOpenToToday") }
        set { UserDefaults.standard.set(newValue, forKey: "BitOpenToToday") }
    }
}
