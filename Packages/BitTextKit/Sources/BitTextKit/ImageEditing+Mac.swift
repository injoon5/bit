#if os(macOS)
import AppKit
import BitKit

/// What the pointer is over on a page link: the page, the heading a
/// heading link names, and the link's rect in the text view.
public struct HoveredLink: Equatable {
    public var pageId: String
    public var heading: String?
    public var rect: NSRect

    public init(pageId: String, heading: String?, rect: NSRect) {
        self.pageId = pageId
        self.heading = heading
        self.rect = rect
    }
}

/// The Mac's gestures for images and link hovering:
/// a corner handle on a hovered image resizes it (snapping to 25, 50, 75,
/// 100 % of the column and its own width; double-click resets); dragging an
/// image moves its line (inside a gallery, to another one, or between lines)
/// with a drop indicator; the image's right-click menu has Caption and Size.
/// Each change is one undoable edit of the text.
extension BitTextView {

    // MARK: - Hover

    /// Called from `mouseMoved`: shows the resize handle over a hovered image and reports page links under the pointer.
    func updateHover(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        updateImageHandle(at: p)
        updateWebLinkHover(at: p)
        updateFoldHover(at: p)
        guard let onHoverLink else { return }
        let link = hoveredLink(at: p)
        if link != lastHoveredLink {
            lastHoveredLink = link
            onHoverLink(link)
        }
    }

    /// The pointer left the text: no handle, no link.
    func endHover() {
        if !(imageHandle?.isDragging ?? false) { imageHandle?.isHidden = true }
        clearWebLinkHover()
        if engine.foldHover != nil {
            engine.foldHover = nil
            updateFoldMarks()
        }
        if lastHoveredLink != nil {
            lastHoveredLink = nil
            onHoverLink?(nil)
        }
    }

