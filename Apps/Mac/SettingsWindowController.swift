import AppKit
import SwiftUI

/// bit ▸ Settings… (⌘,): a Settings window like the system's own apps. Panes
/// are toolbar items (General, Journal, Sync); the title is the pane's name;
/// the window grows or shrinks to each pane's form and opens on the last one
/// used. Changes apply at once; it has no Minimize or Zoom.
final class SettingsWindowController: NSWindowController, NSToolbarDelegate {
    static let lastPaneKey = "BitSettingsPane"

    private let onEditTemplate: () -> Void
    private var hosts: [SettingsPane: NSHostingController<SettingsPaneView>] = [:]
    private(set) var pane: SettingsPane
    private var sizeObservation: NSKeyValueObservation?

    init(onEditTemplate: @escaping () -> Void) {
        self.onEditTemplate = onEditTemplate
        pane = UserDefaults.standard.string(forKey: Self.lastPaneKey).flatMap(SettingsPane.init(rawValue:)) ?? .general
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("bit-settings")
        super.init(window: window)
        let toolbar = NSToolbar(identifier: "BitSettingsToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        show(pane, animate: false)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Shows a pane: the window keeps its top edge and takes the form's height.
    func show(_ pane: SettingsPane, animate: Bool = true) {
        guard let window else { return }
        self.pane = pane
        UserDefaults.standard.set(pane.rawValue, forKey: Self.lastPaneKey)
        let host = hosts[pane] ?? {
            let h = NSHostingController(rootView: SettingsPaneView(pane: pane, onEditTemplate: onEditTemplate))
            h.sizingOptions = [.preferredContentSize]
            hosts[pane] = h
            return h
        }()
        let top = window.frame.maxY
        let left = window.frame.minX
        window.contentViewController = host
        window.title = pane.title
        window.toolbar?.selectedItemIdentifier = NSToolbarItem.Identifier(pane.rawValue)
        fit(host, top: top, left: left, animate: animate && window.isVisible)
        // A form that changes height (signing in lists the devices) resizes the window too.
        sizeObservation = host.observe(\.preferredContentSize, options: [.new]) { [weak self, weak host] _, _ in
            MainActor.assumeIsolated {
                guard let self, let host, let w = self.window, w.contentViewController === host else { return }
                self.fit(host, top: w.frame.maxY, left: w.frame.minX, animate: w.isVisible)
            }
        }
    }

    private func fit(_ host: NSViewController, top: CGFloat, left: CGFloat, animate: Bool) {
        guard let window else { return }
        host.view.layoutSubtreeIfNeeded()
        var size = host.preferredContentSize
        if size.height < 1 { size = host.view.fittingSize }
        // Full-size content: once in the window, the form's size counts the toolbar above it.
        let height = max(size.height, 160)
        let frame = NSRect(x: left, y: top - height, width: max(size.width, 500), height: height)
        guard frame != window.frame else { return }
        window.setFrame(frame, display: true, animate: animate)
    }

    // MARK: - Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map { NSToolbarItem.Identifier($0.rawValue) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let pane = SettingsPane(rawValue: id.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = pane.title
        item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
        item.target = self
        item.action = #selector(paneClicked(_:))
        return item
    }

    @objc private func paneClicked(_ sender: NSToolbarItem) {
        guard let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue), pane != self.pane else { return }
        show(pane)
    }
}
