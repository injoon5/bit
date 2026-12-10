import UIKit
import BitKit
import BitTextKit

/// Completion at the caret while the formatting bar is hidden (a hardware keyboard on
/// iPhone or iPad leaves no bar for the strip): a small list under the trigger, or above
/// it near the bottom. ↑ ↓ choose, Return or Tab picks, Esc closes; a tap picks too.
/// The text view keeps focus, so the keys and the IME stay in it.
final class CompletionPopover: UIView {
    var onPick: ((CompletionItem) -> Void)?
    private(set) var items: [CompletionItem] = []
    private(set) var selected = 0
    private let material = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
    private let stack = UIStackView()
    private var rows: [Row] = []

    static let rowHeight: CGFloat = 36
    static let width: CGFloat = 300
    static let maxRows = 6
    private static let inset: CGFloat = 5

    init() {
        super.init(frame: .zero)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
        material.layer.cornerRadius = 12
        material.layer.cornerCurve = .continuous
        material.clipsToBounds = true
        material.layer.borderWidth = 0.5
        material.layer.borderColor = UIColor.separator.cgColor
        addSubview(material)
        stack.axis = .vertical
        stack.spacing = 0
        material.contentView.addSubview(stack)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CompletionPopover, _: UITraitCollection) in
            view.material.layer.borderColor = UIColor.separator.resolvedColor(with: view.traitCollection).cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var selectedItem: CompletionItem? { items.indices.contains(selected) ? items[selected] : nil }

    /// Shows `items` next to `anchor` (the trigger's rect, in `container`), within `area`.
    func show(_ items: [CompletionItem], in container: UIView, anchor: CGRect, area: CGRect) {
        let changed = items != self.items
        self.items = Array(items.prefix(Self.maxRows))
        if changed { selected = 0; rebuild() }
        if superview !== container { container.addSubview(self) }
        let height = CGFloat(self.items.count) * Self.rowHeight + 2 * Self.inset
        let gap: CGFloat = 4
        let below = anchor.maxY + gap
        let y = below + height <= area.maxY || anchor.minY - gap - height < area.minY ? below : anchor.minY - gap - height
        let width = min(Self.width, area.width)
        let x = min(max(anchor.minX - Self.inset - 38, area.minX), area.maxX - width)
        frame = CGRect(x: x, y: y, width: width, height: height)
        material.frame = bounds
        stack.frame = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 12).cgPath
        isHidden = self.items.isEmpty
    }

    func hide() {
        items = []
        removeFromSuperview()
    }

    func move(_ delta: Int) {
        guard !items.isEmpty else { return }
        selected = (selected + delta + items.count) % items.count
        for (i, row) in rows.enumerated() { row.isChosen = i == selected }
    }

    private func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        rows = items.enumerated().map { i, item in
            let row = Row(item)
            row.isChosen = i == selected
            row.addAction(UIAction { [weak self] _ in self?.onPick?(item) }, for: .primaryActionTriggered)
            stack.addArrangedSubview(row)
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
            return row
        }
    }

    /// One row: icon (or emoji), title with the matched characters in bold, subtitle.
    private final class Row: UIControl {
        private let icon = UIImageView()
        private let emoji = UILabel()
        private let title = UILabel()
        private let subtitle = UILabel()
        private let item: CompletionItem

        var isChosen = false { didSet { updateColors() } }

        init(_ item: CompletionItem) {
            self.item = item
            super.init(frame: .zero)
            layer.cornerRadius = 8
            layer.cornerCurve = .continuous
            icon.image = UIImage(systemName: item.symbol)
            icon.preferredSymbolConfiguration = .init(textStyle: .subheadline)
            icon.contentMode = .center
            emoji.text = item.emoji
            emoji.font = .preferredFont(forTextStyle: .subheadline)
            emoji.textAlignment = .center
            subtitle.text = item.subtitle
            subtitle.font = .preferredFont(forTextStyle: .footnote)
            subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            title.setContentHuggingPriority(.required, for: .horizontal)
            let glyph: UIView = item.emoji == nil ? icon : emoji
            let row = UIStackView(arrangedSubviews: [glyph, title, subtitle, UIView()])
            row.spacing = 8
            row.alignment = .center
            row.isUserInteractionEnabled = false
            row.translatesAutoresizingMaskIntoConstraints = false
            addSubview(row)
            NSLayoutConstraint.activate([
                glyph.widthAnchor.constraint(equalToConstant: 22),
                row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                row.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            updateColors()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var isHighlighted: Bool { didSet { updateColors() } }

        private func updateColors() {
            let on = isChosen || isHighlighted
            backgroundColor = on ? .tintColor : .clear
            let primary: UIColor = on ? .white : .label
            title.attributedText = CompletionText.title(item, font: .preferredFont(forTextStyle: .subheadline), color: primary)
            subtitle.textColor = on ? UIColor.white.withAlphaComponent(0.8) : .secondaryLabel
            icon.tintColor = on ? .white : (item.tint ?? .secondaryLabel)
        }
    }
}

/// A completion row's title with the characters the query matched in semibold.
enum CompletionText {
    static func title(_ item: CompletionItem, font: UIFont, color: UIColor? = nil) -> NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font]
        if let color { attributes[.foregroundColor] = color }
        let text = NSMutableAttributedString(string: item.title, attributes: attributes)
        let bold = UIFont.systemFont(ofSize: font.pointSize, weight: .semibold)
        for r in item.matched where r.upperBound <= text.length {
            text.addAttribute(.font, value: bold, range: NSRange(location: r.lowerBound, length: r.count))
        }
        return text
    }
}