    /// A web link under the pointer answers: its underline at the full accent (a rendering
    /// attribute: the text and its layout are untouched) and its arrow a point up and out.
    private func updateWebLinkHover(at p: NSPoint) {
        var range: NSRange?
        let index = characterIndexForInsertion(at: p)
        if index != NSNotFound, let found = webLinkRange(at: index), let rect = rect(for: found), rect.insetBy(dx: -1, dy: -2).contains(p) {
            range = found
        }
        guard range != hoveredWebLink else { return }
        clearWebLinkHover()
        guard let range, let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: range.location),
              let end = cm.location(start, offsetBy: range.length), let textRange = NSTextRange(location: start, end: end) else { return }
        hoveredWebLink = range
        tlm.addRenderingAttribute(.underlineColor, value: NSColor.controlAccentColor, for: textRange)
        setActiveLink(range, pressed: false)
    }

    func clearWebLinkHover() {
        guard let range = hoveredWebLink else { return }
        hoveredWebLink = nil
        if let tlm = textLayoutManager, let cm = tlm.textContentManager {
            let length = engine.storage.length
            let location = min(range.location, length), count = min(range.length, length - location)
            if let start = cm.location(cm.documentRange.location, offsetBy: location), let end = cm.location(start, offsetBy: count),
               let textRange = NSTextRange(location: start, end: end) {
                tlm.removeRenderingAttribute(.underlineColor, for: textRange)
            }
        }
        setActiveLink(nil, pressed: false)
    }

    private func hoveredLink(at p: NSPoint) -> HoveredLink? {
        let length = engine.storage.length
        guard length > 0 else { return nil }
        let index = characterIndexForInsertion(at: p)
        guard index != NSNotFound else { return nil }
        for i in [index, index - 1] where i >= 0 && i < length {
            var range = NSRange()
            guard let payload = engine.storage.attribute(.bitLink, at: i, longestEffectiveRange: &range,
                                                         in: NSRange(location: 0, length: length)) as? String,
                  let target = PageLink.target(payload), let rect = rect(for: range), rect.insetBy(dx: -1, dy: -2).contains(p) else { continue }
            return HoveredLink(pageId: target.id, heading: target.heading, rect: rect)
        }
        return nil
    }

    // MARK: - Resize handle

    private func updateImageHandle(at p: NSPoint) {
        if imageHandle?.isDragging == true { return }
        guard isEditable, let hit = imageHit(at: p) ?? imageHandle?.hit.flatMap({ h in h.rect.insetBy(dx: -12, dy: -12).contains(p) ? currentHit(line: h.line) : nil }),
              !hit.inGallery else {
            imageHandle?.isHidden = true
            return
        }
        let handle = imageHandle ?? makeImageHandle()
        handle.hit = hit
        handle.place()
        handle.isHidden = false
    }

    /// The image on `line` as it's drawn now (its rect moves when the text above it changes).
    func currentHit(line: Int) -> ImageHit? { allImageHits().first { $0.line == line } }

    func makeImageHandle() -> ImageResizeHandle {
        let handle = ImageResizeHandle()
        handle.textView = self
        addSubview(handle)
        imageHandle = handle
        return handle
    }

    // MARK: - Moving an image

    func installImageDrag() {
        let pan = NSPanGestureRecognizer(target: self, action: #selector(imagePanned(_:)))
        pan.delegate = self
        // Only a press on an image is held back from the text (see `shouldAttemptToRecognizeWith`).
        pan.delaysPrimaryMouseButtonEvents = true
        addGestureRecognizer(pan)
        imagePan = pan
    }

    /// Whether a pan should begin here: only on an image, while editable. (Not on its resize
    /// handle: `gestureRecognizerShouldBegin` turns that away first.)
    func imagePanShouldBegin(_ g: NSGestureRecognizer) -> Bool {
        guard isEditable else { return false }
        return imageHit(at: g.location(in: self)) != nil
    }

    @objc private func imagePanned(_ g: NSPanGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            guard let hit = imageHit(at: p) else { g.state = .cancelled; return }
            imageDrag = ImageDrag(hit: hit, start: p)
            imageHandle?.isHidden = true
            showDragImage(hit, at: p)
        case .changed:
            guard let drag = imageDrag else { return }
            if imageDragLeavesPage(at: p), beginImageDragOut(drag) { return }
            moveDragImage(drag, to: p)
            let target = imageDropTarget(at: p, moving: drag.hit.line)
            imageDrag?.target = target?.before
            showDropIndicator(target?.indicator)
        case .ended:
            let drag = imageDrag
            endImageDrag()
            if let drag, let before = drag.target { moveImage(line: drag.hit.line, before: before) }
        default:
            endImageDrag()
        }
    }

    /// A moved image dragged past the page's visible edge leaves it: it becomes a drag of the
    /// image's file, for Finder or another app (B-22).
    func imageDragLeavesPage(at p: NSPoint) -> Bool { !visibleRect.contains(p) }

    /// Hands the image over to a system drag of its file (its data and its name); the move
    /// inside the page ends. False when the app can't give the file: the move goes on.
    private func beginImageDragOut(_ drag: ImageDrag) -> Bool {
        guard let url = Attachments.file?(drag.hit.source), let event = NSApp.currentEvent else { return false }
        let picture = drag.view.flatMap { v in v.bitmapImageRepForCachingDisplay(in: v.bounds).map { rep -> NSImage in
            v.cacheDisplay(in: v.bounds, to: rep)
            let image = NSImage(size: v.bounds.size)
            image.addRepresentation(rep)
            return image
        } }
        let frame = drag.view?.frame ?? drag.hit.rect
        endImageDrag()
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(frame, contents: picture)
        beginDraggingSession(with: [item], event: event, source: Self.imageDragOutSource)
        return true
    }

    private static let imageDragOutSource = ImageDragOutSource()

    private func showDragImage(_ hit: ImageHit, at p: NSPoint) {
        let view = OverlayShape(kind: .image(Attachments.prepared(hit.source, size: hit.rect.size, scale: window?.backingScaleFactor ?? 2, radius: 6)))
        view.frame = hit.rect
        view.alphaValue = 0.75
        addSubview(view)
        imageDrag?.view = view
    }

    private func moveDragImage(_ drag: ImageDrag, to p: NSPoint) {
        drag.view?.frame = drag.hit.rect.offsetBy(dx: p.x - drag.start.x, dy: p.y - drag.start.y)
    }

    func showDropIndicator(_ rect: CGRect?) {
        guard let rect else { dropIndicator?.isHidden = true; return }
        let view = dropIndicator ?? {
            let v = OverlayShape(kind: .bar)
            addSubview(v)
            dropIndicator = v
            return v
        }()
        view.frame = rect
        view.isHidden = false
    }

    private func endImageDrag() {
        imageDrag?.view?.removeFromSuperview()
        dropIndicator?.removeFromSuperview()
        dropIndicator = nil
        imageDrag = nil
    }

    /// For screenshots (`-BitShow imagedrag`): the image on `line` lifted and dragged to before line `target`.
    @_spi(Checks) public func showImageDrag(line: Int, before target: Int) {
        guard let hit = currentHit(line: line) else { return }
        imageDrag = ImageDrag(hit: hit, start: CGPoint(x: hit.rect.midX, y: hit.rect.midY))
        showDragImage(hit, at: imageDrag!.start)
        let goal = currentHit(line: target - 1) ?? currentHit(line: target)
        let p = goal.map { CGPoint(x: $0.rect.maxX - 4, y: $0.rect.midY) } ?? CGPoint(x: hit.rect.midX, y: hit.rect.maxY + 40)
        moveDragImage(imageDrag!, to: CGPoint(x: p.x - 20, y: p.y + 10))
        showDropIndicator(imageDropTarget(at: p, moving: line)?.indicator)
    }

    /// For screenshots (`-BitShow imageresize`): the handle on the image on `line`, mid-drag at `fraction` of the column.
    @_spi(Checks) public func showImageResize(line: Int, fraction: CGFloat) {
        guard let hit = currentHit(line: line) else { return }
        let handle = imageHandle ?? makeImageHandle()
        handle.hit = hit
        handle.place()
        handle.isHidden = false
        handle.showDrag(to: hit.columnWidth * fraction)
    }

    // MARK: - The image's menu

    /// For checks (`-BitShow imagemenu`): the titles of the image menu of the image on `line`.
    @_spi(Checks) public func imageMenuTitles(line: Int) -> [String] {
        guard let hit = currentHit(line: line), let menu = imageMenu(at: CGPoint(x: hit.rect.midX, y: hit.rect.midY)) else { return [] }
        return menu.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.submenu.map { " ▸ " + $0.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.state == .on ? "✓" : "") }.joined(separator: ", ") } ?? "") }
    }

    /// Right-click on an image: Quick Look, Caption, Size. Nil elsewhere.
    func imageMenu(at p: NSPoint) -> NSMenu? {
        guard let hit = imageHit(at: p) else { return nil }
        let menu = NSMenu(title: "Image")
        let line = hit.line
        menu.addItem(MenuAction.item("Quick Look") { [weak self] in self?.open(.attachment(hit.source)) })
        guard isEditable else { return menu }
        menu.addItem(.separator())
        let hasCaption = EditCommands.imageRun(document: engine.document, line: line)?.caption != nil
        menu.addItem(MenuAction.item(hasCaption ? "Edit Caption" : "Add Caption") { [weak self] in self?.addCaption(toImageAt: line) })
        if !hit.inGallery {
            let size = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
            let sub = NSMenu(title: "Size")
            let column = hit.columnWidth
            for (title, fraction) in [("Small", 0.25), ("Medium", 0.5), ("Large", 0.75), ("Full Width", 1.0)] {
                let w = Int((column * fraction).rounded())
                let item = MenuAction.item(title) { [weak self] in self?.setImageWidth(line: line, width: w) }
                item.state = hit.width.map { Int($0) == w } == true ? .on : .off
                sub.addItem(item)
            }
            sub.addItem(.separator())
            let own = MenuAction.item("Actual Size") { [weak self] in self?.setImageWidth(line: line, width: nil) }
            own.state = hit.width == nil ? .on : .off
            sub.addItem(own)
            size.submenu = sub
            menu.addItem(size)
        }
        return menu
    }
}

