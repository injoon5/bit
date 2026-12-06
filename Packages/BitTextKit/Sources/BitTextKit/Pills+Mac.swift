#if os(macOS)
import AppKit
import BitKit

/// A multi-select's tags and a page link's pages at rest (D-24, D-25), drawn
/// in one view; the stock token field takes over only while editing.
///
/// - Tag: a pill, the cell's font at 0.92 of its size, medium, in the accent
///   color on the accent at 14 % (22 % in dark); the font's line height plus 2
///   tall, 7 pt either side, 6 pt continuous corners, 4 pt apart.
/// - Page: the page's glyph at the text's cap height, 4 pt, then its title,
///   medium, in the label color over a 1 pt underline in the tertiary label
///   color: a page link as the text draws one. A click opens it; its menu is
///   the context menu.
/// - What doesn't fit is left out whole and the row ends in "+N"; a first item
///   wider than the column fades out at the edge instead.
///
/// It is a control so a table gives it the first click (`PaneTableView`).
final class PillsView: NSControl, CursorProviding {
    enum Item: Equatable {
        case tag(String)
        case page(id: String, title: String, symbol: String, tint: String?)
    }

    var onEdit: (() -> Void)?
    var onOpen: ((String) -> Void)?

    private var items: [Item] = []
    private var tagFont = NSFont.systemFont(ofSize: 12)
    private var linkFont = NSFont.systemFont(ofSize: 13)
    /// Where each item drew (for clicks and the cursor), and how many were left out.
    private var placed: [(item: Item, rect: CGRect)] = []
    private var hiddenCount = 0
    private var laidOut: (size: CGSize, items: [Item])?

