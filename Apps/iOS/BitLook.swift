import UIKit
import BitKit
import BitTextKit

/// Pieces of the editor's own look, for screens outside the text: the task
/// checkbox and the list bullet, drawn by the editor's own `ListMarks` at the
/// iPhone's body size.
enum BitLook {
    /// The iPhone editor's body size and its list geometry.
    static let bodySize: CGFloat = EditorTheme.iPhone.bodySize
    static let bodyLineHeight: CGFloat = EditorTheme.iPhone.lineHeight(for: .paragraph, isTitle: false)
    /// The bullet's slot: the text after `- ` starts this far in.
    static let bulletSlot: CGFloat = EditorMetrics.bulletSlot(size: bodySize)
    /// Where the bullet's dot is centered in its slot.
    static let bulletCenterX: CGFloat = EditorMetrics.bulletCenterX(size: bodySize)
    /// The text's side margin in the editor.
    static let textMargin: CGFloat = EditorMetrics.textMargin

    /// The square box the editor draws for `- [ ]` / `- [x]`: rounded,
    /// a hairline in the tertiary color, or filled with the tint and checked.
    /// Light and dark variants in one asset, so it follows the appearance.
    /// Drawn once per look and size (a footer or Tasks list of 200 tasks drew 400 images).
    static func taskBox(checked: Bool, size: CGFloat = bodySize) -> UIImage {
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
        let key = TaskBoxKey(checked: checked, size: size, scale: scale)
        let asset = taskBoxes[key] ?? makeTaskBox(checked: checked, size: size, scale: scale)
        taskBoxes[key] = asset
        return asset.image(with: UITraitCollection.current).withRenderingMode(.alwaysOriginal)
    }

    private struct TaskBoxKey: Hashable { let checked: Bool; let size: CGFloat; let scale: CGFloat }
    private static var taskBoxes: [TaskBoxKey: UIImageAsset] = [:]

    private static func makeTaskBox(checked: Bool, size: CGFloat, scale: CGFloat) -> UIImageAsset {
        let side = EditorMetrics.taskBoxSide(size: size)
        let canvas = CGSize(width: side + 2, height: side + 2)
        let asset = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.displayScale = scale }
            let format = UIGraphicsImageRendererFormat(for: traits)
            let image = UIGraphicsImageRenderer(size: canvas, format: format).image { r in
                let color: UIColor = checked ? .tintColor : .tertiaryLabel
                ListMarks.drawTaskBox(CGRect(x: 1, y: 1, width: side, height: side), checked: checked,
                                      color: color.resolvedColor(with: traits).cgColor, in: r.cgContext)
            }
            asset.register(image, with: traits)
        }
        return asset
    }
}

/// The editor's list bullet as a view: a dot in the secondary color, centered
/// where the editor centers it on a body line.
final class BulletDotView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in self.setNeedsDisplay() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: BitLook.bulletSlot, height: BitLook.bodyLineHeight) }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        // Where the editor puts it in its slot; the cap height's middle is about the line's middle here.
        let c = CGPoint(x: BitLook.bulletCenterX, y: bounds.midY)
        ListMarks.drawBullet(center: c, size: BitLook.bodySize,
                             color: UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor, in: ctx)
    }
}

/// Haptics for outcomes only (best-in-class p805): a light tap when a task is
/// ticked or a page lands where it was dropped, success when something was
/// copied or saved, an error when a move is refused. One generator of each,
/// prepared ahead, so the tap lands with the touch.
@MainActor
enum Haptics {
    private static let impact = UIImpactFeedbackGenerator(style: .light)
    private static let notification = UINotificationFeedbackGenerator()

    /// A task ticked, a page dropped into place.
    static func tick() {
        impact.impactOccurred()
        impact.prepare()
    }

    static func success() { notification.notificationOccurred(.success) }
    static func error() { notification.notificationOccurred(.error) }
    /// Call when a gesture that may end in `tick` starts (touch down).
    static func prepare() { impact.prepare() }
}

/// The few springs bit uses (research/design-pass/wave.md): stock UIKit
/// springs, nothing when Reduce Motion is on.
@MainActor
enum BitMotion {
    /// The task box: a small press and a springy release while its image
    /// swaps (wave.md candidate 1, damping 0.65, response 0.3).
    static func tick(_ view: UIView) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        view.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        UIView.animate(springDuration: 0.3, bounce: 0.35, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            view.transform = .identity
        }
    }
}
