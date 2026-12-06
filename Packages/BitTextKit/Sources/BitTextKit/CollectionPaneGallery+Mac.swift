#if os(macOS)
import AppKit
import BitKit

// The collection pane's gallery: its data source and delegate, the group header, and the card views.
extension MacCollectionPane {

    public func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

    public func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        section < sections.count ? sections[section].rows.count : 0
    }

    public func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                               at indexPath: IndexPath) -> NSView {
        let header = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: GroupHeaderView.galleryId, for: indexPath)
        if let h = header as? GroupHeaderView, indexPath.section < sections.count, let g = sections[indexPath.section].group {
            h.configure(g, folded: sections[indexPath.section].folded, font: nil, leading: 0, canAdd: true)
            h.onFold = { [weak self] in self?.toggleFold(g) }
            h.onNew = { [weak self] in self?.newRow(dated: nil, group: g) }
        }
        return header
    }

    private func galleryRow(_ indexPath: IndexPath) -> CollectionRow? {
        guard indexPath.section < sections.count, indexPath.item < sections[indexPath.section].rows.count else { return nil }
        return sections[indexPath.section].rows[indexPath.item]
    }

    public func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: GalleryCard.id, for: indexPath)
        if let card = item as? GalleryCard, let r = galleryRow(indexPath) {
            let width = (gallery.collectionViewLayout as? NSCollectionViewFlowLayout)?.itemSize.width ?? Self.card.width
            card.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 2, checkedAsName: false), width: width)
        }
        return item
    }

    public func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        collectionView.deselectItems(at: indexPaths)
        guard let path = indexPaths.first, let r = galleryRow(path) else { return }
        onOpen?(r.id)
    }

    @objc func thumbnailLoaded(_ note: Notification) {
        guard current.kind == .gallery, let src = note.userInfo?["src"] as? String else { return }
        let paths = sections.enumerated().flatMap { s, section in
            section.rows.enumerated().filter { $0.element.firstImage == src }.map { IndexPath(item: $0.offset, section: s) }
        }
        if !paths.isEmpty { gallery.reloadItems(at: Set(paths)) }
    }
}


/// A group's header: a disclosure triangle, the group's name and row
/// count, and + for a new row in the group. The whole header folds it.
final class GroupHeaderView: NSView, NSCollectionViewElement {
    static let galleryId = NSUserInterfaceItemIdentifier("group-header")
    var onFold: (() -> Void)?
    var onNew: (() -> Void)?
    private let disclosure = NSButton()
    private let title = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let add = HoverButton(symbol: "plus", help: "New Page in This Group")
    private var leading: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(fold)
        disclosure.controlSize = .small
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        add.target = self
        add.action = #selector(newRow)
        for v in [disclosure, title, count, add] as [NSView] { addSubview(v) }
        addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(fold)))
        setAccessibilityRole(.group)
    }

    convenience init() { self.init(frame: .zero) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func configure(_ group: CollectionGroup, folded: Bool, font: NSFont?, leading: CGFloat, canAdd: Bool) {
        title.stringValue = group.title
        title.font = font ?? .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = group.value == nil && group.id == "none" ? .secondaryLabelColor : .labelColor
        count.stringValue = "\(group.rows.count)"
        disclosure.state = folded ? .off : .on
        disclosure.setAccessibilityLabel(folded ? "Show \(group.title)" : "Hide \(group.title)")
        add.isHidden = !canAdd
        self.leading = leading
        setAccessibilityLabel("\(group.title), \(group.rows.count)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let d = disclosure.fittingSize
        disclosure.frame = CGRect(x: leading, y: ((h - d.height) / 2).rounded(), width: d.width, height: d.height)
        title.sizeToFit()
        let maxTitle = max(40, bounds.width - disclosure.frame.maxX - 80)
        title.frame = CGRect(x: disclosure.frame.maxX + 2, y: ((h - title.frame.height) / 2).rounded(), width: min(title.frame.width, maxTitle), height: title.frame.height)
        count.sizeToFit()
        count.frame.origin = CGPoint(x: title.frame.maxX + 6, y: ((h - count.frame.height) / 2).rounded())
        let a = add.fittingSize
        add.frame = CGRect(x: count.frame.maxX + 6, y: ((h - a.height) / 2).rounded(), width: a.width, height: a.height)
    }

    @objc private func fold() { onFold?() }
    @objc func newRow() { onNew?() }
}

/// The gallery's scroll view never scrolls by a wheel or a swipe itself: it only shows the part
/// of the gallery the page has scrolled to (`MacCollectionPane.placeGallerySlice`).
final class GalleryScrollView: NSScrollView {
    /// How far the scroll view reaches past the gallery's cards on every side. A card's shadow
    /// falls outside its tile (further under the pointer), and the scroll view's clip view cut
    /// it in a hard line where the gallery ended: at the left of a row's first card, the right
    /// of its last, above the first row. The cards themselves don't move: the content is inset
    /// by the same amount (`contentInsets`), and the clip view still fills the scroll view, so
    /// what the cards cast into that room shows. More than any shadow reaches (a hovered card's:
    /// 8 pt of blur, 9 pt down, 2 pt sideways).
    static let bleed: CGFloat = 20

    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }

    /// The room for shadows is only that: a click in it belongs to whatever is under it (the
    /// view tabs above the gallery, the "more" link below it).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard frame.insetBy(dx: Self.bleed, dy: Self.bleed).contains(point) else { return nil }
        return super.hitTest(point)
    }
}

