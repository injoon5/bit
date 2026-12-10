import AppKit
import BitKit
import BitTextKit

/// The menu bar, in the HIG's order: bit, File, Edit, Insert, Format, View,
/// Go, Window, Help. Standard items use the standard selectors, so AppKit
/// validates them (and flips Show/Hide titles); every toolbar item and every
/// context-menu command has an item here, so Help's search finds it.
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        add(appMenu(), to: main)
        add(fileMenu(), to: main)
        add(editMenu(), to: main)
        add(insertMenu(), to: main)
        add(formatMenu(), to: main)
        add(viewMenu(), to: main)
        add(goMenu(), to: main)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        add(window, to: main)
        NSApp.windowsMenu = window

        // AppKit puts its search field at the top: it finds every menu command.
        let help = NSMenu(title: "Help")
        add(help, to: main)
        NSApp.helpMenu = help

        #if DEBUG
        let debug = NSMenu(title: "Debug")
        debug.addItem(withTitle: "Run Editor Benchmarks", action: #selector(MainWindowController.runBenchmarks(_:)), keyEquivalent: "")
        add(debug, to: main)
        #endif
        return main
    }

    private static func appMenu() -> NSMenu {
        let app = NSMenu(title: "bit")
        app.addItem(withTitle: "About bit", action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        app.addItem(withTitle: Acknowledgements.title, action: #selector(AppDelegate.showAcknowledgements(_:)), keyEquivalent: "")
        app.addItem(Updates.menuItem())
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        app.addItem(services)
        app.addItem(.separator())
        app.addItem(withTitle: "Hide bit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit bit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return app
    }

    private static func fileMenu() -> NSMenu {
        let file = NSMenu(title: "File")
        // Open on <Device> appears after Open in Split View while a device is near.
        file.delegate = Nearby.FileMenuDelegate.shared
        file.addItem(withTitle: "New Page", action: #selector(MainWindowController.newPage(_:)), keyEquivalent: "n")
        file.addItem(withTitle: "New Subpage", action: #selector(MainWindowController.newSubpage(_:)), keyEquivalent: "n")
            .keyEquivalentModifierMask = [.command, .option]
        file.addItem(withTitle: "New Collection", action: #selector(MainWindowController.newCollection(_:)), keyEquivalent: "")
        file.addItem(withTitle: "New Task", action: #selector(MainWindowController.newTask(_:)), keyEquivalent: "")
        file.addItem(withTitle: "New Window", action: #selector(AppDelegate.newWindowAction(_:)), keyEquivalent: "N")
        file.addItem(.separator())
        // ⌘K is Link to Page (the macOS text convention); quick open is ⌘O.
        file.addItem(withTitle: "Open Quickly…", action: #selector(AppDelegate.openQuickly(_:)), keyEquivalent: "o")
        // Markdown files, in the viewer (MarkdownViewer.swift).
        file.addItem(withTitle: "Open File…", action: #selector(AppDelegate.openFile(_:)), keyEquivalent: "O")
        let recent = file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "")
        recent.submenu = NSMenu(title: "Open Recent")
        recent.submenu?.delegate = RecentFilesMenuDelegate.shared
        file.addItem(withTitle: "Open in New Tab", action: #selector(MainWindowController.openInNewTab(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Open in New Window", action: #selector(MainWindowController.openInNewWindow(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Open in Split View", action: #selector(MainWindowController.openInSplitView(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        // ⌘E is Use Selection for Find.
        file.addItem(withTitle: "Edit File", action: #selector(MarkdownViewerController.toggleEditing(_:)), keyEquivalent: "E")
        file.addItem(.separator())
        file.addItem(withTitle: "Rename…", action: #selector(MainWindowController.renamePage(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Edit Query…", action: #selector(MainWindowController.editSearchQuery(_:)), keyEquivalent: "")
        let move = file.addItem(withTitle: "Move To", action: nil, keyEquivalent: "")
        move.submenu = NSMenu(title: "Move To")
        move.submenu?.delegate = MoveToMenuDelegate.shared
        file.addItem(withTitle: "Duplicate", action: #selector(MainWindowController.duplicatePage(_:)), keyEquivalent: "S")
        file.addItem(withTitle: "Pin", action: #selector(MainWindowController.togglePin(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Icon & Color…", action: #selector(MainWindowController.showIconPicker(_:)), keyEquivalent: "")
        // Like a document app's File ▸ Revert To: the page's kept versions.
        let revert = file.addItem(withTitle: "Revert To", action: nil, keyEquivalent: "")
        revert.submenu = NSMenu(title: "Revert To")
        revert.submenu?.delegate = RevertMenuDelegate.shared
        file.addItem(.separator())
        file.addItem(withTitle: "Share…", action: #selector(MainWindowController.sharePage(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Copy Page Link", action: #selector(MainWindowController.copyPageLink(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Import Markdown…", action: #selector(MainWindowController.importMarkdown(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Import into bit", action: #selector(MarkdownViewerController.importIntoBit(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export as Markdown…", action: #selector(MainWindowController.exportMarkdown(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export All as Markdown…", action: #selector(AppDelegate.exportAllMarkdown(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export Collection as CSV…", action: #selector(EditorViewController.exportCSV(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Export as PDF…", action: #selector(EditorViewController.exportPDF(_:)), keyEquivalent: "p")
            .keyEquivalentModifierMask = [.command, .shift]
        file.addItem(.separator())
        file.addItem(withTitle: "Print…", action: #selector(EditorViewController.printPage(_:)), keyEquivalent: "p")
        file.addItem(.separator())
        let trash = file.addItem(withTitle: "Move to Trash", action: #selector(MainWindowController.trashPage(_:)), keyEquivalent: MenuKeys.delete)
        trash.keyEquivalentModifierMask = .command
        return file
    }

    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.delegate = EditMenuCleaner.shared
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        // The editor's structure commands (BitTextView+Menus): ⌃⇧→/← take over AppKit's second
        // binding for "select to the line's end/start" (⇧⌘→/← still do that).
        let selection = NSMenu(title: "Selection")
        selection.addItem(withTitle: "Expand Selection", action: #selector(BitTextView.expandSelection(_:)), keyEquivalent: MenuKeys.right)
            .keyEquivalentModifierMask = [.control, .shift]
        selection.addItem(withTitle: "Shrink Selection", action: #selector(BitTextView.shrinkSelection(_:)), keyEquivalent: MenuKeys.left)
            .keyEquivalentModifierMask = [.control, .shift]
        selection.addItem(.separator())
        selection.addItem(withTitle: "Select Line", action: #selector(NSResponder.selectLine(_:)), keyEquivalent: "l")
        selection.addItem(withTitle: "Select Paragraph", action: #selector(NSResponder.selectParagraph(_:)), keyEquivalent: "")
        add(selection, to: edit)
        edit.addItem(withTitle: "Move Line Up", action: #selector(BitTextView.moveLineUp(_:)), keyEquivalent: MenuKeys.up)
            .keyEquivalentModifierMask = [.command, .option]
        edit.addItem(withTitle: "Move Line Down", action: #selector(BitTextView.moveLineDown(_:)), keyEquivalent: MenuKeys.down)
            .keyEquivalentModifierMask = [.command, .option]
        edit.addItem(.separator())

        // Tasks: the selected task's context-menu commands, in the menu bar too (HIG Context menus).
        edit.addItem(withTitle: "Mark as Done", action: #selector(TasksViewController.markTaskDone(_:)), keyEquivalent: "")
        let reschedule = NSMenu(title: "Reschedule")
        for (n, choice) in Reschedule.choices().enumerated() {
            reschedule.addItem(withTitle: choice.title, action: #selector(TasksViewController.rescheduleTask(_:)), keyEquivalent: "").tag = n
        }
        reschedule.addItem(.separator())
        reschedule.addItem(withTitle: "Pick Date…", action: #selector(TasksViewController.rescheduleTask(_:)), keyEquivalent: "").tag = -1
        reschedule.addItem(withTitle: "Remove Date", action: #selector(TasksViewController.rescheduleTask(_:)), keyEquivalent: "").tag = -2
        add(reschedule, to: edit)
        edit.addItem(.separator())

        // The find bar's own actions (NSTextFinder), as TextEdit's menu sends them.
        let find = NSMenu(title: "Find")
        func findItem(_ title: String, _ action: NSTextFinder.Action, _ key: String, _ mods: NSEvent.ModifierFlags = .command) {
            let item = find.addItem(withTitle: title, action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: key)
            item.tag = action.rawValue
            item.keyEquivalentModifierMask = mods
        }
        findItem("Find…", .showFindInterface, "f")
        findItem("Find and Replace…", .showReplaceInterface, "f", [.command, .option])
        findItem("Find Next", .nextMatch, "g")
        findItem("Find Previous", .previousMatch, "G")
        findItem("Use Selection for Find", .setSearchString, "e")
        find.addItem(withTitle: "Jump to Selection", action: #selector(NSResponder.centerSelectionInVisibleArea(_:)), keyEquivalent: "j")
        add(find, to: edit)

        let spelling = NSMenu(title: "Spelling and Grammar")
        spelling.addItem(withTitle: "Show Spelling and Grammar", action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        spelling.addItem(withTitle: "Check Document Now", action: #selector(NSText.checkSpelling(_:)), keyEquivalent: ";")
        spelling.addItem(.separator())
        spelling.addItem(withTitle: "Check Spelling While Typing", action: #selector(NSTextView.toggleContinuousSpellChecking(_:)), keyEquivalent: "")
        add(spelling, to: edit)

        // Text Replacement is on (it's typing, not formatting); the rest are off for markdown until you turn them on.
        let substitutions = NSMenu(title: "Substitutions")
        substitutions.addItem(withTitle: "Show Substitutions", action: #selector(NSTextView.orderFrontSubstitutionsPanel(_:)), keyEquivalent: "")
        substitutions.addItem(.separator())
        substitutions.addItem(withTitle: "Smart Copy/Paste", action: #selector(NSTextView.toggleSmartInsertDelete(_:)), keyEquivalent: "")
        substitutions.addItem(withTitle: "Smart Quotes", action: #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)), keyEquivalent: "")
        substitutions.addItem(withTitle: "Smart Dashes", action: #selector(NSTextView.toggleAutomaticDashSubstitution(_:)), keyEquivalent: "")
        substitutions.addItem(withTitle: "Text Replacement", action: #selector(NSTextView.toggleAutomaticTextReplacement(_:)), keyEquivalent: "")
        add(substitutions, to: edit)

        let transformations = NSMenu(title: "Transformations")
        transformations.addItem(withTitle: "Make Upper Case", action: #selector(NSResponder.uppercaseWord(_:)), keyEquivalent: "")
        transformations.addItem(withTitle: "Make Lower Case", action: #selector(NSResponder.lowercaseWord(_:)), keyEquivalent: "")
        transformations.addItem(withTitle: "Capitalize", action: #selector(NSResponder.capitalizeWord(_:)), keyEquivalent: "")
        add(transformations, to: edit)

        let speech = NSMenu(title: "Speech")
        speech.addItem(withTitle: "Start Speaking", action: #selector(NSTextView.startSpeaking(_:)), keyEquivalent: "")
        speech.addItem(withTitle: "Stop Speaking", action: #selector(NSTextView.stopSpeaking(_:)), keyEquivalent: "")
        add(speech, to: edit)
        return edit
    }

    /// Insert: the slash commands that add something, for the menu bar and Help's search.
    private static func insertMenu() -> NSMenu {
        let insert = NSMenu(title: "Insert")
        let groups: [[(SlashCommand, String)]] = [
            [(.date, "Date…"), (.table, "Table"), (.image, "Image or PDF…"), (.collection, "Collection View…")],
            [(.code, "Code Block"), (.math, "Math Block"), (.inlineMath, "Inline Math"), (.divider, "Divider")],
        ]
        for (n, group) in groups.enumerated() {
            if n > 0 { insert.addItem(.separator()) }
            for (command, title) in group {
                insert.addItem(withTitle: title, action: #selector(BitTextView.insertBlock(_:)), keyEquivalent: "")
                    .tag = SlashCommand.allCases.firstIndex(of: command)!
            }
        }
        return insert
    }

    private static func formatMenu() -> NSMenu {
        let format = NSMenu(title: "Format")
        format.addItem(withTitle: "Bold", action: #selector(BitTextView.formatBold(_:)), keyEquivalent: "b")
        format.addItem(withTitle: "Italic", action: #selector(BitTextView.formatItalic(_:)), keyEquivalent: "i")
        format.addItem(withTitle: "Code", action: #selector(BitTextView.formatCode(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Link to Page…", action: #selector(BitTextView.insertPageLink(_:)), keyEquivalent: "k")
        format.addItem(withTitle: "Link to Section…", action: #selector(BitTextView.insertSectionLink(_:)), keyEquivalent: "")
        format.addItem(.separator())
        let lines: [(String, EditCommands.LineFormat, String)] = [
            ("Heading", .heading, "1"), ("Subheading", .subheading, "2"), ("Body", .body, "0"),
            ("Bulleted List", .bullet, ""), ("Numbered List", .numbered, ""), ("Quote", .quote, ""),
        ]
        for (title, line, key) in lines {
            let item = format.addItem(withTitle: title, action: #selector(BitTextView.formatLine(_:)), keyEquivalent: key)
            item.tag = EditCommands.LineFormat.allCases.firstIndex(of: line)!
            if !key.isEmpty { item.keyEquivalentModifierMask = [.command, .option] }
        }
        format.addItem(withTitle: "Task", action: #selector(BitTextView.formatTask(_:)), keyEquivalent: "L")
        format.addItem(.separator())
        // Several selected lines become one list or a table.
        format.addItem(withTitle: "Make List", action: #selector(BitTextView.makeBulletList(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Make Tasks", action: #selector(BitTextView.makeTaskList(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Make Numbered List", action: #selector(BitTextView.makeNumberedList(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Make Table", action: #selector(BitTextView.makeTableFromLines(_:)), keyEquivalent: "")
        format.addItem(.separator())
        format.addItem(withTitle: "Add Property", action: #selector(EditorViewController.addProperty(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Turn into Collection", action: #selector(EditorViewController.toggleCollection(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Edit Row Template…", action: #selector(EditorViewController.editRowTemplate(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Remove Row Template", action: #selector(EditorViewController.removeRowTemplate(_:)), keyEquivalent: "")
        format.addItem(.separator())
        let font = NSMenu(title: "Font")
        font.addItem(withTitle: PageFont.sfPro.title, action: #selector(EditorViewController.useSFPro(_:)), keyEquivalent: "")
        font.addItem(withTitle: PageFont.newYork.title, action: #selector(EditorViewController.useNewYork(_:)), keyEquivalent: "")
        add(font, to: format)
        let width = NSMenu(title: "Page Width")
        for w in PageWidth.allCases {
            width.addItem(withTitle: w.title, action: #selector(EditorViewController.setPageWidth(_:)), keyEquivalent: "").representedObject = w.rawValue
        }
        add(width, to: format)
        format.addItem(withTitle: "Page Settings…", action: #selector(MainWindowController.showPageSettings(_:)), keyEquivalent: "")
        return format
    }

    private static func viewMenu() -> NSMenu {
        let view = NSMenu(title: "View")
        view.delegate = ViewMenuDelegate.shared
        // NSSplitViewController and NSWindow retitle these Show/Hide as they validate them.
        view.addItem(withTitle: "Show Sidebar", action: #selector(NSSplitViewController.toggleSidebar(_:)), keyEquivalent: "s")
            .keyEquivalentModifierMask = [.command, .control]
        view.addItem(withTitle: "Show Toolbar", action: #selector(NSWindow.toggleToolbarShown(_:)), keyEquivalent: "t")
            .keyEquivalentModifierMask = [.command, .option]
        view.addItem(withTitle: "Customize Toolbar…", action: #selector(NSWindow.runToolbarCustomizationPalette(_:)), keyEquivalent: "")
        view.addItem(.separator())
        // Retitled Close Split View while the window is split.
        view.addItem(withTitle: "Split View", action: #selector(MainWindowController.toggleSplitView(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Focus Mode", action: #selector(MainWindowController.toggleFocusMode(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Word Count", action: #selector(EditorViewController.toggleWordCount(_:)), keyEquivalent: "")
        view.addItem(.separator())
        // Folding a heading's section: per device, never written to the page.
        for (title, action, key, shift) in [("Fold Section", #selector(BitTextView.foldSection(_:)), MenuKeys.left, false),
                                            ("Unfold Section", #selector(BitTextView.unfoldSection(_:)), MenuKeys.right, false),
                                            ("Fold All", #selector(BitTextView.foldAll(_:)), MenuKeys.left, true),
                                            ("Unfold All", #selector(BitTextView.unfoldAll(_:)), MenuKeys.right, true)] {
            view.addItem(withTitle: title, action: action, keyEquivalent: key).keyEquivalentModifierMask = shift ? [.command, .option, .shift] : [.command, .option]
        }
        view.addItem(.separator())
        // A collection page's views, grouping and filters, filled from the open collection.
        for (title, kind) in [("Collection View", CollectionMenuDelegate.Kind.views), ("Group By", .group)] {
            let item = view.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let sub = NSMenu(title: title)
            sub.delegate = CollectionMenuDelegate.delegate(kind)
            item.submenu = sub
        }
        view.addItem(withTitle: "Filter Rows…", action: #selector(EditorViewController.showCollectionFilters(_:)), keyEquivalent: "")
        view.addItem(.separator())
        // AppKit retitles it (Exit Full Screen) and adds the fn-F twin as a hidden item.
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.command, .control]
        view.addItem(.separator())
        view.addItem(withTitle: "Trash", action: #selector(AppDelegate.showTrash(_:)), keyEquivalent: "")
        return view
    }

    private static func goMenu() -> NSMenu {
        let go = NSMenu(title: "Go")
        go.addItem(withTitle: "Back", action: #selector(MainWindowController.goBack(_:)), keyEquivalent: "[")
        go.addItem(withTitle: "Forward", action: #selector(MainWindowController.goForward(_:)), keyEquivalent: "]")
        go.addItem(.separator())
        go.addItem(withTitle: Place.todayTitle, action: #selector(MainWindowController.goToday(_:)), keyEquivalent: "t")
        go.addItem(withTitle: Place.tasks.title!, action: #selector(MainWindowController.showTasks(_:)), keyEquivalent: "k")
            .keyEquivalentModifierMask = [.command, .shift]
        go.addItem(withTitle: Place.journal.title!, action: #selector(MainWindowController.showJournal(_:)), keyEquivalent: "j")
            .keyEquivalentModifierMask = [.command, .shift]
        go.addItem(.separator())
        go.addItem(withTitle: "Previous Day", action: #selector(MainWindowController.previousDay(_:)), keyEquivalent: "[")
            .keyEquivalentModifierMask = [.command, .option]
        go.addItem(withTitle: "Next Day", action: #selector(MainWindowController.nextDay(_:)), keyEquivalent: "]")
            .keyEquivalentModifierMask = [.command, .option]
        go.addItem(withTitle: "Go to Date…", action: #selector(MainWindowController.goToDate(_:)), keyEquivalent: "d")
            .keyEquivalentModifierMask = [.command, .shift]
        go.addItem(.separator())
        go.addItem(withTitle: "Edit Daily Template", action: #selector(AppDelegate.editDailyTemplate(_:)), keyEquivalent: "")
        return go
    }

    private static func add(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}

/// Key equivalents the menu bar and its actions share.
enum MenuKeys {
    /// ⌫ (Move to Trash is ⌘⌫, as in Finder).
    static let delete = String(Character(UnicodeScalar(NSBackspaceCharacter)!))
    static let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
    static let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
    static let left = String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
    static let right = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
}

/// View: Show Toolbar / Hide Toolbar follows the window (AppKit retitles the
/// sidebar item itself, but not this one).
/// View ▸ Collection View and Group By: the open collection's.
final class CollectionMenuDelegate: NSObject, NSMenuDelegate {
    enum Kind { case views, group }
    let kind: Kind
    private init(_ kind: Kind) { self.kind = kind }
    private static let views = CollectionMenuDelegate(.views)
    private static let group = CollectionMenuDelegate(.group)
    static func delegate(_ kind: Kind) -> CollectionMenuDelegate { kind == .views ? views : group }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? NSApp.mainWindow?.windowController as? MainWindowController
        guard let pane = wc?.editor.collectionPaneForMenus else {
            menu.addItem(withTitle: "No Collection", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        pane.fillMenu(menu, kind == .views ? .views : .group)
    }
}

final class ViewMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = ViewMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        let visible = (NSApp.keyWindow ?? NSApp.mainWindow)?.toolbar?.isVisible ?? true
        menu.items.first { $0.action == #selector(NSWindow.toggleToolbarShown(_:)) }?.title = visible ? "Hide Toolbar" : "Show Toolbar"
    }
}

/// File ▸ Move To: the page tree (Top Level first), without the page itself,
/// its subpages and the journal; the page's current parent is checked.
final class MoveToMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = MoveToMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? NSApp.mainWindow?.windowController as? MainWindowController,
              let id = wc.targetPageId, let page = App.store.summary(id) else {
            menu.addItem(withTitle: "No Page", action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for item in Self.items(moving: page, target: wc) { menu.addItem(item) }
    }

    /// Items for moving `page`: Top Level, then every page it may go into, indented as in the sidebar.
    static func items(moving page: PageSummary, target: AnyObject?) -> [NSMenuItem] {
        let tree = PageTree(App.store.summaries())
        let top = NSMenuItem(title: "Top Level", action: #selector(MainWindowController.moveTo(_:)), keyEquivalent: "")
        top.representedObject = MoveTarget(page: page.id, parent: nil)
        top.state = page.parentId == nil ? .on : .off
        top.target = target
        var out = [top, .separator()]
        func walk(_ nodes: [PageTree.Node], level: Int) {
            for n in nodes where n.id != page.id && n.summary.kind != .daily {
                let item = NSMenuItem(title: n.summary.displayTitle, action: #selector(MainWindowController.moveTo(_:)), keyEquivalent: "")
                item.image = NSImage(systemSymbolName: n.summary.symbol, accessibilityDescription: nil)
                // Page icons say which page is which (macOS 27 hides menu images unless asked).
                item.preferredImageVisibility = .visible
                item.indentationLevel = min(level, 8)
                item.representedObject = MoveTarget(page: page.id, parent: n.id)
                item.state = page.parentId == n.id ? .on : .off
                item.target = target
                out.append(item)
                walk(n.children, level: level + 1)
            }
        }
        walk(tree.roots, level: 0)
        if out.count == 2 { out.removeLast() }
        return out
    }
}

/// Which page goes where (File ▸ Move To's items).
final class MoveTarget: NSObject {
    let page: String
    let parent: String?
    init(page: String, parent: String?) { self.page = page; self.parent = parent }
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
            menu.addItem(withTitle: RevisionLabels.noneTitle, action: nil, keyEquivalent: "").isEnabled = false
            return
        }
        for r in revisions.prefix(RevisionLabels.menuLimit) {
            let item = menu.addItem(withTitle: RevisionLabels.title(r), action: #selector(MainWindowController.revertToRevision(_:)), keyEquivalent: "")
            item.subtitle = RevisionLabels.detail(r)
            item.representedObject = NSNumber(value: r.id)
            item.target = wc
        }
    }
}

/// File ▸ Open Recent: the markdown files the viewer opened (the system's recent documents).
final class RecentFilesMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = RecentFilesMenuDelegate()

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        for url in urls {
            let item = menu.addItem(withTitle: FileManager.default.displayName(atPath: url.path), action: #selector(AppDelegate.openRecentFile(_:)), keyEquivalent: "")
            item.representedObject = url
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            item.preferredImageVisibility = .visible
        }
        if !urls.isEmpty { menu.addItem(.separator()) }
        menu.addItem(withTitle: "Clear Menu", action: urls.isEmpty ? nil : #selector(AppDelegate.clearRecentFiles(_:)), keyEquivalent: "")
    }
}
