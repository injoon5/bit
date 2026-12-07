import AppKit
import BitKit
import UniformTypeIdentifiers

/// A sidebar row: symbol, title and an optional trailing count (Today's tasks left).
/// The count reads with the title: its font (with monospaced digits) at every
/// sidebar size (S-1), and the emphasized text color when the row is selected (S-2).
final class SidebarCell: NSTableCellView {
    let count = NSTextField(labelWithString: "")
    private var iconWidth: NSLayoutConstraint!
    private let pin = NSButton()
    var onUnpin: (() -> Void)?

    init() {
        super.init(frame: .zero)
        let text = FadingLabel(labelWithString: "")
        text.isEditable = false
        text.allowsWritingTools = false         // a rename edits it (no AI)
        text.focusRingType = .none
        // The title gives way first, so the pin after it stays visible.
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        pin.image = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: "Unpin")?
            .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
        pin.isBordered = false
        pin.imagePosition = .imageOnly
        pin.contentTintColor = .secondaryLabelColor
        pin.toolTip = "Unpin"
        pin.target = self
        pin.action = #selector(unpin(_:))
        pin.isHidden = true
        pin.setContentCompressionResistancePriority(.required, for: .horizontal)
        pin.setContentHuggingPriority(.required, for: .horizontal)
        text.translatesAutoresizingMaskIntoConstraints = false
        let iv = NSImageView()
        // A fixed slot keeps titles aligned. Never scale the symbol to fit it:
        // AppKit already sizes sidebar symbols (larger at the top level, smaller
        // when nested), and shrinking wide ones made them look smaller.
        iv.imageScaling = .scaleNone
        iv.translatesAutoresizingMaskIntoConstraints = false
        count.textColor = .secondaryLabelColor
        // The row's own size (your note): a count reads with the title, only quieter.
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        iconWidth = iv.widthAnchor.constraint(equalToConstant: 22)
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        // The row's trailing edge: a count, then the pin, in one slot (a row has one or the other today).
        let trailing = NSStackView(views: [count, pin])
        trailing.spacing = 6
        trailing.detachesHiddenViews = true
        trailing.translatesAutoresizingMaskIntoConstraints = false
        addSubview(iv)
        addSubview(text)
        addSubview(trailing)
        imageView = iv
        textField = text
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            iv.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidth,
            text.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            // A long title fades out before the slot, never under it.
            text.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -6),
            trailing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            trailing.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func showPin(_ on: Bool) { if pin.isHidden == on { pin.isHidden = !on } }

    @objc private func unpin(_ sender: NSButton) { onUnpin?() }

    /// One slot per sidebar size, so titles align at each (S-3): Small 18, Medium 22, Large 26.
    func sizeIconSlot(for style: NSTableView.RowSizeStyle) {
        let width: CGFloat = switch style {
        case .small: 18
        case .large: 26
        default: 22
        }
        if iconWidth.constant != width { iconWidth.constant = width }
    }

    /// AppKit sets the title's font for the row size when the row is added; the count follows it.
    override func layout() {
        super.layout()
        guard let font = textField?.font, count.font?.pointSize != font.pointSize || count.font?.familyName != font.familyName else { return }
        let digits = font.fontDescriptor.addingAttributes([.featureSettings: [[
            NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
            NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
        ]]])
        count.font = NSFont(descriptor: digits, size: font.pointSize) ?? font
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { count.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor }
    }
}

/// A one-line label whose text, when it doesn't fit, fades out over its last points
/// instead of ending in an ellipsis (a gradient mask, only while it's cut and not being edited).
final class FadingLabel: NSTextField {
    static let fade: CGFloat = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        lineBreakMode = .byClipping
        cell?.truncatesLastVisibleLine = false
        maximumNumberOfLines = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var stringValue: String { didSet { needsLayout = true } }
    override var font: NSFont? { didSet { needsLayout = true } }
    override var isEditable: Bool { didSet { needsLayout = true } }

    override func layout() {
        super.layout()
        let cut = !isEditable && (cell?.cellSize.width ?? 0) > bounds.width + 0.5
        guard cut else { if layer?.mask != nil { layer?.mask = nil }; return }
        wantsLayer = true
        let mask = (layer?.mask as? CAGradientLayer) ?? CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        let w = max(bounds.width, 1)
        mask.locations = [0, NSNumber(value: Double(max(0, (w - Self.fade) / w))), 1]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        CATransaction.commit()
        if layer?.mask !== mask { layer?.mask = mask }
    }
}

/// The sidebar's outline: Return and Delete (or ⌘⌫) act on the selected row.
final class SidebarOutlineView: NSOutlineView {
    var onReturn: (() -> Void)?
    var onDelete: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        switch event.keyCode {
        case 36, 76 where mods.isEmpty: onReturn?()                       // Return, Enter
        case 51, 117 where mods.isEmpty || mods == .command: onDelete?()   // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }
}

/// A page on the drag pasteboard: our id (moves in the tree), a link (bit
/// pages take it as text) and a Markdown file promise (Finder, Mail).
nonisolated final class PageDragItem: NSFilePromiseProvider {
    static let pageType = NSPasteboard.PasteboardType("dev.ij5.bit.page")
    var pageId = ""
    var link = ""
    var fileName = "Page.md"
    /// Pinned rows are shortcuts: they drag out, but don't move in the tree.
    var movable = true

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        if movable { types.append(Self.pageType) }
        types.append(.string)
        return types
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .string: link
        case Self.pageType: pageId
        default: super.pasteboardPropertyList(forType: type)
        }
    }
}

/// Clears the sidebar's clicked page once a page menu shown elsewhere closes
/// (its items ran first, as they do in the sidebar).
final class PageMenuCloser: NSObject, NSMenuDelegate {
    static let shared = PageMenuCloser()
    weak var sidebar: SidebarViewController?

    func menuDidClose(_ menu: NSMenu) { sidebar?.pageMenuClosed() }
}