/// What an image drag carries.
struct ImageDrag {
    var hit: BitTextView.ImageHit
    var start: NSPoint
    var target: Int?
    var view: NSView?
}

/// What image editing lays over the text while a gesture runs: the lifted
/// image, the drop indicator, the outline of a new size. Plain views drawn
/// in `draw(_:)` (snapshots draw views, not layers).
final class OverlayShape: NSView {
    enum Kind {
        case image(CGImage?)
        case bar
        case outline
    }
    var kind: Kind { didSet { needsDisplay = true } }

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        switch kind {
        case .image(let image):
            let path = NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6)
            if let image, let ctx = NSGraphicsContext.current?.cgContext {
                ctx.saveGState()
                ctx.translateBy(x: 0, y: bounds.height)
                ctx.scaleBy(x: 1, y: -1)
                ctx.draw(image, in: bounds)
                ctx.restoreGState()
            } else {
                NSColor.quaternaryLabelColor.setFill()
                path.fill()
            }
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        case .bar:
            NSColor.controlAccentColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 1.5, yRadius: 1.5).fill()
        case .outline:
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
    }
}

/// A menu item that runs a closure (BitTextKit's own; the apps have `MenuClosure`).
@MainActor
enum MenuAction {
    private final class Box: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire(_ sender: Any?) { run() }
    }

    static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let box = Box(run)
        let item = NSMenuItem(title: title, action: #selector(Box.fire(_:)), keyEquivalent: "")
        item.target = box
        item.representedObject = box   // the item keeps its target alive
        return item
    }
}