/// A gallery card: a tile with the title and two properties under it. The tile is the page's
/// first image, or the page itself in small (`PageTile`). It casts a soft shadow (tinted by its
/// photo), and under the pointer it leans a few degrees toward it, its shadow lifting.
final class GalleryCard: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("card")
    private let titleField = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    /// The image whose skeleton is showing: when it arrives, it fades in once.
    private var waitingFor: String?
    private var card: CardView? { view as? CardView }

    override func loadView() {
        let box = CardView()
        titleField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        box.addSubview(titleField)
        box.addSubview(meta)
        box.layoutHandler = { [weak self] b in self?.layoutCard(b) }
        view = box
    }

    /// The room under the tile for the title and the properties, and the properties' part of it.
    static let labelHeight: CGFloat = 46
    static let metaHeight: CGFloat = 18
    /// The tile's height, at the top of the card.
    static var imageHeight: CGFloat { MacCollectionPane.card.height - labelHeight }

    /// The decode size (long side, pixels) that fills a card `width` wide: the
    /// cards fill their row, so they are wider than `MacCollectionPane.card`,
    /// and the image is cropped to fill the tile, so a tall or wide image needs
    /// its long side larger than the tile's.
    static func maxPixel(_ src: String, width: CGFloat) -> CGFloat {
        let box = CGSize(width: width, height: imageHeight)
        var points = max(box.width, box.height)
        if let p = Attachments.describe(src).pixels, p.width > 0, p.height > 0 {
            let fill = max(box.width / p.width, box.height / p.height)
            points = min(max(p.width, p.height) * fill, 3 * points)
        }
        return Attachments.pixels(forPoints: points)
    }

    func configure(_ r: CollectionRow, meta text: String, width: CGFloat) {
        titleField.stringValue = r.displayTitle
        titleField.textColor = r.title.isEmpty ? .tertiaryLabelColor : .labelColor
        meta.stringValue = text
        if let src = r.firstImage {
            // `maxPixel` reads the header (describe), which also starts a download of a blob another device added.
            let max = Self.maxPixel(src, width: width)
            if let cg = Attachments.cachedImage(src, maxPixel: max) {
                // Over the skeleton, once, without moving anything.
                card?.show(image: cg, key: src, fading: waitingFor == src && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
                waitingFor = nil
            } else {
                card?.showSkeleton()
                waitingFor = src
                Attachments.request(src, maxPixel: max)
            }
        } else {
            waitingFor = nil
            card?.show(page: r.displayTitle, preview: r.preview)
        }
        view.setAccessibilityLabel(r.displayTitle)
        view.needsLayout = true
    }

    private func layoutCard(_ b: NSView) {
        let w = b.bounds.width
        // The tile keeps its height; a card without the properties' line is that much shorter (the pane sizes it).
        let label = b.bounds.height - Self.imageHeight
        card?.tileFrame = CGRect(x: 0, y: label, width: w, height: Self.imageHeight)
        titleField.frame = CGRect(x: 2, y: label - 26, width: w - 4, height: 18)
        meta.frame = CGRect(x: 2, y: 3, width: w - 4, height: 15)
        meta.isHidden = label < Self.labelHeight - 1
    }

    override var isSelected: Bool { didSet { card?.highlighted = isSelected } }

    override func prepareForReuse() {
        super.prepareForReuse()
        card?.rest(animated: false)
    }
}

