#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import BitKit

/// A collection shown inside a page (`bit-view`, M4), made by the app.
@MainActor
public protocol EmbedView: AnyObject {
    var embedKey: String { get }
    /// The text's side margins: the view runs edge to edge (its sideways
    /// scrolling ignores the text padding) and lines its content up with the text.
    var sideMargins: (left: CGFloat, right: CGFloat) { get set }
    var onHeightChange: (() -> Void)? { get set }
    func fittingHeight(width: CGFloat) -> CGFloat
    /// Around a value field's resign in the view: the text view refuses the
    /// focus UIKit hands it then (as for tables, M4-1).
    var onFieldResigning: ((Bool) -> Void)? { get set }
    /// Asks the text view to scroll a rect (in the view's coordinates) into view.
    var onReveal: ((CGRect) -> Void)? { get set }
    /// Show another view: the block's `view=` is rewritten (one undo step, as on the Mac).
    var onChangeView: ((String) -> Void)? { get set }
    /// Remove the block from the page.
    var onRemove: (() -> Void)? { get set }
}

/// The iPhone editor: a stock `UITextView` on TextKit 2 with live preview.
/// What it shares with the Mac's is in `BitTextView+Shared.swift`.
///
/// UIKit has no TextKit 1 fallback notification, so the guard is an override of
/// `layoutManager` (accessing it is what triggers the fallback) plus a check that
/// `textLayoutManager` is still there after every edit.
public final class BitTextView: UITextView {

    let engine: EditorEngine
    public let fullLayout = FullLayoutScheduler()
    public var callbacks = BitTextViewCallbacks()
    var ownUndo: UndoManager?
    override public var undoManager: UndoManager? { ownUndo ?? super.undoManager }
    public weak var completionDelegate: BitTextViewCompletionDelegate?
    /// Lay out the whole document after load in idle chunks (M0-4). Benchmarks
    /// turn it off, and so do views that lay out their text themselves.
    public var automaticFullLayout = true

    var composing = false
    var completionActive = false
    var isLoading = false
    var isSnapping = false
    var overlayLayoutPending = false
    /// Measured heights of `bit-view` embeds (plus padding), by the block's number (`EditorEngine.blockID`).
    var embedHeights: [Int: CGFloat] = [:]
    private let proxy = DelegateProxy()
    private let tapHandler = TapHandler()
    private let pasteHandler = PasteHandler()
    private let linkMenuHandler = LinkMenuHandler()
    private let imageDrag = ImageDragHandler()
    private var isApplying = false
    /// Times UIKit changed a block's replacement and it was put back (`-BitShow blockundo` logs it; expected 0).
    @_spi(Checks) public private(set) var replacementFixups = 0
    /// What UIKit made of the last replacement it changed.
    @_spi(Checks) public private(set) var lastFixup: String?
    private var lastCaret = 0

    /// Number of TextKit 1 fallbacks seen (must stay 0).
    @_spi(Checks) public private(set) static var fallbackCount = 0

    public init(theme: EditorTheme = .iPhone) {
        let (container, engine) = Self.makeStack(theme: theme)
        self.engine = engine
        super.init(frame: .zero, textContainer: container)
        _ = KeyboardFrame.observer
        wireEngine()
        // The caret on an image's line shows its source and keeps the image, under it.
        engine.keepsRevealedBlocks = !Self.rendersAsBefore
        // Fragments keep what they drew across scroll steps (`FragmentSurfaces`); light and dark
        // change how they draw without making new fragments.
        FragmentSurfaces.install()
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance) { (_: BitTextView, _: UITraitCollection) in
            FragmentSurfaces.invalidate()
        }
        proxy.owner = self
        delegate = proxy
        tapHandler.install(on: self)
        pasteHandler.owner = self
        pasteDelegate = pasteHandler
        configure()
        installSpelling()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func configure() {
        configureNoAI()
        allowsEditingTextAttributes = false
        alwaysBounceVertical = true
        keyboardDismissMode = .interactive
        textContainerInset = UIEdgeInsets(top: 12, left: EditorMetrics.textMargin, bottom: 48, right: EditorMetrics.textMargin)
        backgroundColor = .systemBackground
    }

    /// PLAN §0.6: no AI in the editor.
    private func configureNoAI() {
        writingToolsBehavior = .none
        inlinePredictionType = .no
        grammarCheckingType = .no
        mathExpressionCompletionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
    }

    // MARK: - TextKit 1 fallback guard

    #if DEBUG
    override public var layoutManager: NSLayoutManager {
        BitTextView.fallbackCount += 1
        assertionFailure("layoutManager accessed: this drops the view to TextKit 1 for good.\n\(Thread.callStackSymbols.prefix(12).joined(separator: "\n"))")
        return super.layoutManager
    }
    #endif

    @_spi(Checks) public var isOnTextKit2: Bool { textLayoutManager != nil && BitTextView.fallbackCount == 0 }

    func assertTextKit2() {
        #if DEBUG
        assert(textLayoutManager != nil, "BitTextView fell back to TextKit 1")
        #endif
    }

    override public var bounds: CGRect {
        didSet { if oldValue.width != bounds.width { widthDidChange() } }
    }

    override public func layoutSubviews() {
        isInLayoutPass = true
        super.layoutSubviews()
        isInLayoutPass = false
        layoutPasses += 1
        let w = columnWidth
        if w > 0, abs(engine.containerWidth - w) > 0.5 { columnWidthDidChange(w) }
        // The views over the text go to their lines in the pass that moved the lines (as on
        // the Mac): frames only, nothing measured or restyled inside a layout pass. Only after
        // something that can move a line (an edit, a restyle, a new width): a scroll lays the
        // viewport out on every step and moves nothing against the text, so it doesn't pay for
        // this. And not while a page is opening: its views get their first frames in the full
        // pass, a turn after the first frame, so the first frame doesn't wait for them to lay
        // their rows out (12 ms on a page with two embeds).
        if linesMayHaveMoved, overlaysSettled, overlayLayoutPending, !Self.rendersAsBefore {
            linesMayHaveMoved = false
            placeOverlays()
        }
    }

    /// Set by what can move lines; the next layout pass places the views over the text.
    var linesMayHaveMoved = false
    /// Whether the full overlay pass has run since the text was loaded.
    private var overlaysSettled = false

    private var isInLayoutPass = false
    /// How often the view was laid out and how often its viewport was (checks).
    @_spi(Checks) public private(set) var layoutPasses = 0
    @_spi(Checks) public private(set) var viewportLayouts = 0
    /// Called at the end of every viewport layout, with whether it ran inside this view's own layout pass (checks).
    @_spi(Checks) public var onViewportLayout: ((Bool) -> Void)?

    // MARK: - Text

    /// Replaces the whole text (opening a page) and goes to the top. Clears undo.
    public func load(_ text: String) {
        isLoading = true
        overlaysSettled = false
        closeCompletion()
        engine.load(text)
        selectedRange = NSRange(location: 0, length: 0)
        lastCaret = 0
        undoManager?.removeAllActions()
        scrollToTop()
        isLoading = false
        scheduleSpelling(after: 0.6)
    }

    /// Full-height caret on an empty line (M2-30).
    override public func caretRect(for position: UITextPosition) -> CGRect {
        let r = super.caretRect(for: position)
        let offset = self.offset(from: beginningOfDocument, to: position)
        guard let h = engine.emptyLineCaretHeight(at: offset), h > r.height else { return r }
        return CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
    }

