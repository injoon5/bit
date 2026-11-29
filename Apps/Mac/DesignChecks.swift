import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// `-BitShow designcheck`: the design pass's menu and keyboard behavior,
/// checked in process (no system events) and logged. Scratch stores only.
@MainActor
enum DesignChecks {
    static func run(_ wc: MainWindowController) async {
        func pause() async { try? await Task.sleep(for: .milliseconds(300)) }
        guard let window = wc.window, let id = wc.pageId else { benchLog("design: no page"); return }
        let tv = wc.editor.textView


        // Format check marks: inside **quiet**, and a line format.
        let q = (tv.string as NSString).range(of: "quiet")
        tv.setSelectedRange(NSRange(location: q.location + 2, length: 0))
        let bold = NSMenuItem(title: "Bold", action: #selector(BitTextView.formatBold(_:)), keyEquivalent: "")
        let italic = NSMenuItem(title: "Italic", action: #selector(BitTextView.formatItalic(_:)), keyEquivalent: "")
        _ = tv.validateMenuItem(bold); _ = tv.validateMenuItem(italic)
        benchLog("design: in **quiet**: Bold \(bold.state == .on) Italic \(italic.state == .on)")
        let list = NSMenuItem(title: "Bulleted List", action: #selector(BitTextView.formatLine(_:)), keyEquivalent: "")
        list.tag = EditCommands.LineFormat.allCases.firstIndex(of: .bullet)!
        tv.formatLine(list)
        let line = (tv.string as NSString).substring(with: (tv.string as NSString).lineRange(for: tv.selectedRange()))
        _ = tv.validateMenuItem(list)
        benchLog("design: Format > Bulleted List: line now \(line.prefix(20).debugDescription), checked \(list.state == .on), undo \(tv.undoManager?.undoMenuItemTitle ?? "-")")
        tv.undoManager?.undo()

        // Insert ▸ Divider at the end.
        wc.editor.focusEnd()
        let divider = NSMenuItem(title: "Divider", action: #selector(BitTextView.insertBlock(_:)), keyEquivalent: "")
        divider.tag = SlashCommand.allCases.firstIndex(of: .divider)!
        tv.insertBlock(divider)
        benchLog("design: Insert > Divider: ends with \((tv.string as NSString).substring(from: max(0, (tv.string as NSString).length - 8)).debugDescription), undo \(tv.undoManager?.undoMenuItemTitle ?? "-")")
        tv.undoManager?.undo()

        // View: AppKit retitles Show/Hide Sidebar as it validates it (Toolbar is ViewMenuDelegate's).
        let sidebarItem = NSMenuItem(title: "Show Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "")
        _ = wc.splitViewController.validateUserInterfaceItem(sidebarItem)
        benchLog("design: sidebar item with the sidebar open: \(sidebarItem.title)")

        // Settings panes: the window follows each form's height.
        AppDelegate.shared.showSettings(nil)
        for pane in SettingsPane.allCases {
            AppDelegate.shared.settingsWindowController?.show(pane, animate: false)
            await pause()
            if let w = AppDelegate.shared.settingsWindowController?.window {
                benchLog("design: settings \(pane.rawValue): title \(w.title) frame \(w.frame.size) top \(w.frame.maxY)")
            }
        }
        AppDelegate.shared.settingsWindowController?.close()

        // Duplicate, then Move To the top level, then the sidebar's menu.
        wc.duplicatePage(nil)
        await pause()
        benchLog("design: duplicate opened \(wc.pageId.flatMap { App.store.summary($0)?.title } ?? "-")")
        benchLog("design: sidebar menu: \(wc.sidebar.menuTitles(for: wc.pageId ?? id))")
        benchLog("design: share items \(PageShare.items(id).map { "\($0)".components(separatedBy: "/").last ?? "" })")

        // Tasks: the list takes the keys; the right-click menu reschedules.
        wc.showTasks(nil)
        await pause()
        await pause()
        benchLog("design: tasks first responder is table \(String(describing: type(of: window.firstResponder!)))")
        NSApp.terminate(nil)
    }
}