/// What a tile draws when it isn't a photo: the page in small, or a photo's skeleton.
nonisolated private final class TileContentLayer: CALayer {
    enum Content { case none, page(title: String, preview: String), skeleton }
    var content = Content.none { didSet { setNeedsDisplay() } }
    var colors = PageTile.Colors(paper: .white, title: .black, text: CGColor(gray: 0.4, alpha: 1)) { didSet { setNeedsDisplay() } }
    var skeletonFill = CGColor(gray: 0.5, alpha: 0.1), skeletonGlyph = CGColor(gray: 0.5, alpha: 0.3)

    override func draw(in context: CGContext) {
        switch content {
        case .none: break
        case .page(let title, let preview):
            PageTile.draw(title: title, preview: preview, in: bounds, colors: colors, yDown: false, context: context)
        case .skeleton:
            Skeleton.draw(in: bounds, radius: 0, fill: skeletonFill, glyph: skeletonGlyph, in: context)
        }
    }
}

private final class CardView: NSView {
    var layoutHandler: ((NSView) -> Void)?
    var highlighted = false { didSet { needsDisplay = true } }
    /// Where the tile sits in the card (the labels are under it).
    var tileFrame: CGRect = .zero { didSet { if tileFrame != oldValue { placeLayers() } } }

    static let radius: CGFloat = 12
    /// Casts the tile's shadow (the tile itself is clipped to its corners).
    private let glow = CALayer()
    private let tilt = CALayer()
    private let clip = CALayer()
    private let content = TileContentLayer()
    private let image = CALayer()
    private let ring = CAShapeLayer()
    private var tone: CGColor?
    private var imageKey: String?
    private var hovering = false
    private var tracking: NSTrackingArea?

    override var wantsUpdateLayer: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        glow.shadowOffset = CGSize(width: 0, height: -2)
        glow.shadowRadius = 5
        clip.cornerRadius = Self.radius
        clip.cornerCurve = .continuous
        clip.masksToBounds = true
        image.contentsGravity = .resizeAspectFill
        image.masksToBounds = true
        ring.fillColor = nil
        // The tile stands in front of the glow's plane, all of it, however it leans. Core
        // Animation sorts the layers of one 3D space by depth and cuts them where they cross.
        // The tile turns about its middle, so the half that leans away went behind the plane
        // the glow lies in, and the glow (a blurred, half-clear fill of the photo's color, the
        // whole tile wide) was drawn over that half: a haze on one side of a line through the
        // tile's middle, which turned with the pointer and split whatever lay on it in two.
        // The tile's far corner goes about 8 pt back at the most; this is well clear of it.
        tilt.zPosition = 48
        layer?.addSublayer(glow)
        layer?.addSublayer(tilt)
        tilt.addSublayer(clip)
        clip.addSublayer(content)
        clip.addSublayer(image)
        tilt.addSublayer(ring)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: What the tile shows

    func show(page title: String, preview: String) {
        imageKey = nil
        tone = nil
        image.isHidden = true
        image.contents = nil
        content.content = .page(title: title, preview: preview)
        needsDisplay = true
    }

    func showSkeleton() {
        imageKey = nil
        tone = nil
        image.isHidden = true
        image.contents = nil
        content.content = .skeleton
        needsDisplay = true
    }

    func show(image cg: CGImage, key: String, fading: Bool) {
        image.isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        image.contents = cg
        CATransaction.commit()
        if fading {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = Attachments.fadeDuration
            image.add(fade, forKey: "fade")
        } else {
            content.content = .none
        }
        guard imageKey != key else { return }
        imageKey = key
        tone = ImageTone.cached(key)
        needsDisplay = true
        if tone == nil {
            ImageTone.tone(of: cg, key: key) { [weak self] color in
                guard let self, self.imageKey == key else { return }
                self.tone = color
                self.needsDisplay = true
            }
        }
    }

    // MARK: Layers

