import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the Mac and iPhone `BitTextView`s do the same way. Each class keeps
/// what its SDK forces on it (overrides, gestures and clicks, the system
/// spell checker, the iPhone's own undo for direct edits) and calls in here
/// at the same moments. The few platform calls this needs are the shims at
/// the end of each platform file: `textSelection`, `textOrigin`,
/// `columnWidth`, `isEditingText`, `hasComposition`, `focusText()`,
/// `apply(_:)`, `replaceBlock(_:with:actionName:)`, `matchEmptyCaret(_:)`,
/// and `redrawFragment(_:)`.
extension BitTextView {

    // MARK: - Setup

    /// The TextKit 2 stack: a container exactly as wide as the text (no
    /// padding), and the engine on its storage.
    static func makeStack(theme: EditorTheme) -> (NSTextContainer, EditorEngine) {
        let contentStorage = NSTextContentStorage()
        #if os(iOS)
        let layoutManager: NSTextLayoutManager = BitTextLayoutManager()
        #else
        let layoutManager = NSTextLayoutManager()
        #endif
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        let engine = EditorEngine(storage: contentStorage.textStorage!, theme: theme)
        // Folded sections are left out of layout (the delegate is weak; the engine keeps it).
        contentStorage.delegate = engine.folds
        return (container, engine)
    }

    /// Hooks the engine, the layout delegate and the full layout to the view (after `super.init`).
    func wireEngine() {
        textLayoutManager?.delegate = engine.layoutDelegate
        engine.textLayoutManager = textLayoutManager
        engine.isComposing = { [unowned self] in composing || hasComposition }
        engine.onFullRestyle = { [unowned self] in
            if automaticFullLayout { fullLayout.start(textLayoutManager) }
        }
        engine.onOverlaysChanged = { [unowned self] in
            // Embeds measure now, so the block's line is right in the frame that shows the change.
            syncEmbeds()
            setNeedsOverlayLayout()
        }
        engine.onRedraw = { [unowned self] range in redrawFragments(in: range) }
        engine.onLayoutInvalidated = { [unowned self] range in layoutInvalidated(range) }
        engine.embedHeight = { [unowned self] id in embedHeights[id] ?? EditorMetrics.embedDefaultHeight }
        engine.onFoldsChanged = { [unowned self] range in
            foldsChanged(range)
            engine.saveFolds()
        }
        fullLayout.viewDidComplete = { [weak self] in
            // The height is the estimate until the viewport lays out again.
            self?.textLayoutManager?.textViewportLayoutController.layoutViewport()
            #if os(macOS)
            self?.needsLayout = true
            #else
            self?.linesMayHaveMoved = true
            self?.setNeedsLayout()
            #endif
        }
    }

    // MARK: - For the app

    /// The page's text, exactly as stored.
    public var markdown: String { engine.storage.string }

    /// Whether IME composition (Korean) is going on: the text isn't final yet.
    public var isComposing: Bool { engine.isComposing() }

    /// The look the text is styled with (fixed sizes from `init(theme:)`, the page's font and width).
    public var theme: EditorTheme { engine.theme }

    /// The page's font and width (the Aa settings); a nil width keeps the
    /// current one. False when they didn't change.
    @discardableResult
    public func setPage(font: PageFont, width: PageWidth? = nil) -> Bool {
        var theme = engine.theme
        theme.font = font
        theme.width = width ?? theme.width
        guard theme != engine.theme else { return false }
        engine.theme = theme
        #if os(macOS)
        updateColumnInsets()
        #endif
        let sel = textSelection
        if sel.length == 0, !isComposing { typingAttributes = engine.typingAttributes(at: sel.location) }
        return true
    }

    /// The height of the `titleAccessory` (0 = none): the room the title's
    /// paragraph spacing makes for it.
    public var titleAccessoryHeight: CGFloat {
        get { engine.titleAccessoryHeight }
        set { engine.titleAccessoryHeight = newValue }
    }

    /// Runs a slash command picked in completion over its `trigger` text.
    public func runSlash(_ command: SlashCommand, trigger: Range<Int>) {
        runCommand { text, document, _ in
            trigger.upperBound <= text.length ? EditCommands.slash(command, text: text, document: document, trigger: trigger) : nil
        }
    }

    /// Focuses the text with the caret at the end of the title (the first line).
    public func focusEndOfTitle() {
        focusText()
        textSelection = NSRange(location: engine.document.lines.first?.end ?? engine.storage.length, length: 0)
    }

    /// Focuses the text with the title's words selected (Rename… with no sidebar).
    public func selectTitle() {
        focusText()
        guard let line = engine.document.lines.first else { return }
        let start = min(line.end, line.start + line.style.contentStart)
        textSelection = NSRange(location: start, length: line.end - start)
    }

    /// Every attachment's source, in page order (Quick Look pages through them).
    public func attachmentSources() -> [String] {
        engine.attachmentRuns.flatMap(\.sources)
    }

    /// Where an attachment is drawn, in view coordinates (Quick Look zooms from it).
    public func attachmentRect(_ src: String) -> CGRect? {
        for run in engine.attachmentRuns {
            guard let i = run.sources.firstIndex(of: src), let (origin, drawing) = drawnOrigin(of: run) else { continue }
            guard drawing.rects.indices.contains(i) else { return nil }
            return drawing.rects[i].offsetBy(dx: origin.x, dy: origin.y)
        }
        return nil
    }

