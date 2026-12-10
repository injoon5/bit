import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Image and link editing both apps share: heading links, image width and
/// captions, moving images. Each change is one undoable edit of
/// the text (`EditCommands`); the platforms only add the gestures.
extension BitTextView {

    // MARK: - Headings

    /// The page's headings (after the title), for `[[#` completion.
    public var headings: [PageHeading] {
        PageHeadings.list(engine.document, engine.storage.string as NSString)
    }

    /// Puts the caret at the start of the heading a link names and scrolls it
    /// near the top. False (and nothing moves) when the page has no such heading:
    /// the link then opens the page's top. On iPhone the keyboard stays down
    ///: the heading only scrolls into view, with the caret there if
    /// the text is already being edited.
    @discardableResult
    public func revealHeading(_ name: String) -> Bool {
        guard let h = PageHeadings.find(name, in: headings) else { return false }
        reveal(caret: h.location, line: h.line)
        #if os(macOS)
        // Where the link went, shown the way Find shows a match.
        let end = engine.document.lines[h.line].end
        if end > h.location { showFindIndicatorSoon(NSRange(location: h.location, length: end - h.location)) }
        #endif
        return true
    }

    /// Scrolls line `n` (0-based; the last line when there are fewer) near the
    /// top, the caret at its start as for a heading link: where Handoff, the
    /// scene's restoration and an `open` signal from a nearby device left off.
    public func revealLine(_ n: Int) {
        let lines = engine.document.lines
        guard !lines.isEmpty else { return }
        let line = min(max(0, n), lines.count - 1)
        reveal(caret: lines[line].start, line: line)
    }

    private func reveal(caret location: Int, line: Int) {
        let caret = NSRange(location: location, length: 0)
        _ = finishLayout(before: caret)
        #if os(macOS)
        focusText()
        textSelection = caret
        #else
        if isFirstResponder { textSelection = caret }
        #endif
        let lineStart = engine.document.lines[line].start
        guard let r = rect(for: NSRange(location: lineStart, length: 0)) else { return }
        #if os(macOS)
        scroll(CGPoint(x: visibleRect.minX, y: max(0, r.minY - 2 * EditorMetrics.textMargin)))
        #else
        let top = -adjustedContentInset.top
        let bottom = max(top, contentSize.height + adjustedContentInset.bottom - bounds.height)
        setContentOffset(CGPoint(x: contentOffset.x, y: min(bottom, max(top, r.minY - adjustedContentInset.top - EditorMetrics.textMargin))), animated: false)
        #endif
    }

    // MARK: - Images

    /// An image as the pointer or a touch finds it.
    public struct ImageHit: Equatable {
        /// The image's line, and its source (`blob:<sha>`).
        public var line: Int
        public var source: String
        /// Where it's drawn, in view coordinates.
        public var rect: CGRect
        /// Whether it's a cell of a gallery (galleries don't resize).
        public var inGallery: Bool
        /// The width set on its line (`|320`), nil for its own.
        public var width: CGFloat?
        /// Its own width in the column, and the column's width (for the snaps).
        public var naturalWidth: CGFloat
        public var columnWidth: CGFloat
    }

    /// The image (not a file chip) at a point in view coordinates, while its run is drawn (not shown as source).
    public func imageHit(at point: CGPoint) -> ImageHit? {
        allImageHits().first { $0.rect.contains(point) }
    }

    /// Every image drawn right now, in page order.
    func allImageHits() -> [ImageHit] {
        var out: [ImageHit] = []
        for run in engine.attachmentRuns {
            guard let (origin, drawing) = drawnOrigin(of: run), drawing.rects.count == run.sources.count else { continue }
            let rects = drawing.rects
            let images = run.sources.indices.filter { Attachments.describe(run.sources[$0]).kind != .pdf && Attachments.describe(run.sources[$0]).kind != .file }
            for k in images {
                let info = Attachments.describe(run.sources[k])
                out.append(ImageHit(line: run.lines.lowerBound + k, source: run.sources[k],
                                    rect: rects[k].offsetBy(dx: origin.x, dy: origin.y), inGallery: images.count > 1,
                                    width: run.widths[k], naturalWidth: AttachmentLayout.naturalWidth(info, column: engine.containerWidth),
                                    columnWidth: engine.containerWidth))
            }
        }
        return out
    }

