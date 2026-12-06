import UIKit
import SwiftUI
import BitKit

/// A Recent card: icon, title, a few lines of the page, when it was edited.
final class RecentCardCell: UICollectionViewCell {
    private let icon = UIImageView()
    private let title = UILabel()
    private let preview = UILabel()
    private let date = UILabel()
    /// The inset-grouped lists' rounding in iOS 27, which the cards match. No
    /// public API reads it (S-19): a list cell's background configuration says
    /// 0, the section's corners are drawn by the list itself.
    static let cornerRadius: CGFloat = 26

    override init(frame: CGRect) {
        super.init(frame: frame)
        var bg = UIBackgroundConfiguration.listCell()
        bg.backgroundColor = .secondarySystemGroupedBackground
        bg.cornerRadius = Self.cornerRadius
        backgroundConfiguration = bg
        icon.preferredSymbolConfiguration = .init(textStyle: .title3)
        icon.contentMode = .left
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.adjustsFontForContentSizeCategory = true
        preview.font = .preferredFont(forTextStyle: .caption1)
        preview.textColor = .secondaryLabel
        preview.numberOfLines = 3
        date.font = .preferredFont(forTextStyle: .caption2)
        date.textColor = .tertiaryLabel
        let stack = UIStackView(arrangedSubviews: [icon, title, preview, UIView(), date])
        stack.axis = .vertical
        stack.spacing = 4
        stack.setCustomSpacing(8, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ r: RecentPage) {
        icon.image = UIImage(systemName: r.summary.symbol)
        icon.tintColor = r.summary.tint ?? .tintColor
        title.text = r.summary.displayTitle
        preview.text = r.preview
        date.text = r.updatedAt.formatted(.relative(presentation: .named))
        accessibilityLabel = "\(r.summary.displayTitle), edited \(date.text ?? "")"
        isAccessibilityElement = true
    }
}

/// A Library row whose title, when too long for the row, fades out at its
/// end instead of ending in an ellipsis (the owner's note), so what follows it
/// (a count, the pin) stays clear.
final class FadingListCell: UICollectionViewListCell {
    private let fade = CAGradientLayer()

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let text = (contentConfiguration as? UIListContentConfiguration)?.text,
              let label = Self.label(in: contentView, text: text) else { return }
        // The list's content view places its label in its own layout pass: run it first,
        // so the label has its real width (measured before it, every title was masked away).
        contentView.layoutIfNeeded()
        let clipped = label.bounds.width > 0 && label.intrinsicContentSize.width > label.bounds.width + 0.5
        guard clipped else { if label.layer.mask != nil { label.layer.mask = nil }; return }
        let width = min(28, label.bounds.width / 3)
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        if rtl { fade.startPoint = CGPoint(x: 1, y: 0.5); fade.endPoint = CGPoint(x: 0, y: 0.5) }
        fade.locations = [0, NSNumber(value: Double(1 - width / max(1, label.bounds.width))), 1]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = label.bounds
        CATransaction.commit()
        if label.layer.mask !== fade { label.layer.mask = fade }
    }

    /// The configuration's title label (the list content view's own subview).
    private static func label(in view: UIView, text: String) -> UILabel? {
        for v in view.subviews {
            if let l = v as? UILabel, l.text == text { return l }
            if let l = label(in: v, text: text) { return l }
        }
        return nil
    }
}

extension UIListContentConfiguration {
    /// A Library row's title: one line, clipped, which `FadingListCell` fades out.
    var oneFadingLine: Self {
        var c = self
        c.textProperties.numberOfLines = 1
        c.textProperties.lineBreakMode = .byClipping
        return c
    }
}

/// The pin on a pinned row's trailing edge: `pin.fill` in `secondaryLabel`,
/// a 44 pt target; a tap unpins.
final class PinButton: UIButton {
    init(unpin: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: 28, height: 44))
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "pin.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        c.baseForegroundColor = .secondaryLabel
        c.contentInsets = .zero
        configuration = c
        accessibilityLabel = "Unpin"
        addAction(UIAction { _ in unpin() }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: 28, height: 44) }

    /// 44 pt wide for the finger, though it takes 28 in the row.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: 0).contains(point)
    }
}

/// The tasks-left ring and count on the Today row. A ring is the one piece the
/// SDK has no stock control for (UIProgressView is a bar only).
final class TasksLeftView: UIView {
    private let ring: RingView
    private let count = UILabel()

    init(done: Int, total: Int) {
        ring = RingView(fraction: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
        super.init(frame: .zero)
        isAccessibilityElement = false
        count.text = String(total - done)
        count.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        count.adjustsFontForContentSizeCategory = true
        count.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [ring, count])
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            ring.widthAnchor.constraint(equalToConstant: 16),
            ring.heightAnchor.constraint(equalToConstant: 16),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
}

/// The ring itself: a track and the done fraction in the tint color.
final class RingView: UIView {
    private let track = CAShapeLayer()
    private let progress = CAShapeLayer()
    private let fraction: CGFloat

    init(fraction: CGFloat) {
        self.fraction = fraction
        super.init(frame: .zero)
        for l in [track, progress] {
            l.fillColor = nil
            l.lineWidth = 3
            layer.addSublayer(l)
        }
        progress.lineCap = .round
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.updateColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let path = UIBezierPath(arcCenter: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        track.path = path
        progress.path = path
        progress.strokeEnd = fraction
        updateColors()
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateColors()
    }

    private func updateColors() {
        track.strokeColor = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection).cgColor
        progress.strokeColor = tintColor.resolvedColor(with: traitCollection).cgColor
    }
}
