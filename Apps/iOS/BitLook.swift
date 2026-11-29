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
    /// The text's side margin in the editor.
    static let textMargin: CGFloat = EditorMetrics.textMargin

    /// The square box the editor draws for `- [ ]` / `- [x]`: rounded,
    /// a hairline in the tertiary color, or filled with the tint and checked.
    /// Light and dark variants in one asset, so it follows the appearance.
    static func taskBox(checked: Bool, size: CGFloat = bodySize) -> UIImage {
        let side = EditorMetrics.taskBoxSide(size: size)
        let canvas = CGSize(width: side + 2, height: side + 2)
        let asset = UIImageAsset()
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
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
        return asset.image(with: UITraitCollection.current).withRenderingMode(.alwaysOriginal)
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
        let c = CGPoint(x: EditorMetrics.bulletCenterX(size: BitLook.bodySize), y: bounds.midY)
        ListMarks.drawBullet(center: c, size: BitLook.bodySize,
                             color: UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor, in: ctx)
    }
}