    /// Where a run is drawn right now: the origin of its rects in view coordinates, and its
    /// record. Over its first line when its source is hidden; under its last source line
    /// when the caret is in it (where the editor keeps it drawn). Nil when it isn't drawn.
    func drawnOrigin(of run: EditorEngine.AttachmentRun) -> (origin: CGPoint, drawing: AttachmentDrawing)? {
        guard let drawn = engine.drawn(run), let f = fragmentFrame(at: drawn.location) else { return nil }
        let origin = textOrigin
        return (CGPoint(x: origin.x, y: origin.y + (drawn.below ? f.maxY - drawn.drawing.height : f.minY)), drawn.drawing)
    }

    /// Focuses the text with the caret at the end of line `n` (the last line
    /// when there are fewer), scrolled into view.
    public func caretToEnd(ofLine n: Int) {
        let lines = engine.document.lines
        let caret = lines.isEmpty ? engine.storage.length : lines[min(n, lines.count - 1)].end
        focusText()
        textSelection = NSRange(location: caret, length: 0)
        scrollRangeToVisible(textSelection)
    }

    /// Inserts attachment lines picked elsewhere (the /image picker) at the caret.
    public func insertAttachmentLines(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        apply(AttachmentInsert.edit(lines: lines, text: engine.storage.string as NSString, document: engine.document,
                                    caret: min(textSelection.location, engine.storage.length)))
        undoManager?.setActionName(lines.count == 1 ? "Insert Attachment" : "Insert Attachments")
    }

    // MARK: - For benchmarks and self-checks

    @_spi(Checks) public var document: MarkdownDocument { engine.document }
    @_spi(Checks) public var stats: EditorEngine.Stats { engine.stats }
    @_spi(Checks) public var tables: [TableBlock] { engine.tables }
    @_spi(Checks) public func emptyLineCaretHeight(at caret: Int) -> CGFloat? { engine.emptyLineCaretHeight(at: caret) }
    /// How often fragments drew (all, and those that drew attachments).
    @_spi(Checks) public static var drawCounts: (all: Int, attachments: Int) { (BitLayoutFragment.drawCount, BitLayoutFragment.attachmentDrawCount) }
    /// The images whose last drawing was the skeleton (once they have all arrived, none on screen may be among them).
    @_spi(Checks) public static var skeletonLast: Set<String> { BitLayoutFragment.skeletonLast }
    /// The layout frame of the line that starts at `location` (container coordinates), as it is now.
    @_spi(Checks) public func lineFrame(at location: Int) -> CGRect? { fragmentFrame(at: location) }

    /// On for a check's or a bench's baseline run (`-BitRenderBefore YES`): the rendering as it
    /// was before steps C, D and F reached the iPhone. An arrival restyles its lines, the views
    /// over the text are placed a turn after their lines move, an image gives way to its
    /// source while the caret is on its line.
    @_spi(Checks) public static var rendersAsBefore = false

    // MARK: - Links: where they are, and what a click or tap on one does

    /// Something in the text that opens on a click or tap, and the range of its text.
    struct LinkHit: Equatable {
        var target: EditorEngine.Target
        var range: NSRange
        /// A page link or a web link (a date or a tag opens too, but has no link of its own to edit or copy).
        var isLink: Bool {
            switch target { case .page, .heading, .web: true; default: false }
        }
    }

    /// Set by checks: takes what would have opened (a page, a URL in the browser), so nothing real does.
    @_spi(Checks) public static var checkOpener: ((String) -> Void)?

