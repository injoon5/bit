import UIKit
import Symbols

/// A page's share link as a control: the link itself, with a link glyph, in a
/// capsule. A tap anywhere on it copies the link, and the capsule says so: the
/// glyph turns into a checkmark, the link slides out for "Copied", a tint
/// sweeps across, and there is the success tap. A moment later it is the link
/// again.
///
/// The link is what you came to this row for, so it is the control (before, it
/// was gray text beside a 22 pt glyph).
///
/// A button, not a bare `UIControl`: UIKit gives a single tap on a button to
/// the button, ahead of the tap recognizers around it, and a button sends
/// `.primaryActionTriggered` for it; a bare control is sure of neither.
final class LinkCapsule: UIButton {
    /// What the capsule shows (`bit-server.you.workers.dev/s/kyoto`).
    var link = "" { didSet { label.text = link } }
    /// Puts the link on the pasteboard.
    var onCopy: (() -> Void)?

    static let height: CGFloat = 40
    private let sweep = CAGradientLayer()
    private let clip = UIView()
    private let glyph = UIImageView(image: UIImage(systemName: "link"))
    private let label = UILabel()
    private let copied = UILabel()
    private var showingCopied = false
    private var revert: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = Self.height / 2
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.opacity = 0
        layer.addSublayer(sweep)
        glyph.preferredSymbolConfiguration = .init(pointSize: 15, weight: .semibold)
        glyph.contentMode = .center
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        label.font = .preferredFont(forTextStyle: .callout)
        label.lineBreakMode = .byTruncatingMiddle
        copied.text = "Copied"
        copied.font = .preferredFont(forTextStyle: .callout).withWeight(.semibold)
        copied.alpha = 0
        addSubview(glyph)
        addSubview(clip)
        clip.addSubview(label)
        clip.addSubview(copied)
        accessibilityLabel = "Copy Share Link"
        isAccessibilityElement = true
        accessibilityTraits = .button
        addAction(UIAction { [weak self] _ in self?.copyLink() }, for: .primaryActionTriggered)
        addAction(UIAction { _ in Haptics.prepare() }, for: .touchDown)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in self.applyColors() }
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        applyColors()
    }

    private func applyColors() {
        backgroundColor = showingCopied ? tintColor.withAlphaComponent(0.16) : (isHighlighted ? .secondarySystemFill : .tertiarySystemFill)
        glyph.tintColor = showingCopied ? tintColor : .secondaryLabel
        label.textColor = .label
        copied.textColor = tintColor
        let tint = tintColor.resolvedColor(with: traitCollection)
        sweep.colors = [tint.withAlphaComponent(0).cgColor, tint.withAlphaComponent(0.3).cgColor, tint.withAlphaComponent(0).cgColor]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: 12, y: 0, width: 22, height: bounds.height)
        clip.frame = CGRect(x: 42, y: 0, width: max(0, bounds.width - 42 - 16), height: bounds.height)
        placeLabels()
    }

    /// The link in its place and "Copied" a line below, or the link a line up and "Copied" in its place.
    private func placeLabels() {
        let slide = UIAccessibility.isReduceMotionEnabled ? 0 : clip.bounds.height * 0.7
        label.frame = clip.bounds.offsetBy(dx: 0, dy: showingCopied ? -slide : 0)
        copied.frame = clip.bounds.offsetBy(dx: 0, dy: showingCopied ? 0 : slide)
        label.alpha = showingCopied ? 0 : 1
        copied.alpha = showingCopied ? 1 : 0
    }

    /// The capsule gives a little under the finger and springs back.
    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            applyColors()
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(springDuration: 0.3, bounce: 0.25, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
    }

    private func copyLink() {
        onCopy?()
        Haptics.success()
        show(copied: true)
        revert?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.show(copied: false) }
        revert = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Shows "Copied" (and back). Also for screenshots (`-BitShow copylink`).
    func show(copied on: Bool) {
        let again = on && showingCopied
        showingCopied = on
        let reduce = UIAccessibility.isReduceMotionEnabled
        // The glyph draws into a checkmark and back (the system's symbol transition).
        if !again, let image = UIImage(systemName: on ? "checkmark" : "link") {
            if reduce { glyph.image = image } else { glyph.setSymbolImage(image, contentTransition: .replace.downUp) }
        }
        if reduce || again {
            placeLabels()
            applyColors()
        } else {
            UIView.animate(springDuration: 0.36, bounce: 0.18, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.placeLabels()
                self.applyColors()
            }
        }
        guard on, !reduce else { return }
        // A tint runs across the capsule once, left to right.
        let band = bounds.width * 0.6
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sweep.frame = CGRect(x: 0, y: 0, width: band, height: bounds.height)
        CATransaction.commit()
        let run = CABasicAnimation(keyPath: "position.x")
        run.fromValue = -band / 2
        run.toValue = bounds.width + band / 2
        let shown = CAKeyframeAnimation(keyPath: "opacity")
        shown.values = [0, 1, 1, 0]
        shown.keyTimes = [0, 0.15, 0.8, 1]
        let group = CAAnimationGroup()
        group.animations = [run, shown]
        group.duration = 0.6
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        sweep.add(group, forKey: "sweep")
    }
}

