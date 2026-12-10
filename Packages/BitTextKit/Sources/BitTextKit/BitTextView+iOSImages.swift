#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import BitKit

// The text view's images: the selected image's width and caption, and moving images.
extension BitTextView {
    // MARK: - Selected image: width and caption

    /// The snap tick while resizing, anchored to the text at the handle.
    private var snapHaptic: UIImpactFeedbackGenerator { UIImpactFeedbackGenerator(style: .light, view: self) }

    func selectImage(_ hit: ImageHit) {
        if imageOutline.superview == nil { setUpImageSelection() }
        selectedImage = hit
        addSubview(imageOutline)
        if !hit.inGallery { addSubview(imageHandle) } else { imageHandle.removeFromSuperview() }
        placeImageSelection(hit.rect)
        showImageMenu()
    }

    private func showImageMenu() {
        guard let hit = selectedImage else { return }
        imageMenuDelegate.targetRect = hit.rect
        imageMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "bit-image", sourcePoint: CGPoint(x: hit.rect.midX, y: hit.rect.minY)))
    }

    func deselectImage() {
        guard selectedImage != nil else { return }
        selectedImage = nil
        imageOutline.removeFromSuperview()
        imageHandle.removeFromSuperview()
        imageMenu.dismissMenu()
    }

    private func setUpImageSelection() {
        imageOutline.isUserInteractionEnabled = false
        // A layer's color is fixed: resolve it again when light and dark switch.
        imageOutline.layer.borderColor = tintColor.resolvedColor(with: traitCollection).cgColor
        imageOutline.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (outline: UIView, _: UITraitCollection) in
            guard let self else { return }
            outline.layer.borderColor = self.tintColor.resolvedColor(with: outline.traitCollection).cgColor
        }
        imageOutline.layer.borderWidth = 2.5
        imageOutline.layer.cornerRadius = 10
        imageOutline.layer.cornerCurve = .continuous
        // A 44 pt target around a 14 pt knob.
        imageHandle.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        let knob = UIView(frame: CGRect(x: 15, y: 15, width: 14, height: 14))
        knob.backgroundColor = tintColor
        knob.layer.cornerRadius = 7
        knob.layer.borderColor = UIColor.white.cgColor
        knob.layer.borderWidth = 2
        knob.isUserInteractionEnabled = false
        imageHandle.addSubview(knob)
        imageHandle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(resizeImage(_:))))
        let reset = UITapGestureRecognizer(target: self, action: #selector(resetImageSize))
        reset.numberOfTapsRequired = 2
        imageHandle.addGestureRecognizer(reset)
        imageMenuDelegate.owner = self
        addInteraction(imageMenu)
    }

    private func placeImageSelection(_ rect: CGRect) {
        imageOutline.frame = rect.insetBy(dx: -3, dy: -3)
        imageHandle.center = CGPoint(x: rect.maxX, y: rect.maxY)
    }

    /// After a layout pass the image may sit elsewhere: follow it by its line.
    func layoutImageSelection() {
        guard let sel = selectedImage, !isResizingImage else { return }
        guard let hit = allImageHits().first(where: { $0.line == sel.line && $0.source == sel.source }) else { return deselectImage() }
        selectedImage = hit
        placeImageSelection(hit.rect)
    }

    @objc private func resizeImage(_ g: UIPanGestureRecognizer) {
        guard let hit = selectedImage else { return }
        switch g.state {
        case .began:
            isResizingImage = true
            resizeStart = hit.rect
            resizeWidth = hit.rect.width
            imageMenu.dismissMenu()
        case .changed:
            let raw = resizeStart.width + g.translation(in: self).x
            let w = ImageWidth.snap(raw, column: hit.columnWidth, original: hit.naturalWidth)
            if w != resizeWidth, ImageWidth.snaps(column: hit.columnWidth, original: hit.naturalWidth).contains(w) {
                snapHaptic.impactOccurred(at: g.location(in: self))
            }
            resizeWidth = w
            let h = resizeStart.height * w / max(1, resizeStart.width)
            placeImageSelection(CGRect(x: resizeStart.minX, y: resizeStart.minY, width: w, height: h))
        case .ended:
            isResizingImage = false
            setImageWidthKeepingUndo(hit, width: ImageWidth.stored(resizeWidth, original: hit.naturalWidth, column: hit.columnWidth))
            showImageMenu()
        default:
            isResizingImage = false
            placeImageSelection(hit.rect)
        }
    }

    @objc private func resetImageSize() {
        guard let hit = selectedImage, hit.width != nil else { return }
        setImageWidthKeepingUndo(hit, width: nil)
    }

    /// The model's width edit, through UIKit's `replace` (one undo step that
    /// keeps the text's earlier steps; `setImageWidth` edits the storage
    /// directly, which drops them on iPhone). The image stays selected.
    private func setImageWidthKeepingUndo(_ hit: ImageHit, width: Int?) {
        guard let edit = EditCommands.setImageWidth(text: engine.storage.string as NSString, document: engine.document, line: hit.line, width: width),
              let range = textRange(edit.range) else { return placeImageSelection(hit.rect) }
        let sel = Self.shiftedSelection(selectedRange, afterReplacing: NSRange(location: edit.range.lowerBound, length: edit.range.count),
                                        withLength: (edit.replacement as NSString).length)
        let offset = contentOffset
        isResizingImage = true
        isApplying = true
        replace(range, withText: edit.replacement)
        isApplying = false
        undoManager?.setActionName(width == nil ? "Reset Image Size" : "Resize Image")
        selectedRange = sel
        setContentOffset(offset, animated: false)
        textDidChange()
        isResizingImage = false
        layoutIfNeeded()
        if let fresh = allImageHits().first(where: { $0.line == hit.line }) {
            selectedImage = fresh
            placeImageSelection(fresh.rect)
        }
    }

    fileprivate func imageMenuElements() -> [UIMenuElement] {
        guard let hit = selectedImage else { return [] }
        var items: [UIMenuElement] = [
            UIAction(title: "Open") { [weak self] _ in
                self?.deselectImage()
                _ = self?.open(.attachment(hit.source))
            },
        ]
        let hasCaption = EditCommands.imageRun(document: engine.document, line: hit.line)?.caption != nil
        items.append(UIAction(title: hasCaption ? "Edit Caption" : "Add Caption") { [weak self] _ in
            self?.deselectImage()
            self?.addCaption(toImageAt: hit.line)
        })
        if hit.width != nil, !hit.inGallery {
            items.append(UIAction(title: "Reset Size") { [weak self] _ in self?.resetImageSize() })
        }
        // A drawing made in bit opens on its canvas again.
        if callbacks.editDrawing != nil, let drawing = Self.drawingData(hit.source) {
            items.insert(UIAction(title: "Edit Drawing") { [weak self] _ in
                self?.deselectImage()
                self?.editDrawing(drawing, source: hit.source, line: hit.line)
            }, at: 1)
        }
        return unitEditActions() + items
    }

    /// Opens the drawing's canvas; what it saves replaces the image on `line`.
    func editDrawing(_ drawing: Data, source: String, line: Int) {
        callbacks.editDrawing?(drawing) { [weak self] new in
            self?.replaceAttachmentSource(source, with: new, onLine: line)
        }
    }

    /// `-BitShow drawing`: Edit Drawing on the image `source`, as its menu does. False when it
    /// isn't a drawing.
    @_spi(Checks) public func checkEditDrawing(_ source: String) -> Bool {
        let ns = engine.storage.string as NSString
        let at = ns.range(of: source).location
        guard at != NSNotFound, let drawing = Self.drawingData(source) else { return false }
        editDrawing(drawing, source: source, line: engine.document.lineIndex(containing: at))
        return true
    }

    /// The PencilKit data a drawing's PNG carries, or nil (not a drawing, not here yet).
    static func drawingData(_ source: String) -> Data? {
        guard let url = Attachments.file?(source), url.pathExtension.lowercased() == "png" || source.hasPrefix("blob:"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return DrawingImage.drawing(in: data)
    }

    /// The image `old` on line `line` becomes `new` (an edited drawing), as one undo step.
    func replaceAttachmentSource(_ old: String, with new: String, onLine line: Int) {
        let doc = engine.document
        guard line < doc.lines.count else { return }
        let l = doc.lines[line]
        let ns = engine.storage.string as NSString
        let found = ns.range(of: old, options: [], range: NSRange(location: l.start, length: l.length))
        guard found.location != NSNotFound else { return }
        let caret = selectionRange
        apply(TextEdit(range: found.location..<NSMaxRange(found), replacement: new, selection: caret))
        undoManager?.setActionName("Edit Drawing")
    }

    final class ImageMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
        weak var owner: BitTextView?
        var targetRect: CGRect = .zero
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            UIMenu(children: owner?.imageMenuElements() ?? [])
        }
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
            targetRect
        }
    }

    // MARK: - Moving images

    /// Moves line `from` to just before line `to` (`lines.count`: the end), as
    /// one undo step ("Move Image"). Two small edits through UIKit's own
    /// `replace` (an insert, a delete) in one undo group: a direct storage edit
    /// (`replaceBlock`) makes UIKit's text undo manager drop the steps before it.
    fileprivate func moveLine(_ from: Int, toBefore to: Int) {
        let old = engine.document
        let n = old.lines.count
        guard from < n, to <= n, to != from, to != from + 1 else { return }
        let ns = engine.storage.string as NSString
        let line = old.lines[from]
        let text = ns.substring(with: NSRange(location: line.start, length: line.length))
        // What goes away: the line and its newline (the newline before it for the last line).
        let removal = from + 1 < n ? line.start..<old.lines[from + 1].start : old.lines[from - 1].end..<line.end
        // Where it goes: before line `to`, or after the last line.
        let at = to < n ? old.lines[to].start : ns.length
        let insertion = to < n ? text + "\n" : "\n" + text
        var sel = selectedRange
        let offset = contentOffset
        func edit(_ r: Range<Int>, _ replacement: String) {
            guard let range = textRange(r) else { return }
            sel = Self.shiftedSelection(sel, afterReplacing: NSRange(location: r.lowerBound, length: r.count),
                                        withLength: (replacement as NSString).length)
            replace(range, withText: replacement)
        }
        undoManager?.beginUndoGrouping()
        registerGalleryRestyle()
        isApplying = true
        if at > removal.lowerBound {
            edit(at..<at, insertion)
            edit(removal, "")
        } else {
            edit(removal, "")
            edit(at..<at, insertion)
        }
        isApplying = false
        undoManager?.endUndoGrouping()
        undoManager?.setActionName("Move Image")
        selectedRange = NSRange(location: min(sel.location, (self.text as NSString).length), length: 0)
        restyleGalleries()
        setContentOffset(offset, animated: false)
        textDidChange()
    }

    /// Every gallery restyled and laid out again: each draws from its first
    /// line, which a line moving in or out of it below doesn't touch.
    private func restyleGalleries() {
        let doc = engine.document
        var lines = IndexSet()
        for run in engine.attachmentRuns {
            lines.insert(integersIn: run.lines)
            if let caption = run.caption { lines.insert(caption) }
        }
        let valid = lines.filter { $0 < doc.lines.count }
        guard !valid.isEmpty else { return }
        engine.restyleLines(valid)
        if let tlm = textLayoutManager, let cm = tlm.textContentManager,
           let a = cm.location(cm.documentRange.location, offsetBy: doc.lines[valid[0]].start),
           let b = cm.location(cm.documentRange.location, offsetBy: doc.lines[valid[valid.count - 1]].end),
           let r = NSTextRange(location: a, end: b) {
            tlm.invalidateLayout(for: r)
            tlm.textViewportLayoutController.layoutViewport()
        }
    }

    /// Undo and Redo of a move restyle the galleries once UIKit has put the text back.
    private func registerGalleryRestyle() {
        undoManager?.registerUndo(withTarget: self) { tv in
            tv.registerGalleryRestyle()
            DispatchQueue.main.async { tv.restyleGalleries() }
        }
    }

    /// A drag of the image at `from` dropped at `to`, without gestures
    /// (`-BitShow gallerymove`): the indicator it showed, or nil if nothing moved.
    @_spi(Checks) public func checkImageDrop(from: CGPoint, to: CGPoint) -> CGRect? {
        guard let hit = imageHit(at: from), let t = imageDropTarget(at: to, moving: hit.line) else { return nil }
        moveLine(hit.line, toBefore: t.before)
        return t.indicator
    }

    /// The drop bar as a drag of the image at `from` over `to` shows it, for a screenshot (`-BitShow gallerydrop`).
    @_spi(Checks) public func showImageDrop(from: CGPoint, to: CGPoint) {
        guard let hit = imageHit(at: from), let t = imageDropTarget(at: to, moving: hit.line) else { return }
        imageDrag.showIndicator(t.indicator, in: self)
        selectImageForCheck(hit)
    }

    private func selectImageForCheck(_ hit: ImageHit) {
        if imageOutline.superview == nil { setUpImageSelection() }
        addSubview(imageOutline)
        imageOutline.frame = hit.rect.insetBy(dx: -3, dy: -3)
        imageOutline.alpha = 0.6
    }

    @_spi(Checks) public func drawnGalleries() -> [Int] {
        engine.attachmentRuns.map { run in
            (engine.storage.attribute(.bitAttachments, at: run.range.lowerBound, effectiveRange: nil) as? AttachmentDrawing)?.sources.count ?? -1
        }
    }

    /// Touch and hold an image to lift it, then drop it beside another cell of
    /// a gallery, onto another gallery or between lines: the image's line moves.
    /// The text's drop delegate performs that drop itself (by line, with a bar for
    /// where it goes) and leaves every other drop to UIKit. The lifted image also
    /// carries its file, so it can be dropped in Files or another app (B-22).
    final class ImageDragHandler: NSObject, UIDragInteractionDelegate, UITextDropDelegate {
        weak var owner: BitTextView?
        private let indicator = UIView()
        private final class Lifted: NSObject {
            let line: Int
            weak var view: BitTextView?
            init(line: Int, view: BitTextView) { self.line = line; self.view = view }
        }

        func showIndicator(_ rect: CGRect, in view: BitTextView) {
            view.addSubview(indicator)
            indicator.frame = rect
        }

        func install(on view: BitTextView) {
            owner = view
            view.addInteraction(UIDragInteraction(delegate: self))
            view.textDropDelegate = self
            indicator.backgroundColor = view.tintColor
            indicator.layer.cornerRadius = 1.5
            indicator.isUserInteractionEnabled = false
        }

        // Drag

        func dragInteraction(_ interaction: UIDragInteraction, itemsForBeginning session: any UIDragSession) -> [UIDragItem] {
            guard let owner, owner.isEditable, owner.markedTextRange == nil,
                  let hit = owner.imageHit(at: session.location(in: owner)) else { return [] }
            let item = UIDragItem(itemProvider: Attachments.itemProvider(hit.source) ?? NSItemProvider())
            item.localObject = Lifted(line: hit.line, view: owner)
            return [item]
        }

        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview? {
            guard let owner, let hit = owner.imageHit(at: session.location(in: owner)) else { return nil }
            let params = UIDragPreviewParameters()
            params.visiblePath = UIBezierPath(roundedRect: hit.rect, cornerRadius: 8)
            return UITargetedDragPreview(view: owner, parameters: params)
        }

        /// Out to other apps only when the image's file came along.
        func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession) -> Bool {
            !session.items.contains { !$0.itemProvider.registeredContentTypes.isEmpty }
        }

        func dragInteraction(_ interaction: UIDragInteraction, session: any UIDragSession, didEndWith operation: UIDropOperation) {
            indicator.removeFromSuperview()
        }

        // Drop (the text view's own drop interaction)

        private func lifted(_ session: any UIDropSession) -> Lifted? {
            guard let l = session.localDragSession?.items.first?.localObject as? Lifted, l.view === owner else { return nil }
            return l
        }

        private func target(_ session: any UIDropSession) -> (before: Int, indicator: CGRect)? {
            guard let owner, let l = lifted(session) else { return nil }
            return owner.imageDropTarget(at: session.location(in: owner), moving: l.line)
        }

        func textDroppableView(_ view: any UIView & UITextDroppable, proposalForDrop drop: any UITextDropRequest) -> UITextDropProposal {
            guard lifted(drop.dropSession) != nil else { return drop.suggestedProposal }
            let p = UITextDropProposal(operation: target(drop.dropSession) == nil ? .cancel : .move)
            p.dropPerformer = .delegate
            return p
        }

        func textDroppableView(_ view: any UIView & UITextDroppable, dropSessionDidUpdate session: any UIDropSession) {
            guard let owner, lifted(session) != nil else { return }
            guard let t = target(session) else { return indicator.removeFromSuperview() }
            if indicator.superview !== owner { owner.addSubview(indicator) }
            indicator.frame = t.indicator
        }

        func textDroppableView(_ view: any UIView & UITextDroppable, willPerformDrop drop: any UITextDropRequest) {
            indicator.removeFromSuperview()
            guard let owner, let l = lifted(drop.dropSession), let t = target(drop.dropSession) else { return }
            owner.moveLine(l.line, toBefore: t.before)
        }

        func textDroppableView(_ view: any UIView & UITextDroppable, dropSessionDidExit session: any UIDropSession) { indicator.removeFromSuperview() }
        func textDroppableView(_ view: any UIView & UITextDroppable, dropSessionDidEnd session: any UIDropSession) { indicator.removeFromSuperview() }
    }
}
#endif
