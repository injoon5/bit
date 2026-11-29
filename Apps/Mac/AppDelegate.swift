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
        let options = LaunchOptions.current
        switch options.appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        NSApp.mainMenu = MainMenu.build()
        _ = App.store
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let options = LaunchOptions.current
        PDFRendering.installMathRenderer()
        if UserDefaults.standard.bool(forKey: "BitTripTextKit1") {
            // Guard self-test: touching layoutManager must be caught (asserts in Debug).
            let wc = newWindow(pageId: nil)
            let tv = wc.editor.textView
            benchLog("before: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
            _ = tv.layoutManager
            benchLog("after: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
            NSApp.terminate(nil)
            return
        }
        Task { @MainActor in
            await App.prepare()
            SyncController.shared.launch(); ShareService.shared.start()
            observeTemplateRequests()
            let launchPage = await App.launchPage()
            // Restored windows (state restoration) come back by themselves.
            let wc: MainWindowController
            if let first = windows.first {
                wc = first
                if let launchPage { wc.open(launchPage) }
            } else {
                var page = launchPage
                if page == nil { page = try? await App.store.dailyPage(DailyNotes.today()).id }
                wc = newWindow(pageId: page)
            }
            // `-BitBackground YES`: tests that must not take focus from the person using the Mac.
            if !UserDefaults.standard.bool(forKey: "BitBackground") { NSApp.activate() }
            if ProcessInfo.processInfo.environment["BIT_DEBUG_LAYOUT"] != nil {
                try? await Task.sleep(for: .seconds(1))
                let w = wc.window!
                benchLog("window frame \(w.frame) contentLayoutRect \(w.contentLayoutRect)")
                benchLog("editor view \(wc.editor.view.convert(wc.editor.view.bounds, to: nil)) safe \(wc.editor.view.safeAreaInsets)")
                benchLog("scroll \(wc.editor.scrollView.convert(wc.editor.scrollView.bounds, to: nil)) insets \(wc.editor.scrollView.contentInsets) auto \(wc.editor.scrollView.automaticallyAdjustsContentInsets)")
            }
            runLaunchTasks(wc, options: options)
        }
    }

    private func runLaunchTasks(_ wc: MainWindowController, options: LaunchOptions) {
        // Real-input tests: this editor's own input source (e.g. 2-Set Korean),
        // without touching the system's.
        if let source = UserDefaults.standard.string(forKey: "BitInputSource") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                wc.window?.makeFirstResponder(wc.editor.textView)
                wc.editor.textView.inputContext?.selectedKeyboardInputSource = source
                benchLog("input source \(wc.editor.textView.inputContext?.selectedKeyboardInputSource ?? "nil")")
            }
        }
        // `-BitShow cursors|hits`: the overlay self-checks (PLAN §20.6), logged.
        if let what = UserDefaults.standard.string(forKey: "BitShow"), what == "cursors" || what == "hits" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1500))
                guard let window = wc.window else { return }
                let lines = what == "cursors" ? OverlayChecks.cursorReport(in: window) : await OverlayChecks.hitReport(in: window)
                for line in lines { benchLog("\(what): \(line)") }
            }
            return
        }
        // `-BitShow propreorder|addproperty [-BitSnapshot path]`: the properties grid mid-drag, or
        // the Add Property sheet with a name completing (the sheet is drawn to `<path>-sheet.png`).
        if let what = UserDefaults.standard.string(forKey: "BitShow"), what == "propreorder" || what == "addproperty" {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let window = wc.window, let grid = MacPropertiesView.first(in: window) else { benchLog("no properties grid"); return }
                grid.showForScreenshot(what)
                try? await Task.sleep(for: .milliseconds(900))
                if let path = UserDefaults.standard.string(forKey: "BitSnapshot") {
                    if what == "addproperty", let sheet = window.attachedSheet {
                        let popup = OverlayChecks.all(NSPopUpButton.self, in: sheet.contentView ?? NSView()).first
                        benchLog("addproperty: type preset to \(popup?.titleOfSelectedItem ?? "none")")
                        Snapshot.write(window: sheet, to: path.replacingOccurrences(of: ".png", with: "-sheet.png"))
                    }
                    Snapshot.write(window: window, to: path)
                    if UserDefaults.standard.bool(forKey: "BitQuitAfterSnapshot") { NSApp.terminate(nil) }
                }
            }
            return
        }
        // `-BitShow …` without `-BitSnapshot`: open it for a real screenshot (tools/rectshot.sh).
        if UserDefaults.standard.string(forKey: "BitSnapshot") == nil, let what = UserDefaults.standard.string(forKey: "BitShow") {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                wc.showForScreenshot(what)
            }
        }
        if let path = UserDefaults.standard.string(forKey: "BitSnapshot") {
            let caret = UserDefaults.standard.string(forKey: "BitCaretAfter")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                if let caret { wc.editor.placeCaret(after: caret, selectingThrough: UserDefaults.standard.string(forKey: "BitSelectThrough")) }
                if let popover = UserDefaults.standard.string(forKey: "BitShow") { wc.showForScreenshot(popover) }
                let fraction = UserDefaults.standard.double(forKey: "BitScrollFraction")
                if fraction > 0 {
                    let sv = wc.editor.scrollView
                    let maxY = (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height
                    sv.contentView.scroll(to: NSPoint(x: 0, y: maxY * fraction))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                try? await Task.sleep(for: .milliseconds(900))
                if let window = wc.window { Snapshot.write(window: window, to: path) }
                if UserDefaults.standard.bool(forKey: "BitQuitAfterSnapshot") { NSApp.terminate(nil) }
            }
        }
        if let path = UserDefaults.standard.string(forKey: "BitExportMarkdown") {
            Task { @MainActor in
                do {
                    let zip = try await Export.zip(pages: App.store.pagesForExport(), rootId: nil, name: "bit-export")
                    try? FileManager.default.removeItem(atPath: path)
                    try FileManager.default.copyItem(at: zip, to: URL(fileURLWithPath: path))
                    benchLog("markdown export \(path)")
                } catch { benchLog("markdown export failed: \(error)") }
                NSApp.terminate(nil)
            }
            return
        }
        if options.exportPDF != nil {
            Task { @MainActor in
                await PDFRendering.runFromLaunchArgument(font: options.font ?? .newYork)
                NSApp.terminate(nil)
            }
            return
        }
        if !options.bench.isEmpty {
            Task { @MainActor in
                await MacBench(window: wc).run(options.bench)
                if options.quitAfterBench { NSApp.terminate(nil) }
            }
        }
    }

    // MARK: - Windows

    @discardableResult
    func newWindow(pageId: String?, show: Bool = true) -> MainWindowController {
        let wc = MainWindowController(pageId: pageId)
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
        return newWindow(pageId: nil)
    }

    @objc func newWindowAction(_ sender: Any?) {
        let page = (NSApp.mainWindow?.windowController as? MainWindowController)?.pageId
        newWindow(pageId: page)
    }

    @objc func openQuickly(_ sender: Any?) {
        let wc = current
        QuickOpenController.shared.show(for: wc)
    }

    private var settingsWindow: NSWindow?

    /// bit ▸ Settings… (⌘,): Sync and Devices, a SwiftUI form.
    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SyncSettingsView().frame(width: 460).frame(minHeight: 260))
            host.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: host)
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func showTrash(_ sender: Any?) {
        if trashWindow == nil { trashWindow = TrashWindowController() }
        trashWindow?.showWindow(nil)
    }

    private var templateObserver: NSObjectProtocol?

    /// Settings ▸ Journal ▸ Edit Daily Template.
    func observeTemplateRequests() {
        templateObserver = NotificationCenter.default.addObserver(forName: JournalSettings.openTemplate, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.editDailyTemplate(nil)
                self?.current.window?.makeKeyAndOrderFront(nil)
            }
        }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { _ = current.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        for wc in windows { wc.editor.saveNow() }
    }

    func applicationWillResignActive(_ notification: Notification) {
        for wc in windows { wc.editor.saveNow() }
    }
}

