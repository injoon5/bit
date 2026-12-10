import AppKit
import BitKit
import BitTextKit

/// The sidebar's bottom bar: "New Page", like the design (a stock split item
/// accessory). Lined up with the tree: the `+` is centered on the top-level
/// rows' icons and the label starts where their titles start.
final class SidebarFooterController: NSSplitViewItemAccessoryViewController {
    private let row: SidebarActionRow
    private var plusCenter: NSLayoutConstraint!
    private var labelLeading: NSLayoutConstraint!
    private var bottomInset: NSLayoutConstraint!
    private var topInset: NSLayoutConstraint!

    init(target: MainWindowController) {
        row = SidebarActionRow(title: "New Page", symbol: "plus", target: target, action: #selector(MainWindowController.newPage(_:)))
        super.init(nibName: nil, bundle: nil)
        let root = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(row)
        plusCenter = row.icon.centerXAnchor.constraint(equalTo: root.leadingAnchor, constant: 24)
        labelLeading = row.label.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 44)
        // The + sits as far from the window's bottom edge, and from the top of
        // this bar, as from the window's left edge.
        bottomInset = row.icon.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16)
        topInset = row.icon.topAnchor.constraint(equalTo: root.topAnchor, constant: 16)
        NSLayoutConstraint.activate([
            plusCenter, labelLeading, bottomInset, topInset,
            row.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -8),
            row.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor),
        ])
        view = root
        // Rows scrolling under the bar fade out instead of being cut off.
        preferredScrollEdgeEffectStyle = .soft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Positions from the outline, in window coordinates.
    func align(iconCenter: CGFloat, titleLeft: CGFloat) {
        guard view.window != nil else {
            DispatchQueue.main.async { [weak self] in
                if self?.view.window != nil { self?.align(iconCenter: iconCenter, titleLeft: titleLeft) }
            }
            return
        }
        let c = view.convert(NSPoint(x: iconCenter, y: 0), from: nil).x.rounded()
        let l = view.convert(NSPoint(x: titleLeft, y: 0), from: nil).x.rounded()
        if abs(plusCenter.constant - c) > 0.5 { plusCenter.constant = c }
        if abs(labelLeading.constant - l) > 0.5 { labelLeading.constant = l }
        // Window x of the glyph's left edge = its distance from the window's left edge.
        let glyphWidth = row.icon.image?.size.width ?? 12
        let inset = (iconCenter - glyphWidth / 2).rounded()
        // This view's bottom may sit above the window's bottom edge; measure from the window.
        let ownBottom = view.convert(NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY : 0), to: nil).y
        let constant = -(inset - ownBottom).rounded()
        if abs(bottomInset.constant - constant) > 0.5 { bottomInset.constant = constant }
        if abs(topInset.constant - inset) > 0.5 { topInset.constant = inset }
    }
}

/// A clickable row: a symbol and a title. The owner positions both.
final class SidebarActionRow: NSControl {
    let icon = NSImageView()
    let label: NSTextField

    init(title: String, symbol: String, target: AnyObject, action: Selector) {
        label = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        self.target = target
        self.action = action
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        icon.imageScaling = .scaleNone
        icon.contentTintColor = .secondaryLabelColor
        label.textColor = .secondaryLabelColor
        for v in [icon, label] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: icon.trailingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        let hug = icon.leadingAnchor.constraint(equalTo: leadingAnchor)
        hug.priority = .defaultLow
        hug.isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.5
        guard let window, let next = window.nextEvent(matching: [.leftMouseUp]) else { alphaValue = 1; return }
        alphaValue = 1
        if bounds.contains(convert(next.locationInWindow, from: nil)) { sendAction(action, to: target) }
    }

    override func accessibilityPerformPress() -> Bool { sendAction(action, to: target) }
}

/// A zero-height top accessory on the editor pane that asks for the soft
/// scroll edge effect (a progressive blur under the toolbar). The page has no
/// fill of its own, so at rest the toolbar and page match, like Finder.
/// (On macOS 27 a window showing its title needs the scroll views' own soft
/// style too: `SoftEdges`.)
final class SoftEdgeAccessory: NSSplitViewItemAccessoryViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
        let v = NSView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 0).isActive = true
        view = v
        preferredScrollEdgeEffectStyle = .soft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The search field at the top of the sidebar. It is a launcher: clicking it
/// (or ⌘O) opens the Open Quickly panel right over it, where typing happens.
final class SidebarSearchController: NSSplitViewItemAccessoryViewController {
    let field = LauncherSearchField()

    init() {
        super.init(nibName: nil, bundle: nil)
        field.placeholderString = "Search"
        field.controlSize = .large
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .large))
        field.translatesAutoresizingMaskIntoConstraints = false
        field.onActivate = { [weak self] in
            guard let self, let wc = self.view.window?.windowController as? MainWindowController else { return }
            QuickOpenController.shared.show(for: wc)
        }
        let root = NSView()
        root.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            field.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            field.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -8),
        ])
        view = root
        automaticallyAppliesContentInsets = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// A stock search field that never takes focus itself: a click opens the panel.
final class LauncherSearchField: NSSearchField {
    var onActivate: (() -> Void)?
    override func mouseDown(with event: NSEvent) { onActivate?() }
    override var acceptsFirstResponder: Bool { false }
    override func accessibilityPerformPress() -> Bool { onActivate?(); return true }
}
