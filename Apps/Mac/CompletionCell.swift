import AppKit
import BitKit
import BitTextKit

/// The selected row the way menus and Spotlight draw it: an accent-colored
/// rounded rect with white text, even though the table is never first
/// responder (focus stays in the text view or the search field).
final class HighlightRowView: NSTableRowView {
    private let radius: CGFloat
    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isEmphasized: Bool { get { true } set {} }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor.selectedContentBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }
}

/// A completion or Open Quickly row. `.menu`: one line (icon, title, path in
/// secondary text), menu metrics. `.spotlight`: title over path, Spotlight's
/// larger rows.
final class CompletionCell: NSTableCellView {
    enum Style { case menu, spotlight }
    static let menuRowHeight: CGFloat = 24
    static let spotlightRowHeight: CGFloat = 40

    /// A `.menu` row's leading pad (also the space after the icon) and icon slot.
    private static let menuPad: CGFloat = 6
    private static let menuIcon: CGFloat = 18
    /// Where a `.menu` row's title starts.
    static let menuTextOffset: CGFloat = menuPad + menuIcon + menuPad

    private let style: Style
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private var tint: NSColor?
    private var matched: [Range<Int>] = []

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        title.lineBreakMode = .byTruncatingTail
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.textColor = .secondaryLabelColor
        title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row: NSStackView
        switch style {
        case .menu:
            title.font = .menuFont(ofSize: 0)
            subtitle.font = .menuFont(ofSize: 0)
            icon.symbolConfiguration = .init(pointSize: 13, weight: .regular)
            row = NSStackView(views: [icon, title, subtitle])
            row.spacing = Self.menuPad
            row.setCustomSpacing(8, after: title)
            icon.widthAnchor.constraint(equalToConstant: Self.menuIcon).isActive = true
        case .spotlight:
            title.font = .systemFont(ofSize: 14)
            subtitle.font = .systemFont(ofSize: 11)
            icon.symbolConfiguration = .init(pointSize: 17, weight: .regular)
            let text = NSStackView(views: [title, subtitle])
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 1
            row = NSStackView(views: [icon, text])
            row.spacing = 10
            icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        }
        row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: style == .menu ? Self.menuPad : 8),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        textField = title
        imageView = icon
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ item: CompletionItem) {
        title.stringValue = item.title
        matched = item.matched
        subtitle.stringValue = item.subtitle
        subtitle.isHidden = item.subtitle.isEmpty
        icon.image = item.emoji.map(Self.image(emoji:)) ?? NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        tint = item.tint
        updateColors()
    }

    /// An emoji drawn as the row's icon.
    private static func image(emoji: String) -> NSImage {
        let text = emoji as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14)]
        let size = text.size(withAttributes: attributes)
        return NSImage(size: size, flipped: false) { rect in
            text.draw(at: rect.origin, withAttributes: attributes)
            return true
        }
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateColors() }
    }

    private func updateColors() {
        let selected = backgroundStyle == .emphasized
        title.textColor = selected ? .alternateSelectedControlTextColor : .labelColor
        // The characters the query matched, in bold.
        if !matched.isEmpty, let font = title.font {
            let text = NSMutableAttributedString(string: title.stringValue, attributes: [.font: font, .foregroundColor: title.textColor ?? .labelColor])
            let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            for r in matched where r.upperBound <= text.length {
                text.addAttribute(.font, value: bold, range: NSRange(location: r.lowerBound, length: r.count))
            }
            title.attributedStringValue = text
        }
        subtitle.textColor = selected ? .alternateSelectedControlTextColor.withAlphaComponent(0.75) : .secondaryLabelColor
        icon.contentTintColor = selected ? .alternateSelectedControlTextColor : (tint ?? .secondaryLabelColor)
    }

    /// The width a `.menu` row needs for its full title and path.
    static func menuWidth(for item: CompletionItem) -> CGFloat {
        let font = NSFont.menuFont(ofSize: 0)
        let t = (item.title as NSString).size(withAttributes: [.font: font]).width
        let s = item.subtitle.isEmpty ? 0 : (item.subtitle as NSString).size(withAttributes: [.font: font]).width + 8
        return menuTextOffset + t + s + 8
    }
}