/// The corner handle over a hovered image: drag to resize (an outline shows
/// the new size and its snap), double-click for the image's own size again.
final class ImageResizeHandle: NSView {
    weak var textView: BitTextView?
    var hit: BitTextView.ImageHit?
    private(set) var isDragging = false
    private var startPoint: NSPoint = .zero
    private var startWidth: CGFloat = 0
    private var proposed: CGFloat?
    private let outline = OverlayShape(kind: .outline)
    private let label = NSTextField(labelWithString: "")

    /// The least size of a Mac control you point at (HIG, Layout: 20x20 pt on macOS).
    static let side: CGFloat = 20

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        wantsLayer = true
        toolTip = "Drag to resize, double-click for the actual size"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Over the image's bottom-right corner.
    func place() {
        guard let hit else { return }
        frame = NSRect(x: hit.rect.maxX - Self.side - 4, y: hit.rect.maxY - Self.side - 4, width: Self.side, height: Self.side)
    }

    override func draw(_ dirtyRect: NSRect) {
        // A white disc with a hairline, the stock look of a resize knob over content.
        let r = bounds.insetBy(dx: 1, dy: 1)
        let disc = NSBezierPath(ovalIn: r)
        NSColor.white.setFill()
        disc.fill()
        NSColor.black.withAlphaComponent(0.25).setStroke()
        disc.lineWidth = 1
        disc.stroke()
        let dot = NSBezierPath(ovalIn: r.insetBy(dx: 3.5, dy: 3.5))
        NSColor.controlAccentColor.setFill()
        dot.fill()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
    }

    /// For screenshots: the outline and label of a drag to `width`, without a drag.
    func showDrag(to width: CGFloat) {
        guard let textView else { return }
        textView.addSubview(outline, positioned: .below, relativeTo: self)
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.textColor = .secondaryLabelColor
        textView.addSubview(label)
        update(to: width)
    }

    override func mouseDown(with event: NSEvent) {
        guard let hit, let textView else { return }
        if event.clickCount == 2 {
            textView.setImageWidth(line: hit.line, width: nil)
            isHidden = true
            return
        }
        isDragging = true
        startPoint = textView.convert(event.locationInWindow, from: nil)
        startWidth = hit.rect.width
        textView.addSubview(outline, positioned: .below, relativeTo: self)
        label.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        label.textColor = .secondaryLabelColor
        textView.addSubview(label)
        update(to: startWidth)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let hit, let textView else { return }
        let p = textView.convert(event.locationInWindow, from: nil)
        let width = ImageWidth.snap(startWidth + (p.x - startPoint.x), column: hit.columnWidth, original: hit.naturalWidth)
        update(to: width)
    }

    override func mouseUp(with event: NSEvent) {
        guard isDragging, let hit, let textView else { return }
        isDragging = false
        outline.removeFromSuperview()
        label.removeFromSuperview()
        guard let w = proposed, abs(w - hit.rect.width) >= 1 else { return }
        textView.setImageWidth(line: hit.line, width: ImageWidth.stored(w, original: hit.naturalWidth, column: hit.columnWidth))
        // The image moved under the handle: find it again.
        self.hit = textView.currentHit(line: hit.line)
        place()
    }

    /// The outline of the new size (the image keeps its aspect), and its width in points.
    private func update(to width: CGFloat) {
        guard let hit else { return }
        proposed = width
        let h = hit.rect.height * width / max(1, hit.rect.width)
        let r = CGRect(x: hit.rect.minX, y: hit.rect.minY, width: width, height: h)
        outline.frame = r
        let percent = Int((width / hit.columnWidth * 100).rounded())
        label.stringValue = abs(width - hit.naturalWidth) < 1 ? "Actual Size" : "\(percent)%"
        label.sizeToFit()
        label.frame.origin = NSPoint(x: r.maxX - label.frame.width, y: r.maxY + 4)
        frame.origin = NSPoint(x: r.maxX - Self.side - 4, y: r.maxY - Self.side - 4)
    }
}

/// The source of an image dragged out of the page: a copy of its file wherever it lands.
final class ImageDragOutSource: NSObject, NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
#endif