    private func placeLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let local = CGRect(origin: .zero, size: tileFrame.size)
        glow.frame = tileFrame
        // Drawn in from the sides: the gallery clips at its own edges, and the first and last card of a row stand on them.
        glow.shadowPath = CGPath(roundedRect: local.insetBy(dx: 6, dy: 2), cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
        tilt.bounds = local
        tilt.position = CGPoint(x: tileFrame.midX, y: tileFrame.midY)
        clip.frame = local
        content.frame = local
        image.frame = local
        ring.frame = local
        ring.path = CGPath(roundedRect: local.insetBy(dx: 0.5, dy: 0.5), cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
        let scale = window?.backingScaleFactor ?? 2
        content.contentsScale = scale
        CATransaction.commit()
        content.setNeedsDisplay()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        placeLayers()
    }

    override func updateLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            content.colors = PageTile.Colors(paper: (dark ? NSColor.controlBackgroundColor : NSColor.textBackgroundColor).cgColor,
                                             title: NSColor.labelColor.cgColor, text: NSColor.secondaryLabelColor.cgColor)
            content.skeletonFill = NSColor.quaternarySystemFill.cgColor
            content.skeletonGlyph = NSColor.tertiaryLabelColor.withAlphaComponent(0.35).cgColor
            // A photo's card glows its photo's color underneath; a page's casts a plain glow.
            glow.shadowColor = tone ?? NSColor.black.cgColor
            glow.shadowOpacity = restingShadowOpacity(dark: dark)
            ring.strokeColor = (highlighted ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            ring.lineWidth = highlighted ? 2 : 1
        }
        CATransaction.commit()
    }

    private func restingShadowOpacity(dark: Bool) -> Float {
        if tone != nil { return dark ? 0.5 : 0.42 }
        return dark ? 0.5 : 0.12
    }

    override func layout() {
        super.layout()
        layoutHandler?(self)
    }

    // MARK: Under the pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { follow(event) }
    override func mouseMoved(with event: NSEvent) { follow(event) }
    override func mouseExited(with event: NSEvent) { rest(animated: true) }

    /// The tile lifts and leans toward the pointer; its highlight sits under it.
    private func follow(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard tileFrame.width > 1, tileFrame.insetBy(dx: -2, dy: -2).contains(p) else { return rest(animated: true) }
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let x = (p.x - tileFrame.midX) / (tileFrame.width / 2), y = (p.y - tileFrame.midY) / (tileFrame.height / 2)
        var transform = CATransform3DIdentity
        if !reduce {
            transform.m34 = -1 / 700
            // A small lean. The gallery clips at its edges and a card there must not be cut: with
            // this perspective the corner nearest the eye draws 1.2 % larger at the full lean, so
            // the tile is drawn that much smaller and stays inside its own frame, too little to
            // read as shrinking. The lift is the shadow's.
            let lean = CGFloat.pi / 180 * 3
            transform = CATransform3DRotate(transform, -y * lean, 1, 0, 0)
            transform = CATransform3DRotate(transform, x * lean, 0, 1, 0)
            transform = CATransform3DScale(transform, 0.988, 0.988, 1)
        }
        CATransaction.begin()
        // The first move eases in; after that the tile keeps up with the pointer.
        CATransaction.setAnimationDuration(hovering ? 0.08 : 0.22)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        tilt.removeAnimation(forKey: "rest")
        tilt.transform = transform
        // The shadow falls further and a little softer: the tile is higher off the page. It
        // stays under the tile (its path is drawn in from the sides), so it isn't a rim around
        // the photo and the gallery's edge doesn't cut it.
        glow.shadowRadius = 8
        glow.shadowOffset = CGSize(width: -x * 2, height: -7 - y * 2)
        CATransaction.commit()
        hovering = true
    }

    /// Back down, on a spring.
    func rest(animated: Bool) {
        guard hovering || !animated else { return }
        hovering = false
        let from = tilt.presentation()?.transform ?? tilt.transform
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tilt.transform = CATransform3DIdentity
        glow.shadowRadius = 5
        glow.shadowOffset = CGSize(width: 0, height: -2)
        CATransaction.commit()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let spring = CASpringAnimation(keyPath: "transform")
        spring.fromValue = from
        spring.toValue = CATransform3DIdentity
        spring.mass = 1
        spring.stiffness = 260
        spring.damping = 20
        spring.duration = spring.settlingDuration
        tilt.add(spring, forKey: "rest")
    }

    /// Screenshots (`-BitShow gallery:hover`): as with the pointer a third of the way in from the tile's top left.
    func checkHover() {
        guard let window else { return }
        let p = convert(CGPoint(x: tileFrame.minX + tileFrame.width * 0.3, y: tileFrame.maxY - tileFrame.height * 0.3), to: nil)
        if let event = NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
            follow(event)
        }
    }
}

extension MacCollectionPane {
    /// Screenshots: the gallery's first card as under the pointer.
    @_spi(Checks) public func checkHoverFirstCard() -> Bool {
        guard let item = gallery.visibleItems().min(by: { ($0.view.frame.minY, $0.view.frame.minX) < ($1.view.frame.minY, $1.view.frame.minX) }),
              let card = item.view as? CardView else { return false }
        card.checkHover()
        return true
    }
}
#endif
