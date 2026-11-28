import AppKit
import BitKit
import BitTextKit

/// One main window: stock split view with a `.sidebar` item and the editor.
final class MainWindowController: NSWindowController, NSToolbarDelegate {

    let splitViewController = NSSplitViewController()
    let sidebar = SidebarViewController()
    let editor = EditorViewController()

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 820),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = false
        window.toolbarStyle = .unified
        window.setFrameAutosaveName("BitMainWindow")
        super.init(window: window)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 340
        sidebarItem.allowsFullHeightLayout = true
        let editorItem = NSSplitViewItem(viewController: editor)
        editorItem.minimumThickness = 420
        // The editor never slides under the sidebar (research §2, option A).
        editorItem.automaticallyAdjustsSafeAreaInsets = false
        splitViewController.addSplitViewItem(sidebarItem)
        splitViewController.addSplitViewItem(editorItem)
        splitViewController.splitView.autosaveName = "BitSplit"
        window.contentViewController = splitViewController
        window.setContentSize(NSSize(width: 1180, height: 820))
        window.center()

        let toolbar = NSToolbar(identifier: "BitMainToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        sidebar.onSelect = { [weak self] page in self?.open(page) }
        let options = LaunchOptions.current
        if let font = options.font { editor.setFont(font) }
        let initial = SidebarPage.all.first { $0.id == (options.page ?? "sample") } ?? SidebarPage.sample
        sidebar.select(initial)
        open(initial)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func open(_ page: SidebarPage) {
        guard let text = page.text?() else { return }
        editor.load(text)
        window?.title = page.title
        window?.subtitle = page.parentTitle ?? ""
    }

    @objc func runBenchmarks(_ sender: Any?) {
        Task { await MacBench(window: self).run(["open", "scroll", "caret", "ime"]) }
    }

    // MARK: - Toolbar

    private static let fontItem = NSToolbarItem.Identifier("bit.font")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, Self.fontItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard id == Self.fontItem else { return nil }
        // M0: a stock menu toolbar item. M1 replaces it with the "Aa" NSPopover (PLAN §1).
        let item = NSMenuToolbarItem(itemIdentifier: id)
        item.label = "Page"
        item.toolTip = "Page font and width"
        item.image = NSImage(systemSymbolName: "textformat", accessibilityDescription: "Page")
        item.showsIndicator = false
        let menu = NSMenu()
        menu.addItem(withTitle: "SF Pro", action: #selector(EditorViewController.useSFPro(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "New York", action: #selector(EditorViewController.useNewYork(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        for width in PageWidth.allCases {
            let mi = menu.addItem(withTitle: width.rawValue.capitalized, action: #selector(EditorViewController.setPageWidth(_:)), keyEquivalent: "")
            mi.representedObject = width.rawValue
        }
        item.menu = menu
        return item
    }
}