    /// Sets an image's width (points of the column; nil: its own again), as
    /// one undo step; the caret and the scroll position stay.
    public func setImageWidth(line: Int, width: Int?) {
        guard let edit = EditCommands.setImageWidth(text: engine.storage.string as NSString, document: engine.document, line: line, width: width) else { return }
        replaceBlock(NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement,
                     actionName: width == nil ? "Reset Image Size" : "Resize Image")
    }

    /// Caption in the image's menu: a `*Caption*` line under the image (or
    /// its gallery) with the word selected to type over; an existing caption is selected.
    public func addCaption(toImageAt line: Int) {
        guard let edit = EditCommands.addCaption(text: engine.storage.string as NSString, document: engine.document, line: line) else { return }
        focusText()
        if edit.isNoOp {
            textSelection = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
        } else {
            apply(edit)
            undoManager?.setActionName("Add Caption")
        }
    }

    /// Moves an image's line before line `target` (the line count: to the end), as one undo step.
    public func moveImage(line: Int, before target: Int) {
        guard let edit = EditCommands.moveLine(text: engine.storage.string as NSString, document: engine.document, from: line, to: target) else { return }
        replaceBlock(NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement, actionName: "Move Image")
    }

    /// Where an image dragged from line `moving` would go for a point (view
    /// coordinates): the line it goes before, and where to draw the drop
    /// indicator (a vertical bar between gallery cells, or a horizontal one
    /// between lines). Nil where it wouldn't move.
    public func imageDropTarget(at point: CGPoint, moving: Int) -> (before: Int, indicator: CGRect)? {
        let lines = engine.document.lines
        // Onto an image: before or after it, by which half of it the point is in.
        let hits = allImageHits()
        if let hit = hits.first(where: { $0.rect.insetBy(dx: -AttachmentLayout.gap / 2, dy: -AttachmentLayout.gap / 2).contains(point) }) {
            let after = hit.inGallery ? point.x > hit.rect.midX : point.y > hit.rect.midY
            let before = hit.line + (after ? 1 : 0)
            guard before != moving, before != moving + 1 else { return nil }
            let indicator = hit.inGallery
                ? CGRect(x: (after ? hit.rect.maxX + AttachmentLayout.gap / 2 : hit.rect.minX - AttachmentLayout.gap / 2) - 1.5, y: hit.rect.minY, width: 3, height: hit.rect.height)
                : CGRect(x: textOrigin.x, y: (after ? hit.rect.maxY + AttachmentLayout.gap / 2 : hit.rect.minY - AttachmentLayout.gap / 2) - 1.5, width: columnWidth, height: 3)
            return (before, indicator)
        }
        // Between lines of text: before the line under the point, or after it.
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return nil }
        let origin = textOrigin
        let local = CGPoint(x: max(0, point.x - origin.x), y: point.y - origin.y)
        guard let fragment = tlm.textLayoutFragment(for: local) else { return nil }
        let offset = cm.offset(from: cm.documentRange.location, to: fragment.rangeInElement.location)
        let i = engine.document.lineIndex(containing: offset)
        let frame = fragment.layoutFragmentFrame
        let after = local.y > frame.midY
        let before = min(lines.count, i + (after ? 1 : 0))
        guard before > 0, before != moving, before != moving + 1 else { return nil }
        let y = (after ? frame.maxY : frame.minY) + origin.y
        return (before, CGRect(x: origin.x, y: y - 1.5, width: columnWidth, height: 3))
    }
}