/// "Page Link Copied": a small glass pill at the top of the screen, for a copy
/// that has no control of its own to answer with (a menu's Copy Share Link, a
/// link preview's Copy Page Link). It drops in on a spring, its link glyph
/// draws into a checkmark, and it leaves by itself. It never takes a touch.
@MainActor
enum CopyToast {
    private static weak var shown: ToastView?
    /// Screenshots (`-BitShow copylink:toast`): the pill stays.
    static var staysForChecks = false

    static func show(_ text: String, in window: UIWindow?) {
        guard let window = window ?? UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        shown?.dismiss(animated: false)
        let toast = ToastView(text: text)
        shown = toast
        window.addSubview(toast)
        let size = toast.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        let width = min(size.width, window.bounds.width - 40)
        toast.frame = CGRect(x: ((window.bounds.width - width) / 2).rounded(), y: top(in: window), width: width, height: ToastView.height)
        toast.present()
    }

    /// Just under the navigation bar on top (a sheet's, when one shows), so the
    /// pill never sits on the bar's own glass; under the status bar without one.
    private static func top(in window: UIWindow) -> CGFloat {
        var top = window.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        let nav = top as? UINavigationController ?? top?.navigationController
        guard let bar = nav?.navigationBar, nav?.isNavigationBarHidden == false, bar.window === window else {
            return window.safeAreaInsets.top + 6
        }
        return bar.convert(bar.bounds, to: window).maxY + 8
    }
}

final class ToastView: UIView {
    static let height: CGFloat = 40
    private let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let glyph = UIImageView(image: UIImage(systemName: "link"))
    private let label = UILabel()
    private var leave: DispatchWorkItem?

    init(text: String) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        glass.layer.cornerRadius = Self.height / 2
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        glyph.preferredSymbolConfiguration = .init(pointSize: 14, weight: .semibold)
        glyph.setContentHuggingPriority(.required, for: .horizontal)
        label.text = text
        label.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        let stack = UIStackView(arrangedSubviews: [glyph, label])
        stack.spacing = 7
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        glass.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 15),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -17),
            stack.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func present() {
        let reduce = UIAccessibility.isReduceMotionEnabled
        alpha = 0
        if !reduce { transform = CGAffineTransform(translationX: 0, y: -18).scaledBy(x: 0.9, y: 0.9) }
        UIView.animate(springDuration: 0.42, bounce: 0.28, initialSpringVelocity: 0, delay: 0, options: []) {
            self.alpha = 1
            self.transform = .identity
        }
        // The link becomes a checkmark once it has landed.
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduce ? 0 : 0.24)) { [weak self] in
            guard let self, let check = UIImage(systemName: "checkmark") else { return }
            if reduce { self.glyph.image = check } else { self.glyph.setSymbolImage(check, contentTransition: .replace.downUp) }
        }
        guard !CopyToast.staysForChecks else { return }
        let work = DispatchWorkItem { [weak self] in self?.dismiss(animated: true) }
        leave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.7, execute: work)
    }

    func dismiss(animated: Bool) {
        leave?.cancel()
        leave = nil
        guard animated, superview != nil else { return removeFromSuperview() }
        UIView.animate(withDuration: 0.22, animations: {
            self.alpha = 0
            self.transform = CGAffineTransform(translationX: 0, y: -8)
        }, completion: { _ in self.removeFromSuperview() })
    }
}
