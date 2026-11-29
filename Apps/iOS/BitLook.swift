import UIKit
import BitKit

/// Pieces of the editor's own look, for screens outside the text: the task
/// checkbox and the list bullet (drawn like `BitLayoutFragment` draws them at
/// the iPhone's 17 pt body size), and the words a task's date reads as.
enum BitLook {
    /// The iPhone editor's body size and its list geometry (`MarkdownStyler`).
    static let bodySize: CGFloat = 17
    static let bodyLineHeight: CGFloat = (bodySize * 1.5).rounded()
    /// The bullet's slot: the text after `- ` starts this far in.
    static let bulletSlot: CGFloat = (bodySize * 1.25).rounded()
    static let bulletRadius: CGFloat = max(2.2, bodySize * 0.15)
    /// The text's side margin in the editor.
    static let textMargin: CGFloat = 20

    /// The square box the editor draws for `- [ ]` / `- [x]`: rounded,
    /// a hairline in the tertiary color, or filled with the tint and checked.
    /// Light and dark variants in one asset, so it follows the appearance.
    static func taskBox(checked: Bool, size: CGFloat = bodySize) -> UIImage {
        let side = (size * 0.95).rounded()
        let canvas = CGSize(width: side + 2, height: side + 2)
        let asset = UIImageAsset()
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.displayScale = scale }
            let format = UIGraphicsImageRendererFormat(for: traits)
            let image = UIGraphicsImageRenderer(size: canvas, format: format).image { r in
                let ctx = r.cgContext
                let box = CGRect(x: 1, y: 1, width: side, height: side)
                if checked {
                    ctx.setFillColor(UIColor.tintColor.resolvedColor(with: traits).cgColor)
                    ctx.addPath(CGPath(roundedRect: box, cornerWidth: side * 0.3, cornerHeight: side * 0.3, transform: nil))
                    ctx.fillPath()
                    let check = CGMutablePath()
                    check.move(to: CGPoint(x: box.minX + side * 0.27, y: box.midY + side * 0.02))
                    check.addLine(to: CGPoint(x: box.minX + side * 0.44, y: box.minY + side * 0.70))
                    check.addLine(to: CGPoint(x: box.minX + side * 0.75, y: box.minY + side * 0.31))
                    ctx.setStrokeColor(UIColor.white.cgColor)
                    ctx.setLineWidth(max(1.6, side * 0.13))
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)
                    ctx.addPath(check)
                    ctx.strokePath()
                } else {
                    ctx.setStrokeColor(UIColor.tertiaryLabel.resolvedColor(with: traits).cgColor)
                    ctx.setLineWidth(1.3)
                    ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 0.65, dy: 0.65), cornerWidth: side * 0.28, cornerHeight: side * 0.28, transform: nil))
                    ctx.strokePath()
                }
            }
            asset.register(image, with: traits)
        }
        return asset.image(with: UITraitCollection.current).withRenderingMode(.alwaysOriginal)
    }

    /// A task's date in words: Today, Tomorrow, Yesterday, else a short date
    /// (with the weekday within the coming week, the year when it isn't this one).
    static func dueWords(_ iso: String, today: String = DailyNotes.today()) -> String {
        if iso == today { return "Today" }
        if iso == DailyNotes.adding(days: 1, to: today) { return "Tomorrow" }
        if iso == DailyNotes.adding(days: -1, to: today) { return "Yesterday" }
        guard let date = DailyNotes.date(fromISO: iso) else { return iso }
        if iso > today, iso <= DailyNotes.adding(days: 6, to: today) {
            return date.formatted(.dateTime.weekday(.wide))
        }
        if iso.prefix(4) == today.prefix(4) { return date.formatted(.dateTime.month(.abbreviated).day()) }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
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
        let r = BitLook.bulletRadius
        // The editor: x + size * 0.3, at the cap height's middle (about the line's middle here).
        let c = CGPoint(x: BitLook.bodySize * 0.3, y: bounds.midY)
        ctx.setFillColor(UIColor.secondaryLabel.resolvedColor(with: traitCollection).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    }
}