/// Window restoration (WWDC26 289): each window comes back with its page.
final class WindowRestorer: NSObject, NSWindowRestoration {
    static func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
                              completionHandler: @escaping (NSWindow?, (any Error)?) -> Void) {
        let page = state.decodeObject(of: NSString.self, forKey: MainWindowController.pageKey) as String?
        let wc = AppDelegate.shared.newWindow(pageId: page.flatMap { App.store.page($0) != nil || $0.hasPrefix(":") ? $0 : nil }, show: false)
        completionHandler(wc.window, nil)
    }
}

/// The menu bar. Standard items use standard selectors so AppKit validates them.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu(title: "bit")
        app.addItem(withTitle: "About bit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        app.addItem(services)
        app.addItem(.separator())
        app.addItem(withTitle: "Hide bit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit bit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app, to: main)

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Page", action: #selector(MainWindowController.newPage(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "New Subpage", action: #selector(MainWindowController.newSubpage(_:)), keyEquivalent: "n")
            .keyEquivalentModifierMask = [.command, .option]
        file.addItem(withTitle: "New Collection", action: #selector(MainWindowController.newCollection(_:)), keyEquivalent: "")
        file.addItem(withTitle: "New Window", action: #selector(AppDelegate.newWindowAction(_:)), keyEquivalent: "N")
        file.addItem(.separator())
        // ⌘K is Insert Link (the macOS text convention); quick open is ⌘O (M1-3).
        file.addItem(withTitle: "Open Quickly…", action: #selector(AppDelegate.openQuickly(_:)), keyEquivalent: "o")
        file.addItem(withTitle: "Open in New Window", action: #selector(MainWindowController.openInNewWindow(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // Like a document app's File ▸ Revert To: the page's kept versions (M2-9).
        let revert = file.addItem(withTitle: "Revert To", action: nil, keyEquivalent: "")
        let revertMenu = NSMenu(title: "Revert To")
        revertMenu.delegate = RevertMenuDelegate.shared
        revert.submenu = revertMenu
        file.addItem(.separator())
        file.addItem(withTitle: "Export as Markdown…", action: #selector(MainWindowController.exportMarkdown(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export All as Markdown…", action: #selector(AppDelegate.exportAllMarkdown(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export Collection as CSV…", action: #selector(EditorViewController.exportCSV(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export as PDF…", action: #selector(EditorViewController.exportPDF(_:)), keyEquivalent: "p")
            .keyEquivalentModifierMask = [.command, .shift]
        file.addItem(.separator())
        file.addItem(withTitle: "Print…", action: #selector(EditorViewController.printPage(_:)), keyEquivalent: "p")
        file.addItem(.separator())
        file.addItem(withTitle: "Move to Trash", action: #selector(MainWindowController.trashPage(_:)), keyEquivalent: "")
        add(file, to: main)

        let edit = NSMenu(title: "Edit")
        edit.delegate = EditMenuCleaner.shared
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        let f = findMenu.addItem(withTitle: "Find…", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "f")
        f.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        let n = findMenu.addItem(withTitle: "Find Next", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "g")
        n.tag = Int(NSFindPanelAction.next.rawValue)
        let p = findMenu.addItem(withTitle: "Find Previous", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "G")
        p.tag = Int(NSFindPanelAction.previous.rawValue)
        find.submenu = findMenu
        edit.addItem(find)
        add(edit, to: main)

        let format = NSMenu(title: "Format")
        format.addItem(withTitle: "Bold", action: #selector(BitTextView.formatBold(_:)), keyEquivalent: "b")
        format.addItem(withTitle: "Italic", action: #selector(BitTextView.formatItalic(_:)), keyEquivalent: "i")
        format.addItem(withTitle: "Link to Page…", action: #selector(BitTextView.insertPageLink(_:)), keyEquivalent: "k")
        format.addItem(withTitle: "Task", action: #selector(BitTextView.formatTask(_:)), keyEquivalent: "L")
        format.addItem(.separator())
        format.addItem(withTitle: "Add Property", action: #selector(EditorViewController.addProperty(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Turn into Collection", action: #selector(EditorViewController.toggleCollection(_:)), keyEquivalent: "")
        format.addItem(.separator())
        format.addItem(withTitle: "SF Pro", action: #selector(EditorViewController.useSFPro(_:)), keyEquivalent: "")
        format.addItem(withTitle: "New York", action: #selector(EditorViewController.useNewYork(_:)), keyEquivalent: "")
        format.addItem(.separator())
        for width in PageWidth.allCases {
            let mi = format.addItem(withTitle: width.rawValue.capitalized, action: #selector(EditorViewController.setPageWidth(_:)), keyEquivalent: "")
            mi.representedObject = width.rawValue
        }
        add(format, to: main)

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.command, .control]
        view.addItem(withTitle: "Focus Mode", action: #selector(MainWindowController.toggleFocusMode(_:)), keyEquivalent: "")
        view.addItem(.separator())
        view.addItem(withTitle: "Trash", action: #selector(AppDelegate.showTrash(_:)), keyEquivalent: "")
        add(view, to: main)

        let go = NSMenu(title: "Go")
        go.addItem(withTitle: "Back", action: #selector(MainWindowController.goBack(_:)), keyEquivalent: "[")
        go.addItem(withTitle: "Forward", action: #selector(MainWindowController.goForward(_:)), keyEquivalent: "]")
        go.addItem(.separator())
        go.addItem(withTitle: "Today", action: #selector(MainWindowController.goToday(_:)), keyEquivalent: "t")
        let prev = go.addItem(withTitle: "Previous Day", action: #selector(MainWindowController.previousDay(_:)), keyEquivalent: "[")
        prev.keyEquivalentModifierMask = [.command, .option]
        let next = go.addItem(withTitle: "Next Day", action: #selector(MainWindowController.nextDay(_:)), keyEquivalent: "]")
        next.keyEquivalentModifierMask = [.command, .option]
        let journal = go.addItem(withTitle: "Journal", action: #selector(MainWindowController.showJournal(_:)), keyEquivalent: "j")
        journal.keyEquivalentModifierMask = [.command, .shift]
        let tasks = go.addItem(withTitle: "Tasks", action: #selector(MainWindowController.showTasks(_:)), keyEquivalent: "k")
        tasks.keyEquivalentModifierMask = [.command, .shift]
        let date = go.addItem(withTitle: "Go to Date…", action: #selector(MainWindowController.goToDate(_:)), keyEquivalent: "d")
        date.keyEquivalentModifierMask = [.command, .shift]
        go.addItem(.separator())
        go.addItem(withTitle: "Edit Daily Template", action: #selector(AppDelegate.editDailyTemplate(_:)), keyEquivalent: "")
        add(go, to: main)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(window, to: main)
        NSApp.windowsMenu = window

        let debug = NSMenu(title: "Debug")
        debug.addItem(withTitle: "Run Editor Benchmarks", action: #selector(MainWindowController.runBenchmarks(_:)), keyEquivalent: "")
        add(debug, to: main)
        return main
    }

    private static func add(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}

/// Fills File ▸ Revert To with the key window's page versions when it opens.
final class RevertMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = RevertMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? NSApp.mainWindow?.windowController as? MainWindowController,
              let pageId = wc.pageId else {
            menu.addItem(withTitle: "No Page", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        let revisions = App.store.revisions(pageId)
        guard !revisions.isEmpty else {
            menu.addItem(withTitle: "No Earlier Versions", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for r in revisions.prefix(30) {
            let item = menu.addItem(withTitle: RevisionLabels.title(r), action: #selector(MainWindowController.revertToRevision(_:)), keyEquivalent: "")
            item.subtitle = RevisionLabels.detail(r)
            item.representedObject = NSNumber(value: r.id)
            item.target = wc
        }
    }
}