    /// The rects of `range`, one for each line it is on, each as tall as its line: the whole
    /// line height, not the glyphs' own box (the view's coordinates).
    func lineRects(for range: NSRange) -> [CGRect] {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: range.location) else { return [] }
        var out: [CGRect] = []
        let origin = textOrigin
        tlm.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
            guard let paragraph = fragment.textElement as? NSTextParagraph, let first = paragraph.elementRange?.location else { return false }
            let text = paragraph.attributedString
            let base = tlm.offset(from: tlm.documentRange.location, to: first)
            let frame = fragment.layoutFragmentFrame
            for line in fragment.textLineFragments {
                let on = line.characterRange
                let a = max(range.location - base, on.location), b = min(NSMaxRange(range) - base, NSMaxRange(on))
                guard a < b else { continue }
                let x0 = BitLayoutFragment.glyphX(line, a, in: text), x1 = BitLayoutFragment.glyphX(line, b, in: text)
                let bounds = line.typographicBounds
                out.append(CGRect(x: origin.x + frame.minX + bounds.minX + min(x0, x1), y: origin.y + frame.minY + bounds.minY,
                                  width: abs(x1 - x0), height: bounds.height))
            }
            return false
        }
        return out
    }

    /// What opens at `point`: a page link, a web link, a date or a tag whose text is there.
    /// Anywhere on its run counts, over the full height of its lines (before, only the lower
    /// part of the glyphs did). `index`: the insertion point nearest to `point`.
    func linkHit(at point: CGPoint, insertion index: Int) -> LinkHit? {
        let length = engine.storage.length
        guard length > 0, !engine.document.lines.isEmpty else { return nil }
        let string = engine.storage.string as NSString
        for i in [index, index - 1] where i >= 0 && i < length {
            let paragraph = string.paragraphRange(for: NSRange(location: i, length: 0))
            var range = NSRange()
            var target: EditorEngine.Target?
            if let link = engine.storage.attribute(.bitLink, at: i, longestEffectiveRange: &range, in: paragraph) as? String, let t = PageLink.target(link) {
                target = t.heading.map { .heading(page: t.id, heading: $0) } ?? .page(t.id)
            } else if let url = engine.storage.attribute(.bitURL, at: i, longestEffectiveRange: &range, in: paragraph) as? String {
                target = .web(url)
            } else if let iso = engine.storage.attribute(.bitDate, at: i, longestEffectiveRange: &range, in: paragraph) as? String {
                target = .date(iso)
            } else if callbacks.openTag != nil {
                let line = engine.document.lines[engine.document.lineIndex(containing: i)]
                if let run = line.style.runs.first(where: { $0.style.contains(.tag) && $0.range.contains(i - line.start) }), let tag = run.payload {
                    target = .tag(tag)
                    range = NSRange(location: line.start + run.range.lowerBound, length: run.range.count)
                }
            }
            guard let target, range.length > 0 else { continue }
            if lineRects(for: range).contains(where: { $0.insetBy(dx: -1, dy: 0).contains(point) }) { return LinkHit(target: target, range: range) }
        }
        return nil
    }

    /// Whether the source of the link or date at `range` shows (the caret is on it): then it is
    /// being edited, and a click or tap in it moves the caret as in any text.
    func showsSource(_ hit: LinkHit) -> Bool {
        guard hit.range.location > 0, hit.range.location <= engine.storage.length else { return false }
        if case .tag = hit.target { return false }
        let font = engine.storage.attribute(.font, at: hit.range.location - 1, effectiveRange: nil) as? PlatformFont
        return (font?.pointSize ?? 0) >= 1
    }

    /// Edit Link: the link's source opens as text, with the caret at the end of the link's
    /// text. It closes when the caret leaves it.
    func editLink(_ hit: LinkHit) {
        var end = NSMaxRange(hit.range)
        // A web link's range ends with the hidden `]` its arrow stands on.
        if case .web = hit.target, end > hit.range.location, (engine.storage.string as NSString).character(at: end - 1) == 0x5D { end -= 1 }
        var plain = engine.selectionRules
        plain.openedSpan = nil
        engine.openSpan = plain.linkSpan(at: end) ?? plain.linkSpan(at: hit.range.location)
        textSelection = NSRange(location: end, length: 0)
        flushStyles()
    }

    /// What Copy Link puts on the pasteboard: a web link's URL; for a page link, the link the
    /// owner writes for it (`callbacks.pageLink`), or else its own source (`[[Title|p:id]]`).
    func linkText(_ hit: LinkHit) -> String? {
        switch hit.target {
        case .web(let url): return url
        case .page(let id): if let text = callbacks.pageLink?(id, nil) { return text }
        case .heading(let id, let heading): if let text = callbacks.pageLink?(id, heading) { return text }
        default: return nil
        }
        let line = engine.document.lines[engine.document.lineIndex(containing: hit.range.location)]
        // The link's whole source: the span its opening marker is revealed by.
        guard let span = line.style.markers.last(where: { line.start + $0.range.upperBound <= hit.range.location && $0.kind == .inline })?.revealRange,
              line.start + span.upperBound <= engine.storage.length else { return nil }
        return (engine.storage.string as NSString).substring(with: NSRange(location: line.start + span.lowerBound, length: span.count))
    }

    // MARK: - The link under the pointer or a finger

    /// The web link at `index` (or just before it): the whole range of its text.
    func webLinkRange(at index: Int) -> NSRange? {
        let length = engine.storage.length
        for i in [index, index - 1] where i >= 0 && i < length {
            var range = NSRange()
            if engine.storage.attribute(.bitURL, at: i, longestEffectiveRange: &range, in: NSRange(location: 0, length: length)) != nil { return range }
        }
        return nil
    }

    /// Makes `range` the active web link (nil: none) and has the lines it is on, and the lines
    /// the last one was on, drawn again. Nothing is restyled or laid out.
    func setActiveLink(_ range: NSRange?, pressed: Bool) {
        let delegate = engine.layoutDelegate
        let new = range.map { BitTextLayoutDelegate.ActiveLink(range: $0, pressed: pressed) }
        let old = delegate.activeLink
        guard old != new else { return }
        delegate.activeLink = new
        let length = engine.storage.length
        for r in [old?.range, range].compactMap({ $0 }) where r.location < length && !engine.document.lines.isEmpty {
            for i in engine.document.lineIndices(touching: r.location..<min(NSMaxRange(r), length)) {
                let line = engine.document.lines[i]
                _ = redrawFragments(in: line.start..<line.end)
            }
        }
    }

    // MARK: - Drawing a fragment again without laying it out

    /// Draws the fragments of `range` again: for something that changes how they draw but not
    /// their text, attributes or size (a decode that arrived, a step of a fade, the link under
    /// the pointer, a selection over a block). Every fragment the range touches is drawn, not
    /// only the first. Nothing here reads the viewport: its state is only current inside
    /// `textViewportLayoutControllerDidLayout` (NSTextViewportLayoutController.h).
    ///
    /// - Mac (`redrawFragment(_:)`): the fragment's own view is marked. One that has no view now
    ///   is kept, and is marked when a viewport layout brings it in (`redrawPendingFragments`).
    /// - iPhone: the views that show the fragment draw again (`FragmentSurfaces.redraw(_:)`); with
    ///   the hook off, its layout is invalidated and the viewport laid out again.
    ///
    /// False when the Mac finds no view for a fragment that is on screen (AppKit shows fragments
    /// another way): the engine restyles the lines instead, which lays them out again too.
    func redrawFragments(in range: Range<Int>) -> Bool {
        guard !Self.rendersAsBefore, let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: range.lowerBound),
              let end = cm.location(cm.documentRange.location, offsetBy: max(range.lowerBound, min(range.upperBound, engine.storage.length))) else { return false }
        var fragments: [NSTextLayoutFragment] = []
        tlm.enumerateTextLayoutFragments(from: start, options: []) { fragment in
            fragments.append(fragment)
            return fragment.rangeInElement.endLocation.compare(end) == .orderedAscending
        }
        var ok = true
        for fragment in fragments where !redrawFragment(fragment) { ok = false }
        return ok
    }

    /// Whether the fragment's frame is in the part of the view on screen now.
    func isOnScreen(_ fragment: NSTextLayoutFragment) -> Bool {
        let f = fragment.layoutFragmentFrame.offsetBy(dx: textOrigin.x, dy: textOrigin.y)
        #if os(macOS)
        return f.intersects(visibleRect)
        #else
        return f.intersects(bounds)
        #endif
    }

    // MARK: - Reading position across a change from elsewhere

    /// The line at the top of what is on screen: its offset, and how far its top is from the top edge.
    struct ReadingAnchor {
        var offset: Int
        var dy: CGFloat
    }

    func readingAnchor() -> ReadingAnchor? {
        guard let tlm = textLayoutManager, engine.storage.length > 0 else { return nil }
        let origin = textOrigin
        let top = visibleTop
        guard let fragment = tlm.textLayoutFragment(for: CGPoint(x: 0, y: max(0, top - origin.y))) else { return nil }
        return ReadingAnchor(offset: tlm.offset(from: tlm.documentRange.location, to: fragment.rangeInElement.location),
                             dy: fragment.layoutFragmentFrame.minY + origin.y - top)
    }

    /// A reading anchor being held after a change from elsewhere: until `until`, or until the
    /// person scrolls (the top is no longer where it was last put).
    struct HeldAnchor {
        var anchor: ReadingAnchor
        var until: CFTimeInterval
        var top: CGFloat
    }

    /// After `range` was replaced by `length` characters: if the change was all above the anchor
    /// line, that line is held where it was on screen (A2-11). TextKit moves the lines below an
    /// edit only as it lays them out again, over this pass and the next (and an estimate may be
    /// corrected after), so the anchor is put back now and after each layout pass for a moment.
    func restore(_ anchor: ReadingAnchor?, afterReplacing range: NSRange, withLength length: Int) {
        guard var anchor, NSMaxRange(range) <= anchor.offset else { return }
        anchor.offset += length - range.length
        heldAnchor = HeldAnchor(anchor: anchor, until: CACurrentMediaTime() + 2, top: visibleTop)
        holdReadingAnchor()
    }

    /// Puts the held anchor line back where it was on screen (end of a layout pass).
    func holdReadingAnchor() {
        guard let held = heldAnchor else { return }
        guard CACurrentMediaTime() < held.until, abs(visibleTop - held.top) < 0.5,
              let tlm = textLayoutManager, let cm = tlm.textContentManager, held.anchor.offset < engine.storage.length,
              let location = cm.location(cm.documentRange.location, offsetBy: held.anchor.offset),
              let fragment = tlm.textLayoutFragment(for: location) else {
            heldAnchor = nil
            return
        }
        scrollTop(to: fragment.layoutFragmentFrame.minY + textOrigin.y - held.anchor.dy)
        heldAnchor?.top = visibleTop
    }

    // MARK: - Layout stays exact

    /// Lines were restyled. What is in the viewport is laid out again by the viewport's own
    /// layout; what is outside it would stay an estimate, so the idle layout takes it up again.
    func layoutInvalidated(_ range: Range<Int>) {
        #if os(iOS)
        linesMayHaveMoved = true
        #endif
        guard automaticFullLayout, !isLoading, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        if let viewport = tlm.textViewportLayoutController.viewportRange {
            let start = cm.offset(from: cm.documentRange.location, to: viewport.location)
            let end = cm.offset(from: cm.documentRange.location, to: viewport.endLocation)
            if range.lowerBound >= start, range.upperBound <= end { return }
        }
        fullLayout.repair(range, tlm)
    }

    // MARK: - Width

    /// A new width rewraps everything: lay it all out again.
    func widthDidChange() {
        #if os(iOS)
        linesMayHaveMoved = true
        #endif
        if automaticFullLayout, !isLoading, engine.storage.length > 0, fullLayout.isComplete {
            fullLayout.start(textLayoutManager)
        }
        // The `=` result moves with its line (or no longer fits).
        if mathGhost.shown != nil { updateMathGhost() }
    }

    /// The text column is `width` wide now: the engine sizes attachment blocks
    /// to it and the fragments draw them with the same numbers.
    func columnWidthDidChange(_ width: CGFloat) {
        guard width > 0 else { return }
        engine.containerWidth = width
    }

    // MARK: - Overlays: the title accessory, embeds and tables

    /// The overlays need placing: not here (inside TextKit's viewport layout, laying views
    /// out re-enters it), but as soon as it is over. On the Mac the layout pass that is
    /// running, or that the edit behind this has already asked for, moves the views that
    /// exist to their lines when it ends (`layout()`), so they move in the same frame as the
    /// lines. The full pass (views made, measured, updated) runs on the next turn, outside
    /// any layout, on both platforms.
    func setNeedsOverlayLayout() {
        guard !overlayLayoutPending else { return }
        overlayLayoutPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.overlayLayoutPending else { return }
            self.overlayLayoutPending = false
            self.layoutOverlays()
        }
    }

    /// The layout frame (container coordinates) of the line that starts at `location`.
    func fragmentFrame(at location: Int) -> CGRect? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let loc = cm.location(cm.documentRange.location, offsetBy: location) else { return nil }
        return tlm.textLayoutFragment(for: loc)?.layoutFragmentFrame
    }

    /// The view over the space after the title (the properties grid):
    /// just above the second line, where the title's paragraph spacing holds it.
    /// On a page that is only a title, the second line is the text's empty end,
    /// which has no fragment of its own: the grid hangs under the title's
    /// fragment instead (audit #21: it was left at the view's corner).
    func layoutTitleAccessory(_ accessory: PlatformView?) {
        guard let accessory else { return }
        let gap = engine.titleAccessoryHeight
        let lines = engine.document.lines
        accessory.isHidden = gap < 1 || lines.isEmpty
        guard !accessory.isHidden else { return }
        let top: CGFloat
        if lines.count >= 2, let f = fragmentFrame(at: lines[1].start) {
            top = f.minY
        } else if let tlm = textLayoutManager, let cm = tlm.textContentManager,
                  let loc = cm.location(cm.documentRange.location, offsetBy: lines[0].start),
                  let title = tlm.textLayoutFragment(for: loc) {
            // The title's fragment also holds the text's empty last line: the room is above that line.
            let end = title.textLineFragments.count > 1 ? title.textLineFragments.last : nil
            top = title.layoutFragmentFrame.maxY - (end.map { $0.characterRange.length == 0 ? $0.typographicBounds.height : 0 } ?? 0)
        } else {
            return
        }
        let spacing = EditorMetrics.titleSpacing(bodySize: engine.theme.bodySize)
        let origin = textOrigin
        let frame = CGRect(x: origin.x, y: origin.y + top - gap - spacing / 2, width: columnWidth, height: gap)
        if accessory.frame != frame { accessory.frame = frame }
    }

    /// The view over block `id` measured `height`: its block reserves that plus the
    /// padding, restyled when it changed.
    func embedMeasured(_ id: Int, height: CGFloat) {
        let h = height + 2 * EditorMetrics.embedPadding
        if abs((embedHeights[id] ?? 0) - h) > 0.5 {
            embedHeights[id] = h
            engine.invalidateEmbeds()
        }
    }

    /// Pairs the blocks of the page, in order, with the views that already show them: a view
    /// stays with its block's number (so a block added or removed above doesn't hand every
    /// view below to a different block); a block without a view of its own takes an unused one
    /// that `fits` it, or none (the caller makes one). Views left over are not returned.
    func pair<V: AnyObject>(_ ids: [Int?], with views: [(id: Int?, view: V)], fits: (Int, V) -> Bool) -> [V?] {
        var unused = views
        var out = [V?](repeating: nil, count: ids.count)
        for (n, id) in ids.enumerated() {
            guard let id, let k = unused.firstIndex(where: { $0.id == id && fits(n, $0.view) }) else { continue }
            out[n] = unused.remove(at: k).view
        }
        for n in ids.indices where out[n] == nil {
            // An earlier block's own view is never taken: only views whose block is gone or was never numbered.
            guard let k = unused.firstIndex(where: { v in !ids.contains(where: { $0 != nil && $0 == v.id }) && fits(n, v.view) }) else { continue }
            out[n] = unused.remove(at: k).view
        }
        return out
    }

    /// Where an embed's view goes: inside its block's reserved line, between
    /// the padding. The platform picks `x` and `width`.
    func embedFrame(_ block: EditorEngine.EmbedBlock, x: CGFloat, width: CGFloat) -> CGRect? {
        // As tall as the line it sits on, read from the line: never a second number.
        guard let f = fragmentFrame(at: block.range.lowerBound) else { return nil }
        let reserved = engine.reservedHeight(at: block.range.lowerBound) ?? EditorMetrics.embedDefaultHeight
        return CGRect(x: x, y: textOrigin.y + f.minY + EditorMetrics.embedPadding, width: width,
                      height: max(EditorMetrics.embedMinHeight, reserved - 2 * EditorMetrics.embedPadding))
    }

    /// A change made in a table's view (or the iPhone's table sheet): one
    /// undoable edit of the table's lines; the caret and scroll position stay.
    func replaceTable(at n: Int, with table: PipeTable) {
        let tables = engine.tables
        guard n < tables.count else { return }
        let r = tables[n].range
        replaceBlock(NSRange(location: r.lowerBound, length: r.count), with: table.markdown(), actionName: "Edit Table")
    }

    /// What deleting a block takes: its lines and the newline after them (or
    /// the one before, at the end of the page).
    func deletionRange(of r: Range<Int>) -> Range<Int> {
        r.upperBound < engine.storage.length ? r.lowerBound..<(r.upperBound + 1) : max(0, r.lowerBound - 1)..<r.upperBound
    }

    /// `selection` after `range` was replaced by `length` characters: a
    /// selection after it moves with the text, a caret inside it goes to the
    /// end of the new text.
    static func shiftedSelection(_ selection: NSRange, afterReplacing range: NSRange, withLength length: Int) -> NSRange {
        var sel = selection
        if sel.location >= NSMaxRange(range) {
            sel.location += length - range.length
        } else if sel.location > range.location {
            sel = NSRange(location: range.location + length, length: 0)
        }
        return sel
    }

    // MARK: - Geometry

    /// The bounding rect of `range` in view coordinates (a caret rect for an empty range).
    public func rect(for range: NSRange) -> CGRect? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: range.location),
              let end = cm.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        tlm.ensureLayout(for: textRange)
        var result: CGRect?
        tlm.enumerateTextSegments(in: textRange, type: range.length == 0 ? .selection : .standard, options: []) { _, frame, _, _ in
            result = result.map { $0.union(frame) } ?? frame
            return true
        }
        let origin = textOrigin
        return result.map { CGRect(x: $0.minX + origin.x, y: $0.minY + origin.y, width: max($0.width, 1), height: max($0.height, 1)) }
    }

    /// Before jumping to `range`: if the idle layout hasn't reached it yet,
    /// positions there are only estimates, so finish it now. True if it did.
    func finishLayout(before range: NSRange) -> Bool {
        guard NSMaxRange(range) > fullLayout.laidOutOffset else { return false }
        fullLayout.finishNow()
        return true
    }

    /// The attachment (image or file chip) under a point in view coordinates.
    func attachment(at point: CGPoint) -> String? {
        for run in engine.attachmentRuns {
            guard let (origin, drawing) = drawnOrigin(of: run) else { continue }
            let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            guard local.y >= 0, local.y <= drawing.height else { continue }
            if let src = engine.attachment(in: drawing, at: local) { return src }
        }
        return nil
    }

    // MARK: - Caret

    /// Whether selection changes go through the rules now: not while a page loads, text is
    /// being composed, or a key is being typed (the edit settles it after).
    var normalizesSelection: Bool { !isLoading && !composing && !hasComposition && !isTyping && !isOpeningSource }

    /// The selection to take when the platform asks for `proposed`: a caret never rests in
    /// source that isn't shown, and a range never covers part of a component.
    func normalizedSelection(_ proposed: NSRange, from old: NSRange, move: SelectionRules.Move) -> NSRange {
        let rules = engine.selectionRules
        var r = rules.normalize(proposed.location..<NSMaxRange(proposed), previous: old.location..<NSMaxRange(old),
                                move: move, openSource: engine.sourceOpen)
        // An arrow press into a closed span lands one character inside it: the marks that
        // appear push the text sideways, and the caret still has to move the way the arrow points.
        if move == .step, r.isEmpty, old.length == 0, let content = rules.enteredSpan(from: old.location, to: r.lowerBound) {
            let text = engine.storage.string as NSString
            let forward = r.lowerBound == content.lowerBound
            if forward, r.lowerBound < content.upperBound {
                let next = min(NSMaxRange(text.rangeOfComposedCharacterSequence(at: r.lowerBound)), content.upperBound)
                r = rules.normalize(next..<next, previous: r, move: .step)
            } else if !forward, r.lowerBound > content.lowerBound {
                let next = max(text.rangeOfComposedCharacterSequence(at: r.lowerBound - 1).location, content.lowerBound)
                r = rules.normalize(next..<next, previous: r, move: .step)
            }
        }
        engine.sourceOpen = r.isEmpty && (rules.leaf(at: r.lowerBound) != nil || rules.isOnClosingFence(r.lowerBound))
        // A selection in a folded section unfolds it.
        unfoldForSelection(r)
        // A link opened on purpose closes when the caret leaves it.
        if let open = engine.openSpan, !(r.isEmpty && r.lowerBound >= open.lowerBound && r.lowerBound <= open.upperBound) {
            engine.openSpan = nil
        }
        return NSRange(location: r.lowerBound, length: r.count)
    }

    /// After an edit. Typing that leaves the caret in a block's own source (the closing `$$`,
    /// the third `-` of a rule, a code block's closing fence) keeps it there as text; anything
    /// else settles by the rules.
    func settleSelectionAfterEdit(typed: Bool) {
        guard !isLoading, !composing, !hasComposition else { return }
        let sel = textSelection
        // An opened link follows its edits; typing that leaves the caret inside a link's
        // hidden source (its URL, a page link's id) opens that link.
        var plain = engine.selectionRules
        plain.openedSpan = nil
        let wasOpen = engine.openSpan
        if wasOpen != nil {
            engine.openSpan = sel.length == 0 ? plain.linkSpan(at: sel.location) : nil
        } else if typed, sel.length == 0, let span = plain.closedSpan(around: sel.location) {
            engine.openSpan = span
        }
        // The edit was styled with the span as it was before it.
        if engine.openSpan != wasOpen { flushStyles() }
        let rules = engine.selectionRules
        if typed, sel.length == 0, rules.leaf(at: sel.location) != nil || rules.isOnClosingFence(sel.location) {
            engine.sourceOpen = true
            return
        }
        let to = normalizedSelection(sel, from: sel, move: .other)
        if to != sel { textSelection = to }
    }

    // MARK: - Styling

    func flushStyles() {
        #if os(macOS)
        // Never style inside an editing transaction; didChangeText follows it.
        guard textStorage?.editedMask.isEmpty ?? true else { return }
        #else
        assertTextKit2()
        #endif
        let sel = textSelection
        // Markers reveal only while editing (live preview), never in a read-only glance.
        engine.flush(selection: isEditingText ? sel : nil)
        // For a range too: text typed (or composed) over it takes the style of where it starts.
        if !engine.isComposing() {
            let attributes = engine.typingAttributes(at: sel.location)
            typingAttributes = attributes
            if sel.length == 0 { matchEmptyCaret(attributes) }
        }
    }

    // MARK: - Completion

    func updateCompletion(textChanged: Bool) {
        // The `=` result follows every change too (it shows only while completion doesn't).
        defer { updateMathGhost() }
        guard let delegate = completionDelegate, !isLoading else { return }
        let sel = textSelection
        let trigger = sel.length == 0 && isEditingText ? engine.completionTrigger(caret: sel.location) : nil
        // Open only while typing; caret moves can only keep it open or close it.
        guard completionActive || (textChanged && trigger != nil) else { return }
        completionActive = trigger != nil
        delegate.textView(self, completionChanged: trigger)
    }

    public func closeCompletion() {
        guard completionActive else { return }
        completionActive = false
        completionDelegate?.textView(self, completionChanged: nil)
    }

    // MARK: - Commands

    var selectionRange: Range<Int> {
        let r = textSelection
        return r.location..<(r.location + r.length)
    }

    /// Runs an editing command on the text and selection. False when it doesn't apply here.
    @discardableResult
    func runCommand(_ make: (_ text: NSString, _ document: MarkdownDocument, _ selection: Range<Int>) -> TextEdit?) -> Bool {
        guard let edit = make(engine.storage.string as NSString, engine.document, selectionRange) else { return false }
        apply(edit)
        return true
    }

    /// Tab or Shift-Tab on list lines, as one named undo step. A press that changes nothing
    /// (the first item, the deepest level, the left edge) is used up without an undo step.
    /// False when no selected line is a list item.
    func indentLines(outdent: Bool) -> Bool {
        guard let edit = EditCommands.indent(text: engine.storage.string as NSString, document: engine.document,
                                             selection: selectionRange, outdent: outdent) else { return false }
        guard !edit.isNoOp else { return true }
        renumbersNextEdit = true
        apply(edit)
        renumbersNextEdit = false
        undoManager?.setActionName(outdent ? "Outdent" : "Indent")
        return true
    }

    /// Whether text typed at `offset` is code or LaTeX (a code block, a code span, a
    /// formula): autocorrection, capitalisation and spell checking stay out of it.
    func isCodeContext(at offset: Int) -> Bool {
        let context = TypingRules.context(text: engine.storage.string as NSString, document: engine.document, at: offset)
        return context == .code || context == .math
    }

    /// Backspace. False when the platform's own delete should run.
    func handleDeleteBackward() -> Bool {
        guard !hasComposition else { return false }
        if let unit = selectedUnit {
            deleteUnit(unit, forward: false)
            return true
        }
        // `[[|]]`, `$$|$$`: both halves.
        if let edit = TypingRules.deletePair(text: engine.storage.string as NSString, document: engine.document, selection: selectionRange) {
            apply(edit)
            return true
        }
        if deleteAtUnitEdge(forward: false) || deleteAtCodeEdge(forward: false) || deleteInline(forward: false) { return true }
        guard let edit = EditCommands.deleteBackward(text: engine.storage.string as NSString, document: engine.document,
                                                     selection: selectionRange) else { return false }
        if !edit.isNoOp { apply(edit) }
        return true
    }

    /// Bold, italic or code: markdown around the selection, not rich text.
    func wrapSelection(_ marker: String) {
        runCommand { EditCommands.wrap(text: $0, document: $1, selection: $2, marker: marker) }
    }

    /// Starts a page link (`[[`), which opens link completion.
    func startPageLink() {
        runCommand { text, _, selection in EditCommands.link(text: text, selection: selection) }
    }

    func toggleTaskLine() {
        runCommand { EditCommands.makeTask(text: $0, document: $1, selection: $2) }
    }

    /// Link to ‹Title›: the page the selected text names, and the edit that links it.
    var selectionPageLink: (title: String, edit: TextEdit)? {
        guard let named = callbacks.pageNamed, !hasComposition else { return nil }
        return EditCommands.linkSelection(text: engine.storage.string as NSString, document: engine.document,
                                          selection: selectionRange, named: named)
    }

    /// What a paste inserts: the owner's reading of it (`callbacks.transformPaste`), else the
    /// text itself, cleaned.
    func pastedText(_ s: String) -> String {
        let clean = Self.cleanPastedText(s)
        return callbacks.transformPaste?(clean) ?? clean
    }

    /// A web address pasted over selected words: what goes in first (the plain address), and
    /// the edit that then makes the words its link, as an undo step of its own. Nil for any
    /// other paste (the owner's reading of it comes first: a share link stays a page link).
    func linkPaste(_ s: String) -> (plain: String, link: TextEdit)? {
        let clean = Self.cleanPastedText(s)
        guard !hasComposition, callbacks.transformPaste?(clean) == nil, let url = SmartPaste.webURL(in: clean),
              let link = SmartPaste.linkOverSelection(url, text: engine.storage.string as NSString,
                                                      document: engine.document, selection: selectionRange) else { return nil }
        return (url, link)
    }

    /// The plain address goes in (`insert`, the platform's paste), then the words become its
    /// link as an undo step of its own: the first undo gives back the plain paste, the second
    /// the words, selected again.
    func pasteAsLink(_ plain: String, _ link: TextEdit, insert: (String) -> Void) {
        let words = textSelection
        // Registered first, so it runs last when the plain paste is undone.
        undoManager?.registerUndo(withTarget: self) { $0.textSelection = words }
        insert(plain)
        closeUndoStep()
        apply(link)
        undoManager?.setActionName("Paste as Link")
    }

    /// Plain text only, with line endings normalized and Unicode NFC
    /// (decomposed Hangul from some apps).
    static func cleanPastedText(_ s: String) -> String {
        PageText.nfc(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
    }

    /// Opens what a click or tap hit; a task is checked or unchecked, and the
    /// selection stays where it was. False when there was nothing to do.
    @discardableResult
    func open(_ target: EditorEngine.Target) -> Bool {
        if let opener = Self.checkOpener {
            opener(String(describing: target))
            return true
        }
        switch target {
        case .page(let id): callbacks.openPage?(id)
        case .heading(let id, let heading):
            if let openHeading = callbacks.openHeading { openHeading(id, heading) } else { callbacks.openPage?(id) }
        case .date(let iso): callbacks.openDate?(iso)
        case .attachment(let src): callbacks.openAttachment?(src)
        case .tag(let tag): callbacks.openTag?(tag)
        case .web(let link):
            guard let url = URL(string: link) else { return false }
            if callbacks.openURL?(url) == true { return true }
            #if os(macOS)
            // A `file://` link in a page (synced, or written by an agent) shows its file in
            // Finder: opening it could launch an app or run a script.
            if url.isFileURL { NSWorkspace.shared.activateFileViewerSelecting([url]) } else { NSWorkspace.shared.open(url) }
            #else
            UIApplication.shared.open(url)
            #endif
        case .fold(let line):
            toggleFold(line: line)
        case .task(let line):
            guard let edit = EditCommands.toggleTask(text: engine.storage.string as NSString, document: engine.document, line: line) else { return false }
            let keep = textSelection
            let wasChecked: Bool = if case .task(_, let checked) = engine.document.lines[line].style.block { checked } else { false }
            apply(edit)
            // Edit ▸ Undo names it (a repeating task moves to its next date: "Complete Task").
            undoManager?.setActionName(wasChecked ? "Uncheck Task" : edit.replacement == "x" ? "Check Task" : "Complete Task")
            textSelection = keep
        }
        return true
    }

    // MARK: - Attachments

    struct IncomingFile {
        var data: Data
        var mime: String
        var name: String?
    }

    /// A pasted image without a file: PNG when it has transparency, else JPEG (photos stay small).
    static func imageFile(hasAlpha: Bool, png: () -> Data?, jpeg: (_ quality: CGFloat) -> Data?) -> IncomingFile? {
        hasAlpha ? png().map { IncomingFile(data: $0, mime: "image/png") } : jpeg(0.88).map { IncomingFile(data: $0, mime: "image/jpeg") }
    }

    /// Stores the files as blobs, then inserts their lines at `caret` (one
    /// line each). False when there is nothing to store (then it's text).
    /// A page opened meanwhile (the Mac reuses one text view) doesn't get them.
    func storeAttachments(_ files: [IncomingFile], at caret: Int) -> Bool {
        guard let store = callbacks.storeAttachment, !files.isEmpty else { return false }
        let generation = engine.loadGeneration
        Task { @MainActor in
            var lines: [String] = []
            for file in files { if let md = await store(file.data, file.mime, file.name) { lines.append(md) } }
            guard !lines.isEmpty, engine.loadGeneration == generation else { return }
            apply(AttachmentInsert.edit(lines: lines, text: engine.storage.string as NSString, document: engine.document,
                                        caret: min(caret, engine.storage.length)))
            undoManager?.setActionName(lines.count == 1 ? "Insert Attachment" : "Insert Attachments")
        }
        return true
    }

    // MARK: - Marked text (IME)

    /// After the platform set marked text: styling resumes once nothing is
    /// marked, and completion follows the composing syllable (`[[도` while typing 도쿄).
    func markedTextDidChange() {
        if !hasComposition {
            composing = false
            flushStyles()
        }
        updateCompletion(textChanged: true)
    }

    /// After the platform committed or inserted text.
    func compositionDidEnd(force: Bool) {
        guard force || !hasComposition else { return }
        composing = false
        flushStyles()
        updateMathGhost()
    }

    // MARK: - Korean spelling

    /// Replaces a flagged word with a fix, if the text there is still that
    /// word; the caret goes after it.
    func applySpellingFix(_ range: NSRange, original: String, replacement: String) {
        guard NSMaxRange(range) <= engine.storage.length,
              (engine.storage.string as NSString).substring(with: range) == original else { return }
        let after = range.location + (replacement as NSString).length
        apply(TextEdit(range: range.location..<NSMaxRange(range), replacement: replacement, selection: after..<after))
    }
}