    static let pillPadding: CGFloat = 7
    static let pillGap: CGFloat = 4
    static let linkGap: CGFloat = 10
    static let glyphGap: CGFloat = 4
    static let radius: CGFloat = 6
    static let fade: CGFloat = 16

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }

    func set(_ items: [Item], font: NSFont, family: PageFont) {
        let tag = BitFonts.font(family, size: font.pointSize * 0.92, weight: .medium)
        let link = BitFonts.font(family, size: font.pointSize, weight: .medium)
        guard items != self.items || tag != tagFont || link != linkFont else { return }
        self.items = items
        tagFont = tag
        linkFont = link
        laidOut = nil
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { laidOut = nil }
        super.setFrameSize(newSize)
    }

    // MARK: - Layout

    private func lineHeight(_ font: NSFont) -> CGFloat { ceil(font.ascender - font.descender + font.leading) }

    private func width(of item: Item) -> CGFloat {
        switch item {
        case .tag(let s):
            return ceil((s as NSString).size(withAttributes: [.font: tagFont]).width) + 2 * Self.pillPadding
        case .page(_, let title, _, _):
            return glyphSize.width + Self.glyphGap + ceil((title as NSString).size(withAttributes: [.font: linkFont]).width)
        }
    }

    private var glyphSize: CGSize { CGSize(width: ceil(linkFont.capHeight * 1.25), height: ceil(linkFont.capHeight)) }

    private func moreText(_ n: Int) -> NSAttributedString {
        NSAttributedString(string: "+\(n)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: tagFont.pointSize, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    private func layoutItems() {
        if let laidOut, laidOut.size == bounds.size, laidOut.items == items { return }
        placed = []
        hiddenCount = 0
        let widths = items.map(width(of:))
        let gap: (Item) -> CGFloat = { $0.isTag ? Self.pillGap : Self.linkGap }
        var x: CGFloat = 0
        for (i, item) in items.enumerated() {
            let w = widths[i]
            let rest = items.count - i - 1
            // Room for this one, and for "+N" after it if any are still to come and won't all fit.
            let restWidth = widths[(i + 1)...].reduce(0) { $0 + $1 + gap(item) }
            let reserve = rest > 0 && x + w + restWidth > bounds.width ? gap(item) + moreText(rest).size().width : 0
            if x + w + reserve > bounds.width, i > 0 { hiddenCount = items.count - i; break }
            let h = item.isTag ? lineHeight(tagFont) + 2 : lineHeight(linkFont)
            placed.append((item, CGRect(x: x, y: ((bounds.height - h) / 2).rounded(), width: w, height: h)))
            x += w + gap(item)
            if x > bounds.width { hiddenCount = items.count - i - 1; break }
        }
        laidOut = (bounds.size, items)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        layoutItems()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let more = hiddenCount > 0 ? moreText(hiddenCount) : nil
        // A first item too wide for the column fades out before the edge (or before "+N").
        let limit = bounds.width - (more.map { $0.size().width + Self.pillGap } ?? 0)
        for (item, rect) in placed {
            let overflows = rect.maxX > limit
            if overflows {
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: 0, width: limit, height: bounds.height))
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            switch item {
            case .tag(let s): drawTag(s, in: rect, dark: dark)
            case .page(_, let title, let symbol, let tint): drawLink(title, symbol: symbol, tint: tint, in: rect)
            }
            if overflows {
                // Fade the last points out to the column's edge.
                ctx.setBlendMode(.destinationOut)
                let colors = [NSColor.black.withAlphaComponent(0).cgColor, NSColor.black.cgColor] as CFArray
                if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                    ctx.drawLinearGradient(g, start: CGPoint(x: limit - Self.fade, y: 0), end: CGPoint(x: limit, y: 0), options: [.drawsAfterEndLocation])
                }
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            }
        }
        if let more, let last = placed.last {
            let size = more.size()
            let gap = last.item.isTag ? Self.pillGap : Self.linkGap
            more.draw(at: CGPoint(x: min(last.rect.maxX + gap, bounds.width - size.width), y: ((bounds.height - size.height) / 2).rounded()))
        }
    }

    private func drawTag(_ s: String, in rect: CGRect, dark: Bool) {
        NSColor.controlAccentColor.withAlphaComponent(dark ? 0.22 : 0.14).setFill()
        Self.continuousRect(rect, radius: Self.radius).fill()
        let text = NSAttributedString(string: s, attributes: [.font: tagFont, .foregroundColor: NSColor.controlAccentColor])
        let baseline = rect.midY + (tagFont.ascender + tagFont.descender) / 2
        text.draw(with: CGRect(x: rect.minX + Self.pillPadding, y: baseline, width: rect.width, height: 0), options: [])
    }

    private func drawLink(_ title: String, symbol: String, tint: String?, in rect: CGRect) {
        let baseline = (rect.midY + (linkFont.ascender + linkFont.descender) / 2).rounded()
        let glyph = glyphSize
        let color = IconColor.platformColor(tint) ?? .secondaryLabelColor
        let config = NSImage.SymbolConfiguration(pointSize: linkFont.pointSize * 0.85, weight: .regular).applying(.init(paletteColors: [color]))
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            // Fit the glyph's box, centered on the cap height's middle.
            let s = image.size
            let scale = min(glyph.width / s.width, glyph.height * 1.2 / s.height, 1)
            let size = CGSize(width: s.width * scale, height: s.height * scale)
            let center = CGPoint(x: rect.minX + glyph.width / 2, y: baseline - linkFont.capHeight / 2)
            image.draw(in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let x = rect.minX + glyph.width + Self.glyphGap
        let text = NSAttributedString(string: title, attributes: [.font: linkFont, .foregroundColor: NSColor.labelColor])
        text.draw(with: CGRect(x: x, y: baseline, width: rect.maxX - x, height: 0), options: [])
        NSColor.tertiaryLabelColor.setFill()
        let scale = window?.backingScaleFactor ?? 2
        let y = ((baseline + max(1.5, -linkFont.underlinePosition)) * scale).rounded() / scale
        CGRect(x: x, y: y, width: rect.maxX - x, height: 1).fill()
    }

    /// A rounded rect with continuous (squircle-like) corners, as `CALayer.cornerCurve = .continuous` draws them.
    static func continuousRect(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
        let r = min(radius, min(rect.width, rect.height) / 2 / 1.52866483)
        let p = NSBezierPath()
        let (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        p.move(to: pt(minX + 1.52866483 * r, minY))
        // Top right.
        p.line(to: pt(maxX - 1.52866483 * r, minY))
        p.curve(to: pt(maxX - 0.66993427 * r, minY + 0.06549600 * r), controlPoint1: pt(maxX - 1.08849323 * r, minY), controlPoint2: pt(maxX - 0.86840689 * r, minY))
        p.line(to: pt(maxX - 0.63149399 * r, minY + 0.07491100 * r))
        p.curve(to: pt(maxX - 0.07491100 * r, minY + 0.63149399 * r), controlPoint1: pt(maxX - 0.37282392 * r, minY + 0.16905899 * r), controlPoint2: pt(maxX - 0.16905899 * r, minY + 0.37282392 * r))
        p.line(to: pt(maxX - 0.06549600 * r, minY + 0.66993427 * r))
        p.curve(to: pt(maxX, minY + 1.52866483 * r), controlPoint1: pt(maxX, minY + 0.86840689 * r), controlPoint2: pt(maxX, minY + 1.08849323 * r))
        // Bottom right.
        p.line(to: pt(maxX, maxY - 1.52866483 * r))
        p.curve(to: pt(maxX - 0.06549600 * r, maxY - 0.66993427 * r), controlPoint1: pt(maxX, maxY - 1.08849323 * r), controlPoint2: pt(maxX, maxY - 0.86840689 * r))
        p.line(to: pt(maxX - 0.07491100 * r, maxY - 0.63149399 * r))
        p.curve(to: pt(maxX - 0.63149399 * r, maxY - 0.07491100 * r), controlPoint1: pt(maxX - 0.16905899 * r, maxY - 0.37282392 * r), controlPoint2: pt(maxX - 0.37282392 * r, maxY - 0.16905899 * r))
        p.line(to: pt(maxX - 0.66993427 * r, maxY - 0.06549600 * r))
        p.curve(to: pt(maxX - 1.52866483 * r, maxY), controlPoint1: pt(maxX - 0.86840689 * r, maxY), controlPoint2: pt(maxX - 1.08849323 * r, maxY))
        // Bottom left.
        p.line(to: pt(minX + 1.52866483 * r, maxY))
        p.curve(to: pt(minX + 0.66993427 * r, maxY - 0.06549600 * r), controlPoint1: pt(minX + 1.08849323 * r, maxY), controlPoint2: pt(minX + 0.86840689 * r, maxY))
        p.line(to: pt(minX + 0.63149399 * r, maxY - 0.07491100 * r))
        p.curve(to: pt(minX + 0.07491100 * r, maxY - 0.63149399 * r), controlPoint1: pt(minX + 0.37282392 * r, maxY - 0.16905899 * r), controlPoint2: pt(minX + 0.16905899 * r, maxY - 0.37282392 * r))
        p.line(to: pt(minX + 0.06549600 * r, maxY - 0.66993427 * r))
        p.curve(to: pt(minX, maxY - 1.52866483 * r), controlPoint1: pt(minX, maxY - 0.86840689 * r), controlPoint2: pt(minX, maxY - 1.08849323 * r))
        // Top left.
        p.line(to: pt(minX, minY + 1.52866483 * r))
        p.curve(to: pt(minX + 0.06549600 * r, minY + 0.66993427 * r), controlPoint1: pt(minX, minY + 1.08849323 * r), controlPoint2: pt(minX, minY + 0.86840689 * r))
        p.line(to: pt(minX + 0.07491100 * r, minY + 0.63149399 * r))
        p.curve(to: pt(minX + 0.63149399 * r, minY + 0.07491100 * r), controlPoint1: pt(minX + 0.16905899 * r, minY + 0.37282392 * r), controlPoint2: pt(minX + 0.37282392 * r, minY + 0.16905899 * r))
        p.line(to: pt(minX + 0.66993427 * r, minY + 0.06549600 * r))
        p.curve(to: pt(minX + 1.52866483 * r, minY), controlPoint1: pt(minX + 0.86840689 * r, minY), controlPoint2: pt(minX + 1.08849323 * r, minY))
        p.close()
        return p
    }

    // MARK: - Clicks, cursor, menu

    private func link(at point: CGPoint) -> (id: String, title: String)? {
        layoutItems()
        for (item, rect) in placed {
            if case .page(let id, let title, _, _) = item, rect.insetBy(dx: -2, dy: -2).contains(point) { return (id, title) }
        }
        return nil
    }

    /// The page pill a press began on: it opens on the mouse-up, if that is still on it, like a
    /// button; dragging off and letting go there cancels (B-20).
    private var pressedLink: String?

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let link = link(at: p) { pressedLink = link.id } else { pressedLink = nil; onEdit?() }
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedLink = nil }
        guard let pressed = pressedLink, link(at: convert(event.locationInWindow, from: nil))?.id == pressed else { return }
        onOpen?(pressed)
    }

    func cursor(at point: NSPoint) -> NSCursor? { link(at: point) != nil ? .pointingHand : .iBeam }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let link = link(at: convert(event.locationInWindow, from: nil)) else { return nil }
        let menu = NSMenu()
        let id = link.id
        menu.addItem(MenuClosure.item("Open “\(link.title)”") { CollectionSupport.openPage(id) })
        return menu
    }
}

private extension PillsView.Item {
    var isTag: Bool { if case .tag = self { true } else { false } }
}
#endif
