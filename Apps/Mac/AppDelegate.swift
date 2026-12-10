import AppKit
import SwiftUI
import BitKit
import BitTextKit

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate { NSApp.delegate as! AppDelegate }

    private(set) var windows: [MainWindowController] = []
    private var trashWindow: TrashWindowController?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before any window: every scroll edge under a bar is soft.
        SoftEdges.install()
        switch LaunchOptions.current.appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        // First: window restoration builds editors right after this method.
        Self.openStore()
        if let path = LaunchOptions.current.openFile {
            DispatchQueue.main.async { MarkdownViewerController.open(URL(fileURLWithPath: path)) }
        }
        NSApp.mainMenu = MainMenu.build()
        AppSetup.install()
        Nearby.install()
        MacCollectionPane.openInNewWindow = { id in AppDelegate.shared.newWindow(.page(id)) }
        MacCollectionPane.didCopyLink = { window in MainActor.assumeIsolated { CopyToast.show("Page Link Copied", in: window) } }
        MacCollectionPane.trash = { id in
            MainActor.assumeIsolated {
                if let wc = NSApp.keyWindow?.windowController as? MainWindowController { wc.trash(id) }
                else { PageUndo.trash(id, undoManager: NSApp.keyWindow?.undoManager) }
            }
        }
        // A page link's token opens its page in the key window.
        CollectionSupport.openPage = { id in
            if let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? NSApp.mainWindow?.windowController as? MainWindowController {
                wc.open(id)
            } else {
                AppDelegate.shared.newWindow(.page(id))
            }
        }
    }

    /// Opens the store, asking until it opens: a copy of the file is kept aside first, and the
    /// alert offers Try Again, Show in Finder and Quit. Never an empty new store, which would
    /// look like lost notes and could sync deletes.
    private static func openStore() {
        while true {
            do {
                try App.open()
                return
            } catch {
                StoreOpenFailure.keepCopy()
                let alert = NSAlert()
                alert.alertStyle = .critical
                alert.messageText = StoreOpenFailure.title
                alert.informativeText = StoreOpenFailure.message(for: error)
                alert.addButton(withTitle: "Try Again")
                alert.addButton(withTitle: "Show in Finder")
                alert.addButton(withTitle: "Quit")
                NSApp.activate()
                switch alert.runModal() {
                case .alertFirstButtonReturn: continue
                case .alertSecondButtonReturn:
                    NSWorkspace.shared.activateFileViewerSelecting([StoreOpenFailure.recoveryFolder ?? App.databaseURL])
                default: exit(0)
                }
            }
        }
    }

    /// `kill` (SIGTERM) quits like ⌘Q: the last edit is saved and the agent socket removed.
    private var terminateSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if LaunchHooks.runTextKit1TripTest() { return }
        signal(SIGTERM, SIG_IGN)
        let quit = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        quit.setEventHandler { NSApp.terminate(nil) }
        quit.resume()
        terminateSignal = quit
        Updates.install()
        let options = LaunchOptions.current
        Task { @MainActor in
            await App.prepare()
            if options.startsSync { SyncController.shared.launch(); ShareService.shared.start() }
            AgentServer.start()
            // Started by the `bit` tool for an agent's write: no window until you open one.
            if options.noWindow, windows.isEmpty { return }
            // Started to open a markdown file (Finder): only its window, as Preview would.
            if windows.isEmpty, !MarkdownViewerController.all.isEmpty { return }
            let launchPlace = await App.launchPage()
            // Restored windows (state restoration) come back by themselves.
            let wc: MainWindowController
            if let first = windows.first {
                wc = first
                if let launchPlace { wc.open(launchPlace) }
            } else {
                var place = launchPlace
                if place == nil { place = (try? await App.store.dailyPage(DailyNotes.today()).id).map(Place.page) }
                wc = newWindow(place)
            }
            // `-BitBackground YES`: tests that must not take focus from the person using the Mac.
            if !options.background { NSApp.activate() }
            LaunchHooks.run(wc)
        }
    }

    // MARK: - Windows

    @discardableResult
    func newWindow(_ place: Place?, show: Bool = true) -> MainWindowController {
        let wc = MainWindowController()
        LaunchHooks.configure(wc)
        if let place { wc.open(place, recordHistory: false) }
        windows.append(wc)
        if show { wc.showWindow(nil) }
        return wc
    }

    func windowClosed(_ wc: MainWindowController) {
        windows.removeAll { $0 === wc }
    }

    /// The frontmost bit window (or a new one).
    var current: MainWindowController {
        if let wc = NSApp.mainWindow?.windowController as? MainWindowController { return wc }
        if let wc = windows.first { return wc }
        return newWindow(nil)
    }

    @objc func newWindowAction(_ sender: Any?) {
        let page = (NSApp.mainWindow?.windowController as? MainWindowController)?.pageId
        newWindow(page.map(Place.page))
    }

    @objc func openQuickly(_ sender: Any?) {
        let wc = current
        QuickOpenController.shared.show(for: wc)
    }

    private var settingsWindow: SettingsWindowController?

    /// bit ▸ Settings… (⌘,): General, Journal and Sync panes (SwiftUI forms).
    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController { [weak self] in
                self?.editDailyTemplate(nil)
                self?.current.window?.makeKeyAndOrderFront(nil)
            }
        }
        settingsWindow?.showWindow(nil)
    }

    var settingsWindowController: SettingsWindowController? { settingsWindow }

    /// bit ▸ About bit: the standard panel; the credits are the wordmark over a line of text.
    @objc func showAbout(_ sender: Any?) {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let credits = NSMutableAttributedString()
        let mark = NSTextAttachment()
        mark.image = Self.wordmark(height: 22)
        credits.append(NSAttributedString(attachment: mark))
        credits.append(NSAttributedString(string: "\n\nA personal notes app. Your notes are Markdown, on your devices.",
                                          attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                       .foregroundColor: NSColor.secondaryLabelColor]))
        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    /// bit ▸ Acknowledgements: third-party licenses (Apps/Shared/Acknowledgements.swift).
    @objc func showAcknowledgements(_ sender: Any?) {
        AcknowledgementsWindowController.shared.showWindow(nil)
    }

    /// The wordmark (ShareCard's geometry) in the label colour, its caret vermilion;
    /// drawn when shown, so it follows light and dark.
    private static func wordmark(height: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: height * 872 / 608, height: height), flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let caret = dark ? CGColor(srgbRed: 1, green: 0x5A / 255, blue: 0x2B / 255, alpha: 1) : ShareCard.juhong
            ShareCard.drawWordmark(height: height, origin: .zero, ctx: ctx, ink: NSColor.labelColor.cgColor, caret: caret)
            return true
        }
    }

    // MARK: - Markdown files

    /// Finder's Open (bit is the default app for markdown), Open With, a drop on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where MarkdownFile.opens(url) {
            MarkdownViewerController.open(url)
        }
    }

    /// File ▸ Open File… (⇧⌘O): markdown and text files in the viewer.
    @objc func openFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MarkdownImport.types
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { MarkdownViewerController.open(url) }
    }

    /// File ▸ Open Recent: the files the viewer opened, newest first.
    @objc func openRecentFile(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        MarkdownViewerController.open(url)
    }

    @objc func clearRecentFiles(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    /// No untitled documents: bit's documents are its pages.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    // MARK: - Dock menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        guard App.isOpen else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: "New Page", action: #selector(dockNewPage(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: Place.todayTitle, action: #selector(dockToday(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Quickly…", action: #selector(openQuickly(_:)), keyEquivalent: "").target = self
        return menu
    }

    @objc private func dockNewPage(_ sender: Any?) {
        NSApp.activate()
        let wc = current
        wc.window?.makeKeyAndOrderFront(nil)
        wc.newPage(nil)
    }

    @objc private func dockToday(_ sender: Any?) {
        NSApp.activate()
        let wc = current
        wc.window?.makeKeyAndOrderFront(nil)
        wc.goToday(nil)
    }

    @objc func showTrash(_ sender: Any?) {
        if trashWindow == nil { trashWindow = TrashWindowController() }
        trashWindow?.showWindow(nil)
    }

    @objc func editDailyTemplate(_ sender: Any?) {
        Task { @MainActor in
            guard let template = try? await App.store.dailyTemplate() else { return }
            current.open(template.id)
        }
    }

    @objc func exportAllMarkdown(_ sender: Any?) {
        MarkdownExportFlow.run(rootId: nil, name: Export.allName, window: NSApp.mainWindow)
    }

    // MARK: - Handoff

    func application(_ application: NSApplication, willContinueUserActivityWithType userActivityType: String) -> Bool {
        userActivityType == Nearby.activityType
    }

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard let (place, line) = Nearby.place(of: userActivity) else { return false }
        Nearby.open(place, line: line, activate: true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag, App.isOpen else { return true }
        if windows.isEmpty {
            // Started without a window (`-BitNoWindow`, by the `bit` tool): open as a normal launch would.
            Task { @MainActor in
                let place = (try? await App.store.dailyPage(DailyNotes.today()).id).map(Place.page)
                self.newWindow(place).window?.makeKeyAndOrderFront(nil)
            }
        } else {
            _ = current.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    /// Quitting waits for the last saves (a page's or a journal day's edit
    /// from under half a second ago) to reach the store. With nothing in
    /// flight it quits at once: a quit from inside a main-actor task (bench,
    /// export, snapshot) would otherwise wait for a reply that can't run.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MarkdownViewerController.saveAll(finishing: true)
        PageSession.saveAll()
        guard PageSession.isWriting else { return .terminateNow }
        Task { @MainActor in
            await PageSession.writesFinished()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        AgentServer.stop()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // While the store-open alert is up (it activates the app), nothing reads the store.
        guard App.isOpen else { return }
        // A device may have joined the vault meanwhile (Nearby).
        PeerController.shared.refresh()
    }

    func applicationWillResignActive(_ notification: Notification) {
        MarkdownViewerController.saveAll()
        PageSession.saveAll()
    }
}

/// Window restoration (WWDC26 289): each window comes back with its page.
final class WindowRestorer: NSObject, NSWindowRestoration {
    static func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
                              completionHandler: @escaping (NSWindow?, (any Error)?) -> Void) {
        var place = restored(MainWindowController.pageKey, day: MainWindowController.dayKey, in: state)
        if let id = place?.pageId, App.store.pageOrUnsavedDay(id) == nil { place = nil }
        let wc = AppDelegate.shared.newWindow(place, show: false)
        // A split comes back with both pages and the focused one.
        if var split = restored(MainWindowController.splitPageKey, day: MainWindowController.splitDayKey, in: state) {
            if let id = split.pageId, App.store.pageOrUnsavedDay(id) == nil { split = place ?? .journal }
            wc.restoreSplit(split, active: state.decodeInteger(forKey: MainWindowController.activePaneKey))
        }
        completionHandler(wc.window, nil)
    }

    /// A pane's place: a day by its date (made or unsaved), else by its id.
    private static func restored(_ key: String, day dayKey: String, in state: NSCoder) -> Place? {
        if let day = state.decodeObject(of: NSString.self, forKey: dayKey) as String?, DailyNotes.date(fromISO: day) != nil {
            return .day(day)
        }
        return (state.decodeObject(of: NSString.self, forKey: key) as String?).flatMap(Place.init(id:))
    }
}

