import AppKit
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
    private var windowController: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let options = LaunchOptions.current
        switch options.appearance {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        NSApp.mainMenu = MainMenu.build()
        let wc = MainWindowController()
        windowController = wc
        wc.showWindow(nil)
        NSApp.activate()

        if UserDefaults.standard.bool(forKey: "BitTripTextKit1") {
            // Guard self-test: touching layoutManager must be caught (asserts in Debug).
            let tv = wc.editor.textView
            benchLog("before: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
            _ = tv.layoutManager
            benchLog("after: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
            NSApp.terminate(nil)
            return
        }
        if let path = UserDefaults.standard.string(forKey: "BitSnapshot") {
            let caret = UserDefaults.standard.string(forKey: "BitCaretAfter")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                if let caret { wc.editor.placeCaret(after: caret, selectingThrough: UserDefaults.standard.string(forKey: "BitSelectThrough")) }
                try? await Task.sleep(for: .milliseconds(700))
                if let window = wc.window { Snapshot.write(window: window, to: path) }
                NSApp.terminate(nil)
            }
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

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

/// The menu bar. Standard items use standard selectors so AppKit validates them.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()

        let app = NSMenu(title: "bit")
        app.addItem(withTitle: "About bit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        file.addItem(withTitle: "Export as PDF…", action: #selector(EditorViewController.exportPDF(_:)), keyEquivalent: "p")
            .keyEquivalentModifierMask = [.command, .shift]
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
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
        find.submenu = findMenu
        edit.addItem(find)
        add(edit, to: main)

        let format = NSMenu(title: "Format")
        format.addItem(withTitle: "SF Pro", action: #selector(EditorViewController.useSFPro(_:)), keyEquivalent: "")
        format.addItem(withTitle: "New York", action: #selector(EditorViewController.useNewYork(_:)), keyEquivalent: "")
        add(format, to: main)

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Toggle Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.command, .control]
        add(view, to: main)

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