    /// "Go to top" (M0-14): `scrollRangeToVisible(0,0)` doesn't scroll back to
    /// the start on a TextKit 2 `UITextView` (27.3), so set the offset.
    public func scrollToTop(animated: Bool = false) {
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: animated)
    }

    /// Jumps land where the text really is: past the idle layout, positions are
    /// only estimates, so finish it first. Location 0 is "go to top" (M0-14:
    /// the stock call doesn't scroll back to the start on TextKit 2).
    override public func scrollRangeToVisible(_ range: NSRange) {
        if !isScrollEnabled {
            revealInEnclosingScroller(range)
            return
        }
        if range.location == 0 && range.length == 0 {
            scrollToTop()
            return
        }
        if finishLayout(before: range) {
            textLayoutManager?.textViewportLayoutController.layoutViewport()
            layoutIfNeeded()
            // UIKit's own path still works from the old content size this turn:
            // scroll to the range's real rect instead.
            if let r = textRange(range.location..<NSMaxRange(range)) {
                let rect = range.length == 0 ? caretRect(for: r.start) : firstRect(for: r)
                if !rect.isNull, !rect.isInfinite {
                    scrollRectToVisible(rect.insetBy(dx: 0, dy: -24), animated: false)
                    return
                }
            }
        }
        super.scrollRangeToVisible(range)
    }

    /// Find's match (`UITextSearching`): a text that doesn't scroll itself hands
    /// it to the list around it; otherwise UITextView's own.
    @objc(scrollRangeToVisible:inDocument:)
    public func scrollRangeToVisible(_ range: UITextRange, inDocument document: AnyHashable?) {
        let location = offset(from: beginningOfDocument, to: range.start)
        let nsRange = NSRange(location: location, length: offset(from: range.start, to: range.end))
        if !isScrollEnabled {
            revealInEnclosingScroller(nsRange)
            return
        }
        let selector = NSSelectorFromString("scrollRangeToVisible:inDocument:")
        guard let method = class_getInstanceMethod(UITextView.self, selector) else {
            scrollRangeToVisible(nsRange)
            return
        }
        typealias Super = @convention(c) (AnyObject, Selector, UITextRange, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Super.self)(self, selector, range, document.map { $0 as AnyObject })
    }

    /// A text that doesn't scroll itself (a collection page's text, a journal
    /// day) lives in a list: Find's match, or a command's caret, is brought into
    /// view by that list, above the keyboard and the bar on it (the find bar or
    /// the formatting bar), in the middle of what's left when it was out of view.
    private func revealInEnclosingScroller(_ range: NSRange) {
        var view = superview
        while let v = view, !(v is UIScrollView) { view = v.superview }
        guard let scroller = view as? UIScrollView, let r = textRange(range.location..<NSMaxRange(range)) else { return }
        let rect = range.length == 0 ? caretRect(for: r.start) : firstRect(for: r)
        guard !rect.isNull, !rect.isInfinite else { return }
        let target = convert(rect, to: scroller)
        let inset = scroller.adjustedContentInset
        let top = scroller.bounds.minY + inset.top
        var bottom = scroller.bounds.maxY - inset.bottom
        if let window = scroller.window, !KeyboardFrame.screen.isEmpty {
            let keyboard = window.convert(KeyboardFrame.screen, from: window.screen.coordinateSpace)
            if keyboard.minY < window.bounds.maxY - 1 {
                bottom = min(bottom, scroller.convert(CGPoint(x: 0, y: keyboard.minY), from: window).y - 64)
            }
        }
        guard bottom - top > rect.height else {
            scroller.scrollRectToVisible(target.insetBy(dx: 0, dy: -24), animated: false)
            return
        }
        guard target.minY < top || target.maxY > bottom else { return }
        let y = target.midY - (bottom - top) / 2 - inset.top
        let maxY = max(-inset.top, scroller.contentSize.height + inset.bottom - scroller.bounds.height)
        scroller.setContentOffset(CGPoint(x: scroller.contentOffset.x, y: min(max(y, -inset.top), maxY)), animated: false)
    }

    /// The keyboard's frame in screen coordinates, from UIKit's notification (a
    /// layout guide's frame isn't set until something lays it out).
    @MainActor enum KeyboardFrame {
        static var screen: CGRect = .zero
        static let observer: NSObjectProtocol = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { note in
            let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { screen = end }
        }
    }

    private func textRange(_ r: Range<Int>) -> UITextRange? {
        guard let start = position(from: beginningOfDocument, offset: r.lowerBound),
              let end = position(from: start, offset: r.count) else { return nil }
        return textRange(from: start, to: end)
    }

    /// Applies a command's edit through the undo-aware path.
    public func apply(_ edit: TextEdit) {
        guard !edit.isNoOp, let range = textRange(edit.range) else { return }
        isApplying = true
        replace(range, withText: edit.replacement)
        isApplying = false
        selectedRange = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
        textDidChange()
        scrollRangeToVisible(selectedRange)
    }

    /// Brings the text to `newText` (a change made elsewhere) with one minimal
    /// replacement, so the caret and scroll position stay put.
    public func applyExternalText(_ newText: String) {
        guard let (range, replacement) = text.minimalEdit(to: newText), let r = textRange(range) else { return }
        let sel = Self.shiftedSelection(selectedRange, afterReplacing: NSRange(location: range.lowerBound, length: range.count),
                                        withLength: (replacement as NSString).length)
        let offset = contentOffset
        isApplying = true
        replace(r, withText: replacement)
        isApplying = false
        selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: 0)
        setContentOffset(offset, animated: false)
        textDidChange()
    }

    fileprivate func textDidChange() {
        linesMayHaveMoved = true
        if !isResizingImage { deselectImage() }
        flushStyles()
        if !isLoading { callbacks.textChanged?() }
        updateCompletion(textChanged: true)
        scheduleSpelling()
    }

    fileprivate func selectionDidChange() {
        if tapHandler.lastTouchWasTap() { deselectImage() }
        defer { lastCaret = selectedRange.location }
        let before = lastCaret
        snapCaret(from: before)
        snapOutOfTable(from: before)
        if tapHandler.lastTouchWasTap() { adjustTappedCaret() }
        flushStyles()
        updateCompletion(textChanged: false)
        showSpellingMenuIfTapped()
    }

    // MARK: - Overlays (title accessory, embeds, tables)

    /// UIKit marks a fragment's view for display every time it configures it, on every scroll
    /// step; `FragmentSurfaces` drops the mark when the view already holds that fragment's drawing.
    override public func textViewportLayoutController(_ controller: NSTextViewportLayoutController,
                                                      configureRenderingSurfaceFor textLayoutFragment: NSTextLayoutFragment) {
        super.textViewportLayoutController(controller, configureRenderingSurfaceFor: textLayoutFragment)
        FragmentSurfaces.didConfigure(textLayoutFragment, in: self)
    }

    override public func tintColorDidChange() {
        super.tintColorDidChange()
        FragmentSurfaces.invalidate()
    }

    /// Asking the text view itself to draw again still draws every fragment.
    override public func setNeedsDisplay() {
        FragmentSurfaces.invalidate()
        super.setNeedsDisplay()
    }

    override public func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        viewportLayouts += 1
        onViewportLayout?(isInLayoutPass)
        redrawStaleFragments()
        setNeedsOverlayLayout()
    }

    /// A view laid over the space after the title (the properties grid, M4).
    /// Set `titleAccessoryHeight` to its height to make the room.
    public var titleAccessory: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleAccessory { addSubview(titleAccessory) }
            setNeedsOverlayLayout()
        }
    }

    func layoutOverlays() {
        linesMayHaveMoved = false
        overlaysSettled = true
        layoutImageSelection()
        layoutTitleAccessory(titleAccessory)
        layoutEmbeds()
        layoutTables()
    }

    /// Moves the views that exist to their lines, as the lines are now. No view is made,
    /// measured or updated here (it runs inside a layout pass); a view whose block isn't the
    /// one it was paired with is left for the full pass.
    private func placeOverlays() {
        layoutImageSelection()
        layoutTitleAccessory(titleAccessory)
        placeEmbeds()
        placeTables()
    }

    // MARK: - Tables (D8)

    private var tableGrids: [BitTableGrid] = []
    private var tableGridIDs: [Int?] = []
    /// Set while a table cell field resigns (see `BitTableGrid.onFieldResigning`, M4-1).
    private var refusesFocus = false

    override public func becomeFirstResponder() -> Bool {
        refusesFocus ? false : super.becomeFirstResponder()
    }

    /// A grid over each table's reserved line. A grid stays with its table (by the block's
    /// number): a table added above one being edited doesn't hand its grid another table.
    private func layoutTables() {
        let tables = engine.tables
        guard textLayoutManager != nil else { return }
        let ids = tables.map { engine.blockID(at: $0.range.lowerBound) }
        let kept = pair(ids, with: zip(tableGridIDs, tableGrids).map { (id: $0, view: $1) }) { _, _ in true }
        var grids: [BitTableGrid] = []
        for (n, block) in tables.enumerated() {
            if let grid = kept[n] {
                grid.update(table: block.table, theme: engine.theme)
                grids.append(grid)
            } else {
                let grid = BitTableGrid(table: block.table, theme: engine.theme)
                addSubview(grid)
                grids.append(grid)
            }
        }
        for old in tableGrids where !grids.contains(where: { $0 === old }) { old.removeFromSuperview() }
        tableGrids = grids
        tableGridIDs = ids
        for grid in grids {
            grid.onChange = { [weak self, weak grid] t in
                guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                self.replaceTable(at: n, with: t)
            }
            grid.onDelete = { [weak self, weak grid] in
                guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                self.deleteTable(at: n)
            }
            grid.onFieldResigning = { [weak self] on in self?.refusesFocus = on }
            grid.onReveal = { [weak self, weak grid] rect in
                guard let self, let grid else { return }
                self.scrollRectToVisible(grid.convert(rect, to: self), animated: true)
            }
            grid.onEdit = { [weak self, weak grid] in
                guard let self, let grid else { return }
                // The grid's table, not `block.table`: a cell edit may have just landed.
                self.callbacks.editTable?(grid.table) { [weak self, weak grid] t in
                    guard let self, let grid, let n = self.tableGrids.firstIndex(where: { $0 === grid }) else { return }
                    self.replaceTable(at: n, with: t)
                }
            }
            grid.margins = (textContainerInset.left, textContainerInset.right)
        }
        placeTables()
    }

    private func placeTables() {
        let tables = engine.tables
        guard !tables.isEmpty, textLayoutManager != nil, tableGrids.count == tables.count else { return }
        for (n, block) in tables.enumerated() where tableGridIDs[n] != nil && tableGridIDs[n] == engine.blockID(at: block.range.lowerBound) {
            // As tall as the line it sits on, read from the line.
            guard let f = fragmentFrame(at: block.range.lowerBound) else { continue }
            let height = engine.reservedHeight(at: block.range.lowerBound) ?? engine.theme.tableHeight(rows: block.table.rows.count)
            let frame = CGRect(x: 0, y: textContainerInset.top + f.minY, width: bounds.width, height: height)
            if tableGrids[n].frame != frame { tableGrids[n].frame = frame }
        }
    }

    private func deleteTable(at n: Int) {
        let tables = engine.tables
        guard n < tables.count else { return }
        let r = deletionRange(of: tables[n].range)
        replaceBlock(NSRange(location: r.lowerBound, length: r.count), with: "", actionName: "Delete Table")
    }

    /// Taps and presses on a table belong to the table; scrolling still passes
    /// through, except a sideways drag on a table or embed that can scroll
    /// sideways: that one is the scroller's alone (`SidewaysScrollView`).
    override public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer, let handle = imageHandle.superview == nil ? nil : imageHandle,
           handle.frame.contains(g.location(in: self)) {
            return false
        }
        if g === panGestureRecognizer, let inner = sidewaysScroller(at: panGestureRecognizer.location(in: self)),
           inner.canScrollSideways, SidewaysScrollView.isSideways(panGestureRecognizer.velocity(in: self)) {
            return false
        }
        if g.view === self, !(g is UIPanGestureRecognizer),
           tableGrids.contains(where: { !$0.isHidden && $0.frame.contains(g.location(in: self)) })
            || embedViews.contains(where: { $0.frame.contains(g.location(in: self)) }) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// The sideways scroller under a point (in this view), if any.
    private func sidewaysScroller(at p: CGPoint) -> SidewaysScrollView? {
        var v = hitTest(p, with: nil)
        while let x = v, x !== self {
            if let s = x as? SidewaysScrollView { return s }
            v = x.superview
        }
        return nil
    }

    // MARK: - Collection views in the text (M4)

    /// Made by the app (it owns the data): a compact view of a collection for a
    /// `bit-view` block, and its height at a width.
    public var makeEmbed: ((_ collectionId: String, _ view: String?) -> UIView & EmbedView)?
    private var embedViews: [UIView & EmbedView] = []
    private var embedViewIDs: [Int?] = []
    private var isSyncingEmbeds = false

    /// A view for every `bit-view` block, each measured at the column's width as it is now. A
    /// view stays with its block (by the block's number) while the block shows the same view.
    /// Runs right after a restyle (a block that changed its view reserves the new view's
    /// height before the next frame) and before the views are placed. It sets no frames.
    func syncEmbeds() {
        guard !isSyncingEmbeds else { return }
        isSyncingEmbeds = true
        defer { isSyncingEmbeds = false }
        let blocks = engine.embeds
        guard let make = makeEmbed, textLayoutManager != nil else { return }
        let ids = blocks.map { engine.blockID(at: $0.range.lowerBound) }
        let existing: [(id: Int?, view: UIView & EmbedView)] = zip(embedViewIDs, embedViews).map { (id: $0, view: $1) }
        var unused = existing
        var views: [UIView & EmbedView] = []
        for (n, block) in blocks.enumerated() {
            // Its own view (same number, still the same collection and view), else one nobody's number claims.
            let k = unused.firstIndex { $0.id != nil && $0.id == ids[n] && $0.view.embedKey == block.key }
                ?? unused.firstIndex { v in v.view.embedKey == block.key && !ids.contains(where: { $0 != nil && $0 == v.id }) }
            if let k { views.append(unused.remove(at: k).view) } else {
                let v = make(block.collectionId, block.view)
                addSubview(v)
                views.append(v)
            }
        }
        for old in embedViews where !views.contains(where: { $0 === old }) { old.removeFromSuperview() }
        embedViews = views
        embedViewIDs = ids
        embedHeights = embedHeights.filter { ids.contains($0.key) }
        for v in views {
            // The block and the width are found when it measures: after a rotation or an edit above, the old ones are wrong.
            v.onHeightChange = { [weak self, weak v] in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }), n < self.embedViewIDs.count,
                      let id = self.embedViewIDs[n] else { return }
                self.embedMeasured(id, height: v.fittingHeight(width: self.columnWidth))
            }
            v.onFieldResigning = { [weak self] on in self?.refusesFocus = on }
            v.onChangeView = { [weak self, weak v] view in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }) else { return }
                self.rewriteEmbed(at: n, view: view)
            }
            v.onRemove = { [weak self, weak v] in
                guard let self, let v, let n = self.embedViews.firstIndex(where: { $0 === v }) else { return }
                self.removeEmbed(at: n)
            }
            v.onReveal = { [weak self, weak v] rect in
                guard let self, let v else { return }
                self.scrollRectToVisible(v.convert(rect, to: self), animated: true)
            }
            // The text's margins first: a list measures its rows inside them.
            v.sideMargins = (textContainerInset.left, textContainerInset.right)
            v.onHeightChange?()
        }
    }

    private func layoutEmbeds() {
        syncEmbeds()
        placeEmbeds()
    }

    private func placeEmbeds() {
        let blocks = engine.embeds
        guard !blocks.isEmpty, textLayoutManager != nil, embedViews.count == blocks.count else { return }
        for (n, block) in blocks.enumerated() where embedViewIDs[n] != nil && embedViewIDs[n] == engine.blockID(at: block.range.lowerBound) {
            // Edge to edge; the view lines its content up with the text itself.
            guard let frame = embedFrame(block, x: 0, width: bounds.width) else { continue }
            if embedViews[n].frame != frame { embedViews[n].frame = frame }
        }
    }

    private func rewriteEmbed(at n: Int, view: String) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        let r = blocks[n].range
        replaceBlock(NSRange(location: r.lowerBound, length: r.count),
                     with: CollectionEmbed.markdown(collection: blocks[n].collectionId, view: view), actionName: "Change View")
    }

    private func removeEmbed(at n: Int) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        let r = deletionRange(of: blocks[n].range)
        replaceBlock(NSRange(location: r.lowerBound, length: r.count), with: "", actionName: "Remove Collection View")
    }

    /// A block's text replaced as one undoable step (a table cell, Delete
    /// Table, Change View, Remove Collection View, an image's move or width),
    /// through UIKit's `replace(_:withText:)`: an edit of the storage behind
    /// UIKit's back made it drop every earlier step of its text undo (M8-9),
    /// so typing before a table edit couldn't be undone. UIKit's `replace`
    /// turns a table's `---` into em dashes while the text isn't first
    /// responder (the table sheet has the focus), smart dashes off or not
    /// (M3-10; still so on iOS 27.3): what it wrote is put back as given
    /// within the same undo step. The caret and scroll position stay.
    func replaceBlock(_ range: NSRange, with replacement: String, actionName: String?) {
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length, ns.substring(with: range) != replacement,
              let r = textRange(range.location..<NSMaxRange(range)) else { return }
        let length = (replacement as NSString).length
        let sel = Self.shiftedSelection(selectedRange, afterReplacing: range, withLength: length)
        let offset = contentOffset
        undoManager?.beginUndoGrouping()
        isApplying = true
        replace(r, withText: replacement)
        let landed = NSRange(location: range.location, length: (text as NSString).length - ns.length + range.length)
        if landed.length >= 0, NSMaxRange(landed) <= (text as NSString).length,
           (text as NSString).substring(with: landed) != replacement, let back = textRange(landed.location..<NSMaxRange(landed)) {
            replacementFixups += 1
            lastFixup = (text as NSString).substring(with: landed)
            replace(back, withText: replacement)
            // Still not what we meant: the storage itself, as before M8 (correct text over undo history).
            let now = NSRange(location: range.location, length: (text as NSString).length - ns.length + range.length)
            if NSMaxRange(now) <= (text as NSString).length, (text as NSString).substring(with: now) != replacement {
                engine.storage.replaceCharacters(in: now, with: replacement)
            }
        }
        isApplying = false
        undoManager?.endUndoGrouping()
        if let actionName { undoManager?.setActionName(actionName) }
        selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: min(sel.length, max(0, (text as NSString).length - sel.location)))
        setContentOffset(offset, animated: false)
        textDidChange()
    }

    /// `-BitShow blockundo`: the first table's first body cell set to `text`, as the table sheet does (M8-9).
    @_spi(Checks) public func checkEditTableCell(_ text: String) -> Bool {
        guard var t = engine.tables.first?.table, !t.rows.isEmpty, !t.rows[0].isEmpty else { return false }
        t.rows[0][0] = text
        replaceTable(at: 0, with: t)
        return true
    }

    // MARK: - Korean spelling marks (M3-1)

    /// UIKit can't take extra results into its own checker, so bit's Korean
    /// checks are its own marks: checked when typing pauses, only for lines
    /// that changed, drawn as the system's red dotted underline. A tap on one
    /// opens its fixes, Ignore and Learn Spelling.
    let spelling = SpellingMarks()
    private var spellingTimer: Timer?
    /// Words ignored with Ignore (for as long as the app runs).
    private static var ignored = Set<String>()
    private lazy var spellingMenu = UIEditMenuInteraction(delegate: spellingMenuDelegate)
    private let spellingMenuDelegate = SpellingMenuDelegate()
    private var menuIssue: (range: NSRange, issue: KoreanCheck.Issue)?

    private func installSpelling() {
        spelling.accepted = { word in BitTextView.ignored.contains(word) || UITextChecker.hasLearnedWord(word) }
        engine.styler.spelling = spelling
        spellingMenuDelegate.owner = self
        addInteraction(spellingMenu)
    }

    private func scheduleSpelling(after delay: TimeInterval = 1.0) {
        spellingTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.runSpelling() }
        }
        RunLoop.main.add(timer, forMode: .default)
        spellingTimer = timer
    }

    private func runSpelling() {
        guard markedTextRange == nil, !engine.isComposing() else { return scheduleSpelling() }
        guard let lines = spelling.takeDirtyLines(of: engine.document, length: engine.storage.length, maxLines: 150) else { return }
        engine.restyleLines(spelling.check(engine, lines: lines))
        if spelling.dirty != nil { scheduleSpelling(after: 0.05) }   // a long page: the rest in small passes
    }

    private func showSpellingMenuIfTapped() {
        let sel = selectedRange
        guard sel.length == 0, !isLoading, !isApplying, markedTextRange == nil, tapHandler.lastTouchWasTap(),
              !engine.document.lines.isEmpty else { return }
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: sel.location)]
        let text = (engine.storage.string as NSString).substring(with: NSRange(location: line.start, length: line.length))
        let rel = sel.location - line.start
        guard let issue = spelling.issues(forLine: text)?.first(where: { $0.range.lowerBound <= rel && rel <= $0.range.upperBound }),
              let rect = rect(for: NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count)) else { return }
        menuIssue = (NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count), issue)
        spellingMenuDelegate.targetRect = rect
        spellingMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "bit-spelling", sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
    }

    fileprivate func spellingMenuElements() -> [UIMenuElement] {
        guard let (range, issue) = menuIssue else { return [] }
        var items: [UIMenuElement] = issue.replacements.map { fix in
            UIAction(title: fix) { [weak self] _ in self?.applySpellingFix(range, original: issue.text, replacement: fix) }
        }
        items.append(UIAction(title: "Ignore") { [weak self] _ in
            BitTextView.ignored.insert(issue.text)
            self?.refreshSpelling(issue.text)
        })
        items.append(UIAction(title: "Learn Spelling") { [weak self] _ in
            UITextChecker.learnWord(issue.text)
            self?.refreshSpelling(issue.text)
        })
        return items
    }

    /// Marks show only while editing, like the system's. Redraws the visible part only.
    fileprivate func setSpellingVisible(_ on: Bool) {
        guard engine.layoutDelegate.showsSpelling != on else { return }
        engine.layoutDelegate.showsSpelling = on
        FragmentSurfaces.invalidate()
        guard let tlm = textLayoutManager, let viewport = tlm.textViewportLayoutController.viewportRange else { return }
        tlm.invalidateLayout(for: viewport)
        tlm.textViewportLayoutController.layoutViewport()
    }

    private func refreshSpelling(_ word: String) {
        spelling.invalidate(word)
        let doc = engine.document
        guard !doc.lines.isEmpty else { return }
        let text = engine.storage.string as NSString
        let affected = doc.lines.indices.filter { text.substring(with: NSRange(location: doc.lines[$0].start, length: doc.lines[$0].length)).contains(word) }
        engine.restyleLines(affected)
    }

    private final class SpellingMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
        weak var owner: BitTextView?
        var targetRect: CGRect = .zero
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            UIMenu(children: owner?.spellingMenuElements() ?? [])
        }
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
            targetRect
        }
    }

    // MARK: - Commands (PLAN §16.2)

    /// Return: accept a completion, or continue a list.
    fileprivate func shouldChange(in range: NSRange, replacement: String) -> Bool {
        guard !isApplying, markedTextRange == nil, replacement == "\n" else { return true }
        if completionActive, let delegate = completionDelegate, delegate.textView(self, completionCommand: .accept) {
            return false
        }
        let sel = range.location..<(range.location + range.length)
        return !runCommand { text, document, _ in EditCommands.newline(text: text, document: document, selection: sel) }
    }

    override public func deleteBackward() {
        if !handleDeleteBackward() { super.deleteBackward() }
    }

    public func indent(outdent: Bool) {
        if runCommand({ EditCommands.indent(text: $0, document: $1, selection: $2, outdent: outdent) }) {
            undoManager?.setActionName(outdent ? "Outdent" : "Indent")
        } else if !outdent {
            insertText("\t")
        }
    }

    /// ⌘B (also Edit menu ▸ Bold): markdown, not rich text.
    override public func toggleBoldface(_ sender: Any?) { named("Bold") { wrapSelection("**") } }

    override public func toggleItalics(_ sender: Any?) { named("Italic") { wrapSelection("*") } }

    override public func toggleUnderline(_ sender: Any?) {}

    /// ⌘K and the bar's `[[` button.
    @objc public func insertPageLink() { named("Link") { startPageLink() } }

    /// The bar's task button and ⇧⌘L.
    @objc public func formatTask() { named("Task") { toggleTaskLine() } }

    /// The keyboard bar's `#` (none → H2 → H3 → none).
    @objc public func formatHeading() {
        named("Heading") { runCommand { EditCommands.cycleHeading(text: $0, document: $1, selection: $2) } }
    }

    /// Code (the edit menu's Format ▸ Code).
    @objc public func formatCode() { named("Code") { wrapSelection("`") } }

    /// Tasks ▸ New Task: the caret at the end on a new `- [ ] ` line (one
    /// undo step, "Undo New Task"); a blank last line takes it in place.
    public func startTaskAtEnd() {
        focusText()
        named("New Task") { apply(EditCommands.taskAtEnd(text: engine.storage.string as NSString)) }
    }

    /// Runs an edit and names its undo step ("Undo Bold"), as the Mac's Edit menu does.
    public func named(_ actionName: String, _ edit: () -> Void) {
        edit()
        undoManager?.setActionName(actionName)
    }

    // MARK: - Undo shows what it changed

    private var undoObservers: [NSObjectProtocol] = []

    /// After Undo or Redo in this text (shake, three fingers, ⌘Z), the
    /// changed place scrolls into view (the HIG's "show what changed"):
    /// UIKit restores the selection but not always the scroll position.
    override public func didMoveToWindow() {
        super.didMoveToWindow()
        undoObservers.forEach { NotificationCenter.default.removeObserver($0) }
        undoObservers = []
        guard window != nil else { return }
        installTouchInteractions()
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            undoObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let manager = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let own = self.undoManager, manager == ObjectIdentifier(own), self.isFirstResponder else { return }
                    DispatchQueue.main.async { self.scrollRangeToVisible(self.selectedRange) }
                }
            })
        }
    }

    /// Format shortcuts, the same keys as the Mac's Format menu; their titles
    /// show in the hold-⌘ panel (iPad) and in a menu bar later.
    override public var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(title: "Bold", action: #selector(toggleBoldface(_:)), input: "b", modifierFlags: .command),
            UIKeyCommand(title: "Italic", action: #selector(toggleItalics(_:)), input: "i", modifierFlags: .command),
            UIKeyCommand(title: "Link to Page", action: #selector(insertPageLink), input: "k", modifierFlags: .command),
            UIKeyCommand(title: "Task", action: #selector(formatTask), input: "l", modifierFlags: [.command, .shift]),
        ]
        for c in commands { c.discoverabilityTitle = c.title }
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(keyTab))
        tab.wantsPriorityOverSystemBehavior = true
        let backtab = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(keyBacktab))
        backtab.wantsPriorityOverSystemBehavior = true
        commands += [tab, backtab]
        if completionActive {
            for (input, action) in [(UIKeyCommand.inputUpArrow, #selector(keyUp)), (UIKeyCommand.inputDownArrow, #selector(keyDown)),
                                    (UIKeyCommand.inputEscape, #selector(keyEscape))] {
                let c = UIKeyCommand(input: input, modifierFlags: [], action: action)
                c.wantsPriorityOverSystemBehavior = true
                commands.append(c)
            }
        }
        // Forward delete (Fn-Delete on a hardware keyboard) right before a table
        // would pull the table's first line up into this one: it does nothing there.
        if forwardDeleteWouldMergeTable {
            let c = UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(keyForwardDeleteAtTable))
            c.wantsPriorityOverSystemBehavior = true
            commands.append(c)
        }
        return commands
    }

    @objc private func keyTab() {
        if completionActive, completionDelegate?.textView(self, completionCommand: .accept) == true { return }
        indent(outdent: false)
    }
    @objc private func keyBacktab() { indent(outdent: true) }
    @objc private func keyUp() { _ = completionDelegate?.textView(self, completionCommand: .up) }
    @objc private func keyDown() { _ = completionDelegate?.textView(self, completionCommand: .down) }
    @objc private func keyEscape() { _ = completionDelegate?.textView(self, completionCommand: .cancel) }
    @objc private func keyForwardDeleteAtTable() {}

    override public func paste(_ sender: Any?) {
        // `.md` files: through the paste delegate, which makes them pages (M6-7).
        if callbacks.importMarkdownFiles != nil, UIPasteboard.general.itemProviders.contains(where: PasteHandler.isMarkdownFile) {
            return super.paste(sender)
        }
        if insertPastedAttachments() { return }
        guard let s = UIPasteboard.general.string else { return super.paste(sender) }
        insertText(Self.cleanPastedText(s))
    }

    // MARK: - Attachments (M3)

    /// Images (and PDFs) on the pasteboard: stored as blobs, one line each.
    private func insertPastedAttachments() -> Bool {
        let pb = UIPasteboard.general
        guard callbacks.storeAttachment != nil, !pb.hasStrings || pb.hasImages else { return false }
        var files: [IncomingFile] = []
        if let pdf = pb.data(forPasteboardType: UTType.pdf.identifier) { files.append(IncomingFile(data: pdf, mime: "application/pdf")) }
        for image in pb.images ?? [] {
            let alpha = image.cgImage.map { [.first, .last, .premultipliedFirst, .premultipliedLast].contains($0.alphaInfo) } ?? false
            if let file = Self.imageFile(hasAlpha: alpha, png: { image.pngData() }, jpeg: { image.jpegData(compressionQuality: $0) }) {
                files.append(file)
            }
        }
        return storeAttachments(files, at: selectedRange.location)
    }

    // MARK: - Taps on links, dates, checkboxes and attachments

    fileprivate func tapTarget(at point: CGPoint) -> EditorEngine.Target? {
        if let src = attachment(at: point) { return .attachment(src) }
        guard !engine.document.lines.isEmpty, let pos = closestPosition(to: point) else { return nil }
        let offset = self.offset(from: beginningOfDocument, to: pos)
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: offset)]
        // Checkbox: the drawn box sits over the hidden `- [ ] ` slot.
        if case .task = line.style.block,
           let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }),
           let r = textRange((line.start + marker.range.lowerBound)..<(line.start + marker.range.upperBound)) {
            if EditorMetrics.taskTapRect(slot: firstRect(for: r), size: engine.theme.bodySize).contains(point), engine.storage.length > line.start + marker.range.lowerBound,
               engine.storage.attribute(.bitDecoration, at: line.start + marker.range.lowerBound, effectiveRange: nil) != nil {
                return .task(line: doc.lineIndex(containing: offset))
            }
        }
        // A link, a date or a tag: anywhere on its text, the full height of its lines. Not one
        // whose source shows (the caret is on it): a tap in it moves the caret, to edit it.
        // (A checkbox counts where it's drawn, above, not by its characters.)
        guard let hit = linkHit(at: point, insertion: offset), !(isFirstResponder && showsSource(hit)) else { return nil }
        return hit.target
    }

    /// What a tap at `point` would open (checks).
    @_spi(Checks) public func checkTapTarget(at point: CGPoint) -> String? {
        tapTarget(at: point).map { String(describing: $0) }
    }

    /// The first link of the page whose text has `needle`: the rects of its lines, and the end of its text (checks).
    @_spi(Checks) public func checkLinkRects(containing needle: String) -> (rects: [CGRect], end: Int) {
        let string = engine.storage.string as NSString
        let found = string.range(of: needle)
        guard found.location != NSNotFound else { return ([], 0) }
        let paragraph = string.paragraphRange(for: found)
        var range = NSRange()
        for key in [NSAttributedString.Key.bitLink, .bitURL] where engine.storage.attribute(key, at: found.location, longestEffectiveRange: &range, in: paragraph) != nil {
            return (lineRects(for: range), NSMaxRange(found))
        }
        return ([], 0)
    }

    /// The titles of the long-press menu at `point` (checks): nil when no menu would show.
    @_spi(Checks) public func checkLinkMenuTitles(at point: CGPoint) -> [String]? {
        linkMenuHandler.owner = self
        return linkMenuHandler.actions(at: point)?.map(\.title)
    }

    fileprivate func handleTap(_ target: EditorEngine.Target, at point: CGPoint) {
        // An image (M7-3): the first tap selects it, a tap on the selected one opens it.
        if case .attachment(let src) = target, let hit = imageHit(at: point), hit.source == src, selectedImage?.line != hit.line {
            return selectImage(hit)
        }
        deselectImage()
        let wasEditing = isFirstResponder
        guard open(target), case .task = target else { return }
        undoManager?.setActionName("Toggle Task")
        if !wasEditing { flushStyles() }
        Self.taskHaptic.impactOccurred()
        Self.taskHaptic.prepare()
    }

    /// One prepared generator for the checkbox tap.
    private static let taskHaptic = UIImpactFeedbackGenerator(style: .light)

    // MARK: - Selected image: width and caption (M7-3)

    /// The image a tap selected: an outline, a corner handle that resizes a
    /// single image (snapping to 25 / 50 / 75 / 100 % of the column and its own
    /// width, a light tap on each snap), and its edit menu (Open, Add Caption,
    /// Reset Size). A tap on it again opens it; a tap elsewhere or an edit lets go.
    private(set) var selectedImage: ImageHit?
    private let imageOutline = UIView()
    private let imageHandle = UIView()
    private var isResizingImage = false
    private var resizeStart: CGRect = .zero
    private var resizeWidth: CGFloat = 0
    private static let snapHaptic = UIImpactFeedbackGenerator(style: .light)
    private lazy var imageMenu = UIEditMenuInteraction(delegate: imageMenuDelegate)
    private let imageMenuDelegate = ImageMenuDelegate()

    private func selectImage(_ hit: ImageHit) {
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

    private func deselectImage() {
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
    private func layoutImageSelection() {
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
            Self.snapHaptic.prepare()
        case .changed:
            let raw = resizeStart.width + g.translation(in: self).x
            let w = ImageWidth.snap(raw, column: hit.columnWidth, original: hit.naturalWidth)
            if w != resizeWidth, ImageWidth.snaps(column: hit.columnWidth, original: hit.naturalWidth).contains(w) {
                Self.snapHaptic.impactOccurred()
                Self.snapHaptic.prepare()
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
        return items
    }

    private final class ImageMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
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

    // MARK: - Link previews (M7-2)

    private var installedTouchInteractions = false

    /// The link menu (M7-2) and the image drag (M7-4), once the view is on
    /// screen and after the first frame: making them isn't part of opening a page.
    private func installTouchInteractions() {
        guard !installedTouchInteractions else { return }
        installedTouchInteractions = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            linkMenuHandler.owner = self
            addInteraction(UIContextMenuInteraction(delegate: linkMenuHandler))
            imageDrag.install(on: self)
        }
    }

    /// Touch and hold a page link: the app's menu for it (a preview of the
    /// page, at the heading for a heading link; Open, Copy Link), ending in the
    /// `edit` action it is handed (Edit Link). Committing the preview opens the
    /// link as a tap does.
    public var linkMenu: ((_ pageId: String, _ heading: String?, _ edit: UIAction) -> UIContextMenuConfiguration?)?

    /// The lines a link's text covers, for the menu's lifted preview.
    fileprivate func linkPreview(_ range: NSRange) -> UITargetedPreview? {
        guard let r = textRange(range.location..<NSMaxRange(range)) else { return nil }
        let rects = selectionRects(for: r).map(\.rect).filter { $0.width > 1 && !$0.isNull }
        guard !rects.isEmpty else { return nil }
        let params = UIPreviewParameters(textLineRects: rects.map { NSValue(cgRect: $0.insetBy(dx: -3, dy: -1)) })
        params.backgroundColor = backgroundColor
        return UITargetedPreview(view: self, parameters: params)
    }

    /// A web link's preview in its menu: its text, and under it where it goes.
    private final class WebLinkPreview: UIViewController {
        private let text: String, address: String
        init(text: String, address: String) {
            self.text = text
            self.address = address
            super.init(nibName: nil, bundle: nil)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func loadView() {
            let title = UILabel()
            title.text = text
            title.font = .preferredFont(forTextStyle: .headline)
            title.numberOfLines = 2
            let where_ = UILabel()
            where_.text = address
            where_.font = .preferredFont(forTextStyle: .subheadline)
            where_.textColor = .secondaryLabel
            where_.numberOfLines = 2
            where_.lineBreakMode = .byTruncatingMiddle
            let stack = UIStackView(arrangedSubviews: [title, where_])
            stack.axis = .vertical
            stack.spacing = 3
            stack.isLayoutMarginsRelativeArrangement = true
            stack.directionalLayoutMargins = .init(top: 14, leading: 16, bottom: 14, trailing: 16)
            let root = UIView()
            root.backgroundColor = .secondarySystemGroupedBackground
            stack.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(stack)
            NSLayoutConstraint.activate([stack.topAnchor.constraint(equalTo: root.topAnchor), stack.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                                         stack.leadingAnchor.constraint(equalTo: root.leadingAnchor), stack.trailingAnchor.constraint(equalTo: root.trailingAnchor)])
            view = root
            let width: CGFloat = 300
            let height = stack.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            preferredContentSize = CGSize(width: width, height: ceil(height))
        }
    }

    private final class LinkMenuHandler: NSObject, UIContextMenuInteractionDelegate {
        weak var owner: BitTextView?
        private var current: (target: EditorEngine.Target, range: NSRange)?

        /// The link at `location`: a page link or a web link, anywhere on its text.
        private func link(at location: CGPoint) -> LinkHit? {
            guard let owner, owner.markedTextRange == nil, let position = owner.closestPosition(to: location),
                  let hit = owner.linkHit(at: location, insertion: owner.offset(from: owner.beginningOfDocument, to: position)), hit.isLink else { return nil }
            return hit
        }

        /// Edit Link: the caret goes into the link, the keyboard comes up, and its source shows.
        private func editAction(_ hit: LinkHit) -> UIAction {
            UIAction(title: "Edit Link", image: UIImage(systemName: "pencil")) { [weak owner] _ in
                owner?.becomeFirstResponder()
                owner?.editLink(hit)
            }
        }

        /// A web link's menu, as the system's for a link: Open Link, Copy Link, Share…, and Edit Link.
        fileprivate func actions(at location: CGPoint) -> [UIAction]? {
            guard let owner, let hit = link(at: location) else { return nil }
            guard case .web(let link) = hit.target else { return [editAction(hit)] }
            return [
                UIAction(title: "Open Link", image: UIImage(systemName: "safari")) { [weak owner] _ in _ = owner?.open(hit.target) },
                UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in UIPasteboard.general.string = link },
                UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { [weak owner] _ in
                    guard let owner, let url = URL(string: link), var top = owner.window?.rootViewController else { return }
                    while let next = top.presentedViewController { top = next }
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.popoverPresentationController?.sourceView = owner
                    share.popoverPresentationController?.sourceRect = owner.lineRects(for: hit.range).first ?? .zero
                    top.present(share, animated: true)
                },
                editAction(hit),
            ]
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            guard let owner, let hit = link(at: location) else { return nil }
            current = (hit.target, hit.range)
            switch hit.target {
            case .page(let id): return owner.linkMenu?(id, nil, editAction(hit))
            case .heading(let id, let heading): return owner.linkMenu?(id, heading, editAction(hit))
            case .web(let link):
                // Its preview is a card with the link's text and its address (no page is loaded: bit has no web views).
                guard let actions = actions(at: location) else { return nil }
                var text = (owner.engine.storage.string as NSString).substring(with: hit.range)
                if text.hasSuffix("]") { text.removeLast() }
                return UIContextMenuConfiguration(identifier: nil, previewProvider: { WebLinkPreview(text: text, address: link) }) { _ in UIMenu(children: actions) }
            default: return nil
            }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configuration: UIContextMenuConfiguration,
                                    highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
            current.flatMap { owner?.linkPreview($0.range) }
        }

        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
                                    animator: any UIContextMenuInteractionCommitAnimating) {
            guard let target = current?.target else { return }
            animator.preferredCommitStyle = .pop
            animator.addCompletion { [weak owner] in _ = owner?.open(target) }
        }
    }

    // MARK: - Moving images (M7-4)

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
    /// Only within this text view: the text's drop delegate performs that drop
    /// itself (by line, with a bar for where it goes) and leaves every other drop to UIKit.
    private final class ImageDragHandler: NSObject, UIDragInteractionDelegate, UITextDropDelegate {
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
            let item = UIDragItem(itemProvider: NSItemProvider())
            item.localObject = Lifted(line: hit.line, view: owner)
            return [item]
        }

        func dragInteraction(_ interaction: UIDragInteraction, previewForLifting item: UIDragItem, session: any UIDragSession) -> UITargetedDragPreview? {
            guard let owner, let hit = owner.imageHit(at: session.location(in: owner)) else { return nil }
            let params = UIDragPreviewParameters()
            params.visiblePath = UIBezierPath(roundedRect: hit.rect, cornerRadius: 8)
            return UITargetedDragPreview(view: owner, parameters: params)
        }

        func dragInteraction(_ interaction: UIDragInteraction, sessionIsRestrictedToDraggingApplication session: any UIDragSession) -> Bool { true }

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

    // MARK: - Marked text (IME)

    override public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        composing = true
        linesMayHaveMoved = true
        super.setMarkedText(markedText, selectedRange: selectedRange)
        markedTextDidChange()
    }

    override public func unmarkText() {
        super.unmarkText()
        compositionDidEnd(force: true)
    }

    override public func insertText(_ text: String) {
        super.insertText(text)
        compositionDidEnd(force: false)
    }

    // MARK: - Where you are (M9-5)

    /// The line to pick up at on another device: the caret's while the text
    /// is being edited, otherwise the first line on screen (0-based).
    public var currentLine: Int {
        let lines = engine.document.lines
        guard !lines.isEmpty else { return 0 }
        let offset: Int
        if isFirstResponder {
            offset = selectedRange.location
        } else {
            // Past the margin `revealLine` leaves above a line, so the two round-trip.
            let top = CGPoint(x: textOrigin.x, y: contentOffset.y + adjustedContentInset.top + EditorMetrics.textMargin + 1)
            guard let p = closestPosition(to: top) else { return 0 }
            offset = self.offset(from: beginningOfDocument, to: p)
        }
        return engine.document.lineIndex(containing: min(max(0, offset), engine.storage.length))
    }

    // MARK: - Shims for BitTextView+Shared

    var textSelection: NSRange {
        get { selectedRange }
        set { selectedRange = newValue }
    }
    var textOrigin: CGPoint { CGPoint(x: textContainerInset.left, y: textContainerInset.top) }
    var columnWidth: CGFloat { bounds.width - textContainerInset.left - textContainerInset.right }
    var isEditingText: Bool { isFirstResponder }
    var hasComposition: Bool { markedTextRange != nil }
    func focusText() { _ = becomeFirstResponder() }

    /// Images that arrived while their lines were outside the viewport: their fragments
    /// draw again when they come into it.
    var staleSources: Set<String> = []

    /// UIKit's views for the fragment with this layout frame (container coordinates), for
    /// `redrawFragments(in:)`. UIKit shows each fragment in a view of its own too, inside
    /// views it adds to the text view; they are found by their class's name and by where
    /// they are (centered on the fragment: its frame plus the room it may draw over). If
    /// UIKit ever shows fragments another way, none is found and the engine restyles instead.
    func fragmentViews(showing frame: CGRect) -> [UIView] {
        let rect = frame.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top)
        var out: [UIView] = []
        func search(_ parent: UIView, depth: Int) {
            for view in parent.subviews {
                let name = NSStringFromClass(type(of: view))
                guard name.hasPrefix("_UIText") else { continue }
                if name.contains("Fragment") {
                    let f = view.convert(view.bounds, to: self)
                    if f.minY <= rect.minY + 0.5, f.maxY >= rect.maxY - 0.5, abs(f.midY - rect.midY) < 1 { out.append(view) }
                } else if depth < 3 {
                    search(view, depth: depth + 1)
                }
            }
        }
        search(self, depth: 0)
        return out
    }

    func markForRedraw(_ view: UIView) { FragmentSurfaces.redraw(view) }

    /// UIKit's views for the fragment of the line that starts at `location` (checks).
    @_spi(Checks) public func checkFragmentViews(at location: Int) -> [UIView] {
        fragmentFrame(at: location).map { fragmentViews(showing: $0) } ?? []
    }

    /// With no text, the caret takes the view's own font: give it the title's.
    func matchEmptyCaret(_ attributes: [NSAttributedString.Key: Any]) {
        if engine.storage.length == 0, let font = attributes[.font] as? UIFont, self.font != font { self.font = font }
    }

    private final class DelegateProxy: NSObject, UITextViewDelegate {
        weak var owner: BitTextView?
        func textViewDidChange(_ textView: UITextView) {
            guard let owner, !owner.isApplying else { return }
            owner.textDidChange()
        }
        func textViewDidChangeSelection(_ textView: UITextView) {
            guard let owner, !owner.isApplying else { return }
            owner.selectionDidChange()
        }
        func textViewDidBeginEditing(_ textView: UITextView) {
            owner?.flushStyles()
            owner?.setSpellingVisible(true)
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            owner?.closeCompletion()
            owner?.flushStyles()
            owner?.setSpellingVisible(false)
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            owner?.shouldChange(in: range, replacement: text) ?? true
        }
        /// The edit menu gets bit's markdown formats (best-in-class p935): a
        /// Format submenu that stays open while you pick, after the system's actions.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let owner, owner.isEditable else { return nil }
            let format = UIMenu(title: "Format", image: UIImage(systemName: "bold.italic.underline"), options: [], children: [
                UIAction(title: "Bold", image: UIImage(systemName: "bold")) { [weak owner] _ in owner?.toggleBoldface(nil) },
                UIAction(title: "Italic", image: UIImage(systemName: "italic")) { [weak owner] _ in owner?.toggleItalics(nil) },
                UIAction(title: "Code", image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { [weak owner] _ in
                    owner?.formatCode()
                },
                UIAction(title: "Link to Page", image: UIImage(systemName: "link")) { [weak owner] _ in owner?.insertPageLink() },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Heading", image: UIImage(systemName: "textformat.size")) { [weak owner] _ in owner?.formatHeading() },
                    UIAction(title: "Task", image: UIImage(systemName: "checkmark.square")) { [weak owner] _ in owner?.formatTask() },
                ]),
            ])
            return UIMenu(children: suggestedActions + [format])
        }
    }

    /// A tap recognizer that only begins on a link, date chip, checkbox or
    /// attachment. The text view's own taps wait for it to fail, so those taps
    /// don't move the caret or bring up the keyboard.
    /// Pastes and drops of `.md` files (M6-7) go through the shared
    /// `callbacks.importMarkdownFiles`, as on the Mac; everything else as UIKit does it.
    private final class PasteHandler: NSObject, UITextPasteDelegate {
        weak var owner: BitTextView?

        static func isMarkdownFile(_ p: NSItemProvider) -> Bool {
            let name = (p.suggestedName ?? "").lowercased()
            return name.hasSuffix(".md") || name.hasSuffix(".markdown")
                || p.registeredContentTypes.contains { $0.preferredFilenameExtension == "md" || $0.identifier == "net.daringfireball.markdown" }
        }

        func textPasteConfigurationSupporting(_ textPasteConfigurationSupporting: any UITextPasteConfigurationSupporting,
                                              transform item: any UITextPasteItem) {
            guard let owner, let importer = owner.callbacks.importMarkdownFiles, Self.isMarkdownFile(item.itemProvider) else {
                return item.setDefaultResult()
            }
            let provider = item.itemProvider
            // The links go on lines of their own.
            let at = owner.selectedRange.location
            let midLine = at > 0 && (owner.text as NSString).character(at: at - 1) != 0x0A
            Task { @MainActor in
                guard let url = await Self.copy(provider) else { return item.setDefaultResult() }
                let links = await importer([url])
                if links.isEmpty { return item.setDefaultResult() }
                item.setResult(string: (midLine ? "\n" : "") + links.joined(separator: "\n") + "\n")
            }
        }

        /// The provider's file, copied to a temporary folder under its own name
        /// (the provider's file goes away when its callback returns).
        private static func copy(_ provider: NSItemProvider) async -> URL? {
            let type = provider.registeredContentTypes.first { $0.conforms(to: .plainText) || $0.preferredFilenameExtension == "md" } ?? .plainText
            let suggested = provider.suggestedName
            return await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
                _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                    guard let url else { return c.resume(returning: nil) }
                    let name = suggested.map { $0.lowercased().hasSuffix(".md") ? $0 : $0 + ".md" } ?? url.lastPathComponent
                    let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent(name)
                    do {
                        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.copyItem(at: url, to: copy)
                        c.resume(returning: copy)
                    } catch { c.resume(returning: nil) }
                }
            }
        }
    }

    /// The web link at `index` shows pressed, then lets go by itself (a tap opens it on the way; a
    /// scroll that began on it just leaves).
    fileprivate func pressWebLink(at index: Int) {
        guard let range = webLinkRange(at: index) else { return }
        setActiveLink(range, pressed: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [weak self] in
            guard let self, self.engine.layoutDelegate.activeLink?.range == range else { return }
            self.setActiveLink(nil, pressed: false)
        }
    }

    /// The first web link of the page held pressed (checks and screenshots).
    @_spi(Checks) public func checkPressFirstWebLink() -> Bool {
        var found: NSRange?
        engine.storage.enumerateAttribute(.bitURL, in: NSRange(location: 0, length: engine.storage.length)) { value, range, stop in
            if value != nil { found = range; stop.pointee = true }
        }
        guard let found else { return false }
        setActiveLink(found, pressed: true)
        return true
    }

    private final class TapHandler: NSObject, UIGestureRecognizerDelegate {
        weak var view: BitTextView?
        let recognizer = UITapGestureRecognizer()
        private var pending: EditorEngine.Target?

        func install(on view: BitTextView) {
            self.view = view
            recognizer.addTarget(self, action: #selector(tapped))
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }

        private var lastTouch: TimeInterval = 0
        /// Whether the selection change comes right after a touch (a tap), not a key.
        func lastTouchWasTap() -> Bool { ProcessInfo.processInfo.systemUptime - lastTouch < 0.6 }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            lastTouch = ProcessInfo.processInfo.systemUptime
            // A finger down on a web link: it answers at once (a tint behind it), before the tap is known.
            if let view, case .web? = view.tapTarget(at: touch.location(in: view)),
               let position = view.closestPosition(to: touch.location(in: view)) {
                view.pressWebLink(at: view.offset(from: view.beginningOfDocument, to: position))
            }
            return true
        }

        @objc private func tapped() {
            guard let target = pending, let view else { return }
            pending = nil
            view.handleTap(target, at: recognizer.location(in: view))
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let view else { return false }
            pending = view.tapTarget(at: g.location(in: view))
            return pending != nil
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view === view && other is UITapGestureRecognizer && other !== recognizer
        }
    }
}
#endif
