#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import BitKit

/// The Mac editor: a stock `NSTextView` on TextKit 2 with live preview.
/// What it shares with the iPhone's is in `BitTextView+Shared.swift`.
///
/// Guardrails:
/// - TextKit 1 fallback is a debug assertion (`willSwitchToNSLayoutManagerNotification`).
/// - No restyling while marked text (Korean IME) is active; see `EditorEngine.flush`.
/// - AI is off: Writing Tools, inline predictions, grammar checking.
public final class BitTextView: NSTextView, NSTextViewDelegate, NSGestureRecognizerDelegate {

    let engine: EditorEngine
    public let fullLayout = FullLayoutScheduler()
    public var callbacks = BitTextViewCallbacks()
    var ownUndo: UndoManager?
    override public var undoManager: UndoManager? { ownUndo ?? super.undoManager }

    /// Undo of its own (journal days, split editors): reusing a view for another
    /// page clears only its history, never the window's or another view's.
    /// (iOS needs none: UITextView already keeps one undo manager per view.)
    public var ownsUndo: Bool {
        get { ownUndo != nil }
        set { ownUndo = newValue ? UndoManager() : nil }
    }

    /// Edit ▸ Undo and Redo (⌘Z, ⇧⌘Z) send `undo:` and `redo:` up the responder chain, and the
    /// first that answers is NSWindow, which works its own manager (`NSWindow.undoManager`), not
    /// the first responder's. A view with an undo of its own must answer them itself (M-01).
    /// Only while it is the first responder: a table cell's field editor below it keeps the window's.
    override nonisolated public func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(undo(_:)) || aSelector == #selector(redo(_:)) {
            // AppKit asks on the main thread (menu validation, `sendAction`).
            return MainActor.assumeIsolated { ownUndo != nil && window?.firstResponder === self }
        }
        return super.responds(to: aSelector)
    }

    @objc public func undo(_ sender: Any?) { if let ownUndo, ownUndo.canUndo { ownUndo.undo() } }
    @objc public func redo(_ sender: Any?) { if let ownUndo, ownUndo.canRedo { ownUndo.redo() } }

    /// Validates Undo and Redo from the own manager, titles included ("Undo Typing").
    func validateOwnUndo(_ item: NSMenuItem) -> Bool? {
        guard let ownUndo else { return nil }
        switch item.action {
        case #selector(undo(_:)):
            item.title = ownUndo.undoMenuItemTitle
            return ownUndo.canUndo
        case #selector(redo(_:)):
            item.title = ownUndo.redoMenuItemTitle
            return ownUndo.canRedo
        default:
            return nil
        }
    }
    public weak var completionDelegate: BitTextViewCompletionDelegate?
    /// Lay out the whole document after load in idle chunks. Benchmarks
    /// turn it off, and so do views that lay out their text themselves.
    public var automaticFullLayout = true

    var composing = false
    var completionActive = false
    /// The `=` result after the caret (`MathGhost`).
    let mathGhost = MathGhost()
    var isLoading = false
    /// A key's text is being inserted: its selection settles after the edit (`settleSelectionAfterEdit`).
    var isTyping = false
    /// The caret is being put inside a component's source on purpose (`openSource(at:)`).
    var isOpeningSource = false
    private var isPasting = false
    /// The move a key binding is making, for the selection rules.
    private var pendingMove = SelectionRules.Move.other
    /// The column Up and Down keep while they cross a component (view coordinates).
    private var columnX: CGFloat?
    var overlayLayoutPending = false
    /// Measured heights of `bit-view` embeds (plus padding), by the block's number (`EditorEngine.blockID`).
    var embedHeights: [Int: CGFloat] = [:]
    /// What was being read when a change from elsewhere landed above it (`restore(_:afterReplacing:withLength:)`).
    var heldAnchor: HeldAnchor?
    var isApplyingExternal = false
    /// When the last key was typed (`noteTypingPause`).
    var lastTypingTime: TimeInterval = 0
    /// The next change renumbers its lists even with no line added or removed (an indent).
    var renumbersNextEdit = false
    var isRenumbering = false
    /// The keyboard the person had before the caret went into code (`updateCodeInput`).
    var savedInputSource: String?
    /// A page link under the pointer, or nil when it leaves one: the owner shows a preview.
    public var onHoverLink: ((HoveredLink?) -> Void)?
    var lastHoveredLink: HoveredLink?
    /// The web link under the pointer: its underline comes up to the full accent and its arrow leans out.
    var hoveredWebLink: NSRange?
    /// The corner handle over a hovered image, the image pan and its drag.
    var imageHandle: ImageResizeHandle?
    var imagePan: NSPanGestureRecognizer?
    var imageDrag: ImageDrag?
    var dropIndicator: NSView?
    private var hoverArea: NSTrackingArea?
    private var fallbackObserver: NSObjectProtocol?
    private var preferencesObserver: NSObjectProtocol?
    /// The vault words last put in this view's ignore list (`applyVaultWords`).
    var appliedVaultWords = Set<String>()

    /// Number of TextKit 1 fallbacks seen (must stay 0).
    @_spi(Checks) public private(set) static var fallbackCount = 0

    public init(theme: EditorTheme = .mac) {
        let (container, engine) = Self.makeStack(theme: theme)
        self.engine = engine
        super.init(frame: .zero, textContainer: container)
        wireEngine()
        // The caret on an image's line shows its source and keeps the image, under it.
        engine.keepsRevealedBlocks = true
        configure()
        installFallbackGuard()
        delegate = self
        installAttachmentClicks()
        installImageDrag()
        installSpellingHelpers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func configure() {
        configureNoAI()
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        // No fill: the window's background shows, so the toolbar and page match.
        drawsBackground = false
        insertionPointColor = .controlAccentColor
        textContainerInset = NSSize(width: EditorMetrics.textMargin, height: 36)
        // Selection paints a background only. The default also recolors the
        // selected text, which made hidden (clear) markers show up as soon as
        // a selection covered them.
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        // Links keep the editor's own styling; only the cursor changes.
        linkTextAttributes = [.cursor: NSCursor.pointingHand]
    }

    /// No AI in the editor. There is no global switch, so every view does this.
    private func configureNoAI() {
        writingToolsBehavior = .none
        inlinePredictionType = .no
        isGrammarCheckingEnabled = false
        isAutomaticTextCompletionEnabled = false
        // Off until the remembered choices below (smart quotes and dashes are on in prose).
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = true
        // Then what Edit ▸ Substitutions and Spelling say (Text Replacement on by default).
        applyTextPreferences()
        preferencesObserver = NotificationCenter.default.addObserver(forName: TextPreferences.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyTextPreferences() }
        }
    }

    // MARK: - TextKit 1 fallback guard

    private func installFallbackGuard() {
        fallbackObserver = NotificationCenter.default.addObserver(
            forName: NSTextView.willSwitchToNSLayoutManagerNotification, object: self, queue: .main
        ) { _ in
            MainActor.assumeIsolated { BitTextView.fallbackCount += 1 }
            #if DEBUG
            assertionFailure("BitTextView is falling back to TextKit 1. Something touched layoutManager, glyph APIs or NSTextTable.")
            #endif
        }
    }

    #if DEBUG
    override public var layoutManager: NSLayoutManager? {
        // Accessing this switches the view to TextKit 1 for good. Log who did it;
        // the notification observer above is the assertion.
        print("⚠️ layoutManager accessed on a TextKit 2 view:\n\(Thread.callStackSymbols.prefix(12).joined(separator: "\n"))")
        return super.layoutManager
    }
    #endif

    /// Debug check callers can sprinkle in (benchmarks call it after every phase).
    @_spi(Checks) public var isOnTextKit2: Bool { textLayoutManager != nil && BitTextView.fallbackCount == 0 }

    // MARK: - Layout checks

    /// What the text's geometry is right now, without laying anything out
    /// (`-BitShow reveal`): the view's own height against what the text uses,
    /// how far the viewport reaches into the text, and how many paragraphs have
    /// layout in it.
    @_spi(Checks) public struct LayoutReport: Sendable, CustomStringConvertible {
        public var frameHeight: CGFloat
        public var visibleMaxY: CGFloat
        public var usageMaxY: CGFloat
        public var viewportEnd: Int
        public var length: Int
        public var viewportFragments: Int
        public var lastFragmentMaxY: CGFloat
        public var description: String {
            "frame \(Int(frameHeight)) visible to \(Int(visibleMaxY)) usage \(Int(usageMaxY)) viewport to \(viewportEnd)/\(length) "
                + "fragments \(viewportFragments) last at \(Int(lastFragmentMaxY))"
        }
    }

    /// Checks send clicks in-process, where there is no current event: this makes a
    /// selection change count as a click's (no "keep the caret on screen" pass after it).
    @_spi(Checks) public var checkActsAsMouse = false
    /// The characters `setSpellingState` marked and hasn't cleared (`checkSpellingMarks`).
    var checkSpellingMarked = IndexSet()

    @_spi(Checks) public var layoutReport: LayoutReport {
        var r = LayoutReport(frameHeight: frame.height, visibleMaxY: visibleRect.maxY, usageMaxY: 0, viewportEnd: 0,
                             length: (string as NSString).length, viewportFragments: 0, lastFragmentMaxY: 0)
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return r }
        r.usageMaxY = tlm.usageBoundsForTextContainer.maxY
        guard let viewport = tlm.textViewportLayoutController.viewportRange else { return r }
        r.viewportEnd = cm.offset(from: cm.documentRange.location, to: viewport.endLocation)
        tlm.enumerateTextLayoutFragments(from: viewport.location, options: []) { f in
            guard f.rangeInElement.location.compare(viewport.endLocation) == .orderedAscending else { return false }
            r.viewportFragments += 1
            r.lastFragmentMaxY = f.layoutFragmentFrame.maxY
            return true
        }
        return r
    }

    /// How often the viewport was laid out (checks).
    @_spi(Checks) public private(set) var viewportLayouts = 0

    // MARK: - Layout: a centered text column

    override public func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        updateColumnInsets()
        if widthChanged { widthDidChange() }
    }

    // MARK: - Layout: the views AppKit shows the text in keep up with its height

    /// On macOS 27 a text view shows its text in views of its own: one per fragment, inside a
    /// content view that clips. `layout()` sizes those to the text view first, then lays the
    /// viewport out, and at the end of that AppKit makes the text view as tall as its text. So
    /// when the text grew in this pass (the caret left an image, an embed measured itself, a
    /// paste), the content view kept the old height and everything below it was clipped away:
    /// laid out, in place, not shown, until something else caused a layout. Laying out once
    /// more sizes them to the text. (A scroll view's document is never shorter than the
    /// window, so stock text views don't show this; this view is exactly as tall as its text,
    /// with the page's footer under it.)
    override public func layout() {
        let before = frame.height
        super.layout()
        if frame.height > before + 0.5 { super.layout() }
        // The views over the text (tables, embeds, the properties grid) go to their lines in
        // the pass that moved the lines, so the frame that shows an edit shows both. (TextKit
        // has finished its viewport layout by now; inside it, placing views re-entered it.)
        // Frames only: nothing here may measure a pane or restyle a line. A storage edit inside
        // a layout pass asks for a layout that the pass then forgets, and the lines it changed
        // stay without layout (seen: every line under an embed at 0 after an undo). The full pass
        // (panes made, measured, tables updated) still runs on the next turn, outside any layout.
        if overlayLayoutPending { placeOverlays() }
        holdReadingAnchor()
    }

    private var heightAtLastViewportLayout: CGFloat = 0

    // MARK: - Drawing a fragment again without laying it out

    /// Fragments asked to draw again while they had no view (outside the viewport): AppKit may
    /// still hold what they drew before, so they are marked when they come into it.
    let pendingRedraws = NSHashTable<NSTextLayoutFragment>.weakObjects()

    /// Marks the view AppKit shows `fragment` in for display; a fragment with no view now is
    /// marked when a viewport layout brings it in. False when it is on screen and has no view.
    func redrawFragment(_ fragment: NSTextLayoutFragment) -> Bool {
        let views = fragmentViews(showing: fragment.layoutFragmentFrame)
        views.forEach { $0.needsDisplay = true }
        if !views.isEmpty { return true }
        pendingRedraws.add(fragment)
        return !isOnScreen(fragment)
    }

    /// After a viewport layout (its state is current here): the kept fragments now in it draw again.
    func redrawPendingFragments(_ controller: NSTextViewportLayoutController) {
        guard pendingRedraws.count > 0 else { return }
        let viewport = controller.viewportBounds
        for fragment in pendingRedraws.allObjects {
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            guard fragment.textLayoutManager != nil, frame.intersects(viewport) else { continue }
            let views = fragmentViews(showing: fragment.layoutFragmentFrame)
            views.forEach { $0.needsDisplay = true }
            if !views.isEmpty { pendingRedraws.remove(fragment) }
        }
    }

    /// AppKit's views for the fragment with this layout frame (container coordinates): the ones
    /// centered on it (a fragment's view is its frame plus the room it may draw over, so the
    /// neighbors' views overlap it too).
    ///
    /// This is the one place bit looks at views AppKit made: no documented call draws a
    /// fragment again without a storage edit on macOS 27. `invalidateRenderingAttributes(for:)`,
    /// adding or removing a rendering attribute, `invalidateLayout(for:)` or the fragment's own
    /// `invalidateLayout()` followed by `layoutViewport()`, and `setNeedsDisplay` on the text
    /// view all leave the fragment's view as drawn, and the rendering-surface query
    /// (`renderingSurfaceForKey:`) is marked unavailable in the 27.3 SDK. The proof is
    /// `RedrawTests.onlyTheFragmentViewRedraws`: when it fails, a documented call works and this
    /// should go. If AppKit ever shows fragments another way, none is found, `redrawFragment`
    /// returns false, and the engine restyles the lines instead.
    func fragmentViews(showing frame: CGRect) -> [NSView] {
        let rect = frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        var out: [NSView] = []
        for holder in subviews where String(describing: type(of: holder)).hasPrefix("_NS") {
            for view in holder.subviews {
                let f = view.convert(view.bounds, to: self)
                if f.minY <= rect.minY + 0.5, f.maxY >= rect.maxY - 0.5, abs(f.midY - rect.midY) < 1 { out.append(view) }
            }
        }
        return out
    }

    /// The same when the viewport was laid out outside a layout pass (the idle layout
    /// finishing, a jump): the next pass sizes the views.
    private func noteHeightAfterViewportLayout() {
        let height = frame.height
        if height > heightAtLastViewportLayout + 0.5 { needsLayout = true }
        heightAtLastViewportLayout = height
    }

    /// The container is exactly the column, centered. The inset leaves room
    /// on the left for heading markers, which hang outside it.
    func updateColumnInsets() {
        let theme = engine.theme
        let side = max(16 + theme.hangMargin, ((bounds.width - theme.width.columnWidth) / 2).rounded())
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: textContainerInset.height)
        }
        // Narrower than the column (a small window): the container is what's left.
        if let width = textContainer?.size.width { columnWidthDidChange(width) }
    }

    // MARK: - Text

    /// Replaces the whole text (opening a page) and goes to the top. Clears undo. The Mac shows
    /// every page of a window in this one view: nothing kept for the last page carries over.
    /// `foldKey` (the page's id) keeps its folded headings on this device; nil keeps none.
    public func load(_ text: String, foldKey: String? = nil) {
        isLoading = true
        engine.foldKey = foldKey
        closeCompletion()
        mathGhost.forget()
        clearWebLinkHover()
        embedHeights = [:]
        pendingRedraws.removeAllObjects()
        engine.load(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        undoManager?.removeAllActions()
        // From a scrolled page, the caret's scroll-to-visible left the new one 12 pt down. Only
        // when the page is what scrolls (not a day in the Journal's list).
        if let scroll = enclosingScrollView, scroll.documentView === self || scroll.documentView === superview {
            let clip = scroll.contentView
            clip.scroll(to: .zero)
            scroll.reflectScrolledClipView(clip)
        }
        isLoading = false
    }

    /// Undoing a command brings back what was selected before it (the text's own undo leaves
    /// a caret at the end of what it put back). Redo registers this again for the next undo.
    private func restoreSelectionOnUndo(_ selection: NSRange) {
        undoManager?.registerUndo(withTarget: self) { view in
            guard view.undoManager?.isUndoing == true else { return }
            let length = (view.string as NSString).length
            if NSMaxRange(selection) <= length { view.setSelectedRange(selection) }
            view.undoManager?.registerUndo(withTarget: view) { $0.restoreSelectionOnUndo(selection) }
        }
    }

    /// Applies a command's edit through the undo-aware path.
    public func apply(_ edit: TextEdit) {
        guard !edit.isNoOp, isEditable else { return }
        let range = NSRange(location: edit.range.lowerBound, length: edit.range.count)
        // Registered before the text's own undo, so it runs after it.
        restoreSelectionOnUndo(selectedRange())
        guard shouldChangeText(in: range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: edit.replacement)
        didChangeText()
        setSelectedRange(NSRange(location: edit.selection.lowerBound, length: edit.selection.count))
        scrollRangeToVisible(selectedRange())
    }

    /// Brings the text to `newText` (a change made elsewhere: another window,
    /// a rename, a task ticked in the agenda) with one minimal replacement, so
    /// the caret and scroll position stay put. Undoable like any edit; read-only text (the
    /// markdown viewer's file changing on disk) takes it too, with no undo.
    public func applyExternalText(_ newText: String) {
        guard let (range, replacement) = string.minimalEdit(to: newText) else { return }
        let ns = NSRange(location: range.lowerBound, length: range.count)
        let sel = Self.shiftedSelection(selectedRange(), afterReplacing: ns, withLength: (replacement as NSString).length)
        if isEditable, !shouldChangeText(in: ns, replacementString: replacement) { return }
        let anchor = readingAnchor()
        isApplyingExternal = true
        defer { isApplyingExternal = false }
        textStorage?.replaceCharacters(in: ns, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: min(sel.location, (string as NSString).length), length: 0))
        // What is being read stays where it is on screen (a change above it moved it).
        restore(anchor, afterReplacing: ns, withLength: (replacement as NSString).length)
    }

    /// A block's text replaced as one undoable edit (a table or an embed changed
    /// in its view); the caret and scroll position stay where they were.
    func replaceBlock(_ range: NSRange, with replacement: String, actionName: String?) {
        guard NSMaxRange(range) <= (string as NSString).length,
              (string as NSString).substring(with: range) != replacement,
              shouldChangeText(in: range, replacementString: replacement) else { return }
        let sel = Self.shiftedSelection(selectedRange(), afterReplacing: range, withLength: (replacement as NSString).length)
        isApplyingExternal = true
        textStorage?.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: min(sel.location, (string as NSString).length), length: sel.length))
        isApplyingExternal = false
        if let actionName { undoManager?.setActionName(actionName) }
    }

    override public func didChangeText() {
        clearWebLinkHover()
        super.didChangeText()
        if !isTyping { settleSelectionAfterEdit(typed: false) }
        flushStyles()
        if !isLoading { callbacks.textChanged?() }
        updateCompletion(textChanged: true)
        renumberAfterEdit()
    }

    // MARK: - Overlays (title accessory, embeds, tables)

    override public func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        viewportLayouts += 1
        noteHeightAfterViewportLayout()
        redrawPendingFragments(controller)
        setNeedsOverlayLayout()
    }

    /// A view laid over the space after the title (the properties grid).
    /// Set `titleAccessoryHeight` to its height to make the room.
    public var titleAccessory: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleAccessory { addSubview(titleAccessory) }
            setNeedsOverlayLayout()
        }
    }

    func layoutOverlays() {
        layoutTitleAccessory(titleAccessory)
        layoutEmbeds()
        layoutTables()
    }

    /// Moves the views that exist to their lines, as the lines are now. No view is made,
    /// measured or updated here (see `layout()`); a view whose block isn't the one it was
    /// paired with is left for the full pass.
    private func placeOverlays() {
        layoutTitleAccessory(titleAccessory)
        placeEmbeds()
        placeTables()
    }

    // MARK: - Collection views in the text

    /// The panes over the page's `bit-view` blocks, in block order, and each one's block number.
    private var embedPanes: [MacCollectionPane] = []
    private var embedPaneIDs: [Int?] = []
    private var isSyncingEmbeds = false

    /// A pane for every `bit-view` block, showing the block's view, each measured at the
    /// column's width as it is now. A pane stays with its block (by the block's number), so a
    /// block added or removed above doesn't hand every pane below to another block. Runs
    /// right after a restyle (so a block that changed its view reserves the new view's height
    /// before the next frame) and before the panes are placed. It sets no frames, so it is
    /// safe outside a layout pass.
    func syncEmbeds() {
        guard !isSyncingEmbeds else { return }
        isSyncingEmbeds = true
        defer { isSyncingEmbeds = false }
        let blocks = engine.embeds
        guard textLayoutManager != nil else { return }
        let ids = blocks.map { engine.blockID(at: $0.range.lowerBound) }
        let kept = pair(ids, with: zip(embedPaneIDs, embedPanes).map { (id: $0, view: $1) }) { n, pane in pane.collectionId == blocks[n].collectionId }
        var panes: [MacCollectionPane] = []
        for (n, block) in blocks.enumerated() {
            if let pane = kept[n] { panes.append(pane); continue }
            let pane = MacCollectionPane(collectionId: block.collectionId, theme: engine.theme)
            pane.maxRows = 8
            addSubview(pane)
            panes.append(pane)
        }
        for old in embedPanes where !panes.contains(where: { $0 === old }) { old.removeFromSuperview() }
        embedPanes = panes
        embedPaneIDs = ids
        embedHeights = embedHeights.filter { ids.contains($0.key) }
        for (n, block) in blocks.enumerated() {
            let pane = panes[n]
            // Before anything that reloads the pane: a reload reports its height through this.
            pane.onHeightChange = { [weak self, weak pane] in
                guard let self, let pane else { return }
                self.measureEmbed(pane)
            }
            pane.onOpen = { [weak self] id in self?.callbacks.openPage?(id) }
            pane.onChangeView = { [weak self, weak pane] id in
                guard let self, let pane, let n = self.embedPanes.firstIndex(where: { $0 === pane }) else { return }
                self.rewriteEmbed(at: n, view: id)
            }
            pane.onRemove = { [weak self, weak pane] in
                guard let self, let pane, let n = self.embedPanes.firstIndex(where: { $0 === pane }) else { return }
                self.removeEmbed(at: n)
            }
            pane.theme = engine.theme
            if pane.fixedViewId != (block.view ?? "table") { pane.fixedViewId = block.view ?? "table" }
            measureEmbed(pane)
        }
    }

    /// The height `pane` needs at the column's width, kept for the block it shows right now
    /// (found from the text at this moment: never a key or a width remembered from earlier).
    private func measureEmbed(_ pane: MacCollectionPane) {
        let blocks = engine.embeds
        guard let n = embedPanes.firstIndex(where: { $0 === pane }), n < blocks.count,
              blocks[n].collectionId == pane.collectionId, (blocks[n].view ?? "table") == pane.fixedViewId,
              let id = engine.blockID(at: blocks[n].range.lowerBound) else { return }
        embedMeasured(id, height: pane.fittingHeight(width: columnWidth))
    }

    private func layoutEmbeds() {
        syncEmbeds()
        placeEmbeds()
    }

    private func placeEmbeds() {
        let blocks = engine.embeds
        guard !blocks.isEmpty, textLayoutManager != nil, embedPanes.count == blocks.count else { return }
        let width = columnWidth
        for (n, block) in blocks.enumerated() where embedPaneIDs[n] != nil && embedPaneIDs[n] == engine.blockID(at: block.range.lowerBound) {
            guard let frame = embedFrame(block, x: textOrigin.x, width: width) else { continue }
            if embedPanes[n].frame != frame { embedPanes[n].frame = frame }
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

    // MARK: - Tables

    private(set) var tableViews: [BitTableView] = []
    private var tableViewIDs: [Int?] = []

    /// Puts a stock table view over each table's reserved space (its first line, made as
    /// tall as the table by the styler). A view stays with its table (by the block's number):
    /// a table added above one that is being edited doesn't hand its view another table.
    private func layoutTables() {
        let tables = engine.tables
        guard textLayoutManager != nil else { return }
        let ids = tables.map { engine.blockID(at: $0.range.lowerBound) }
        let kept = pair(ids, with: zip(tableViewIDs, tableViews).map { (id: $0, view: $1) }) { _, _ in true }
        var views: [BitTableView] = []
        for (n, block) in tables.enumerated() {
            if let view = kept[n] {
                view.update(table: block.table, theme: engine.theme)
                views.append(view)
            } else {
                let view = BitTableView(table: block.table, theme: engine.theme)
                addSubview(view)
                views.append(view)
            }
        }
        for old in tableViews where !views.contains(where: { $0 === old }) { old.removeFromSuperview() }
        tableViews = views
        tableViewIDs = ids
        for (n, block) in tables.enumerated() {
            let view = views[n]
            view.onChange = { [weak self, weak view] t in
                guard let self, let view, let n = self.tableViews.firstIndex(where: { $0 === view }) else { return }
                self.replaceTable(at: n, with: t)
            }
            view.onDelete = { [weak self, weak view] in
                guard let self, let view, let n = self.tableViews.firstIndex(where: { $0 === view }) else { return }
                self.deleteTable(at: n)
            }
            view.onLeave = { [weak self, weak view] leave in
                guard let self, let view, let n = self.tableViews.firstIndex(where: { $0 === view }) else { return }
                self.leaveTable(at: n, leave, view: view)
            }
            // Marks the checker left on the pipes while they showed would peek out as dots.
            setSpellingState(0, range: NSRange(location: block.range.lowerBound, length: block.range.count))
        }
        placeTables()
    }

    private func placeTables() {
        let tables = engine.tables
        guard !tables.isEmpty, textLayoutManager != nil, tableViews.count == tables.count else { return }
        let origin = textOrigin
        let width = columnWidth
        for (n, block) in tables.enumerated() where tableViewIDs[n] != nil && tableViewIDs[n] == engine.blockID(at: block.range.lowerBound) {
            // As tall as the line it sits on, read from the line.
            guard let f = fragmentFrame(at: block.range.lowerBound) else { continue }
            let height = engine.reservedHeight(at: block.range.lowerBound) ?? engine.theme.tableHeight(rows: block.table.rows.count)
            let frame = CGRect(x: origin.x, y: origin.y + f.minY, width: width, height: height)
            if tableViews[n].frame != frame { tableViews[n].frame = frame }
        }
    }

    /// Context menu ▸ Delete Table: the table's lines go (undoable).
    private func deleteTable(at n: Int) {
        let tables = engine.tables
        guard n < tables.count else { return }
        let range = deletionRange(of: tables[n].range)
        window?.makeFirstResponder(self)
        apply(TextEdit(range: range, replacement: "", selection: range.lowerBound..<range.lowerBound))
        undoManager?.setActionName("Delete Table")
    }

    // MARK: - Scrolling to a range

    /// The editor sits inside a container document view (text + page footer).
    /// TextKit 2's own scroll-to-range only scrolls when the text view *is* the
    /// scroll view's document, so ⌘↓, find and caret moves left the view behind.
    /// Compute the range's rect from TextKit 2 segments and let the view
    /// hierarchy scroll it into view (NSView.scrollToVisible walks up to the clip view).
    override public func scrollRangeToVisible(_ range: NSRange) {
        if finishLayout(before: range), let tlm = textLayoutManager {
            // The view's height is real now too.
            let height = (tlm.usageBoundsForTextContainer.maxY + 2 * textContainerInset.height).rounded(.up)
            if height > frame.height { setFrameSize(NSSize(width: frame.width, height: height)) }
        }
        guard let rect = rect(for: range) else { return super.scrollRangeToVisible(range) }
        // A little room around the caret, like the system does.
        scrollToVisible(rect.insetBy(dx: 0, dy: -24))
    }

    // MARK: - Selection

    override public func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let old = selectedRange()
        var ranges = ranges
        // Every selection goes through the rules first (a caret never rests in source that
        // isn't shown; a range takes components whole), so `super` only ever sees a legal one.
        if ranges.count == 1, normalizesSelection {
            let mouse = stillSelecting || isRecentMouse([.leftMouseDown, .leftMouseUp, .leftMouseDragged])
            let move: SelectionRules.Move = mouse ? .pointer : pendingMove
            var proposed = ranges[0].rangeValue
            if move == .up || move == .down {
                if columnX == nil, old.length == 0 { columnX = rect(for: old)?.minX }
                // Up or Down from a selected component: the line beyond it, in the column the move began in.
                if proposed.length == 0, let leaf = engine.selectionRules.unit(old.location..<NSMaxRange(old)),
                   let exit = verticalExit(from: leaf, down: move == .down) {
                    proposed = NSRange(location: exit, length: 0)
                }
            } else {
                columnX = nil
            }
            let to = normalizedSelection(proposed, from: old, move: move)
            // An arrow onto a table goes into its cells; the text keeps its selection.
            if !mouse, proposed.length == 0, move == .up || move == .down || move == .step,
               let leaf = engine.selectionRules.unit(to.location..<NSMaxRange(to)), leaf.kind == .table,
               enterTable(leaf, move: move, from: old) { return }
            ranges = [NSValue(range: to)]
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // Don't reveal markers while dragging a selection: revealing reflows
        // the line under the mouse.
        guard !stillSelecting else { return }
        flushStyles()
        updateCompletion(textChanged: false)
        updateCodeInput()
        // Keyboard, menu and find moves keep the caret on screen (clicks are already there;
        // a merge from elsewhere never moves the view).
        // Not while composing Korean (each jamo moves the selection): the commit
        // right after runs this check, which keeps typing ~0.5 ms cheaper.
        if !isRecentMouse([.leftMouseDown, .leftMouseUp, .leftMouseDragged]), !isApplyingExternal, !isLoading, !hasMarkedText(), selectedRange() != old {
            let sel = selectedRange()
            let caret = NSRange(location: sel.location + (sel.location > old.location ? sel.length : 0), length: 0)
            if let r = rect(for: caret), !visibleRect.contains(r) { scrollRangeToVisible(caret) }
        }
    }

    /// Where Up (or Down) from a selected component lands: on the line before (after) it, at
    /// the column the vertical move began in. Nil when there is no such line.
    private func verticalExit(from leaf: SelectionRules.Leaf, down: Bool) -> Int? {
        let lines = engine.document.lines
        let i = down ? leaf.lines.upperBound : leaf.lines.lowerBound - 1
        guard i >= 0, i < lines.count else { return nil }
        let line = lines[i]
        let edge = down ? line.start : line.end
        // Another component there: the rules select it. No column known: the line's start.
        if engine.selectionRules.leaf(at: edge) != nil { return edge }
        guard let x = columnX, let r = rect(for: NSRange(location: edge, length: 0)) else { return line.start }
        return min(max(characterIndexForInsertion(at: CGPoint(x: x, y: r.midY)), line.start), line.end)
    }

    /// An arrow key moved onto a table: the cell under the caret's column in the first row
    /// (from above) or the last (from below); Right and Left take the first and the last cell.
    /// False when the table has no cell to edit: then it is selected whole.
    private func enterTable(_ leaf: SelectionRules.Leaf, move: SelectionRules.Move, from old: NSRange) -> Bool {
        guard window != nil, let n = engine.tables.firstIndex(where: { $0.range == leaf.range }), n < tableViews.count else { return false }
        let view = tableViews[n]
        let rows = view.table.rows.count
        guard rows > 0, !view.isHidden else { return false }
        let fromAbove = old.location < leaf.range.lowerBound
        let x = move == .step ? nil : columnX.map { view.convert(CGPoint(x: $0, y: 0), from: self).x }
        let row = fromAbove ? 0 : rows - 1
        scrollToVisible(convert(view.tableView.rect(ofRow: row), from: view.tableView))
        view.edit(row: row, nearestTo: x, fromEnd: !fromAbove)
        return true
    }

    /// The keyboard left a table's cells: Up or Down lands on the line beyond it in the
    /// cell's column; Esc selects the table.
    private func leaveTable(at n: Int, _ leave: BitTableView.Leave, view: BitTableView) {
        let tables = engine.tables
        guard n < tables.count, let leaf = engine.selectionRules.leaf(at: tables[n].range.lowerBound) else { return }
        window?.makeFirstResponder(self)
        let whole = NSRange(location: leaf.range.lowerBound, length: leaf.range.count)
        switch leave {
        case .select:
            setSelectedRange(whole)
        case .up(let x), .down(let x):
            var down = false
            if case .down = leave { down = true }
            columnX = convert(CGPoint(x: x, y: 0), from: view).x
            let exit = verticalExit(from: leaf, down: down)
            setSelectedRange(exit.map { NSRange(location: $0, length: 0) } ?? whole)
        }
    }

    /// What a key binding's command does to the selection, as the selection rules name it.
    private static func move(for selector: Selector) -> SelectionRules.Move {
        switch selector {
        case #selector(moveUp(_:)), #selector(moveUpAndModifySelection(_:)): .up
        case #selector(moveDown(_:)), #selector(moveDownAndModifySelection(_:)): .down
        case #selector(moveLeft(_:)), #selector(moveRight(_:)), #selector(moveBackward(_:)), #selector(moveForward(_:)),
             #selector(moveWordLeft(_:)), #selector(moveWordRight(_:)), #selector(moveWordBackward(_:)), #selector(moveWordForward(_:)),
             #selector(moveLeftAndModifySelection(_:)), #selector(moveRightAndModifySelection(_:)),
             #selector(moveBackwardAndModifySelection(_:)), #selector(moveForwardAndModifySelection(_:)),
             #selector(moveWordLeftAndModifySelection(_:)), #selector(moveWordRightAndModifySelection(_:)),
             #selector(moveWordBackwardAndModifySelection(_:)), #selector(moveWordForwardAndModifySelection(_:)): .step
        case #selector(moveToBeginningOfLine(_:)), #selector(moveToEndOfLine(_:)), #selector(moveToLeftEndOfLine(_:)),
             #selector(moveToRightEndOfLine(_:)), #selector(moveToBeginningOfParagraph(_:)), #selector(moveToEndOfParagraph(_:)),
             #selector(moveToBeginningOfLineAndModifySelection(_:)), #selector(moveToEndOfLineAndModifySelection(_:)),
             #selector(moveToLeftEndOfLineAndModifySelection(_:)), #selector(moveToRightEndOfLineAndModifySelection(_:)),
             #selector(moveToBeginningOfParagraphAndModifySelection(_:)), #selector(moveToEndOfParagraphAndModifySelection(_:)): .lineBoundary
        default: .other
        }
    }

    /// Whether the event being handled is one of these mouse events (a
    /// selection change from a click), not a stale one left from earlier.
    private func isRecentMouse(_ types: [NSEvent.EventType]) -> Bool {
        if checkActsAsMouse { return true }
        guard let e = NSApp.currentEvent else { return false }
        return types.contains(e.type) && ProcessInfo.processInfo.systemUptime - e.timestamp < 0.5
    }

    private func flushStylesNextTurn() {
        let generation = engine.loadGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, self.engine.loadGeneration == generation else { return }
            self.flushStyles()
        }
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        // On the next turn: the window's first responder isn't updated yet in here (and
        // `isEditingText` reads it). Not if another page was loaded in between.
        if ok { flushStylesNextTurn() }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            closeCompletion()
            updateMathGhost()
            flushStylesNextTurn()
        }
        return ok
    }

    override public func doCommand(by selector: Selector) {
        // Tab, or → at the line's end (where it shows), puts the `=` result in.
        if mathGhost.shown != nil, !hasMarkedText(),
           selector == #selector(insertTab(_:)) || selector == #selector(moveRight(_:)) || selector == #selector(moveForward(_:)),
           acceptMathGhost() { return }
        if completionActive, !hasMarkedText(), let delegate = completionDelegate {
            let command: CompletionCommand? = switch selector {
            case #selector(moveUp(_:)): .up
            case #selector(moveDown(_:)): .down
            case #selector(insertNewline(_:)), #selector(insertTab(_:)): .accept
            case #selector(cancelOperation(_:)): .cancel
            default: nil
            }
            if let command, delegate.textView(self, completionCommand: command) { return }
        }
        pendingMove = Self.move(for: selector)
        defer { pendingMove = .other }
        super.doCommand(by: selector)
    }

    // MARK: - Commands

    override public func insertNewline(_ sender: Any?) {
        if !hasMarkedText(), let unit = selectedUnit { return openUnit(unit) }
        if !runCommand(EditCommands.newline) { super.insertNewline(sender) }
    }

    override public func insertTab(_ sender: Any?) {
        if !indentLines(outdent: false) { super.insertTab(sender) }
    }

    override public func insertBacktab(_ sender: Any?) {
        if !indentLines(outdent: true) { super.insertBacktab(sender) }
    }

    override public func deleteBackward(_ sender: Any?) {
        if !handleDeleteBackward() { super.deleteBackward(sender) }
    }

    override public func deleteForward(_ sender: Any?) {
        if !handleDeleteForward() { super.deleteForward(sender) }
    }

    // ⌥⌫, ⌘⌫, ⌥⌦ and ⌃K next to a component or on one: the same rule as the plain keys.
    override public func deleteWordBackward(_ sender: Any?) {
        if !handleDeleteBackward() { super.deleteWordBackward(sender) }
    }

    override public func deleteToBeginningOfLine(_ sender: Any?) {
        if !handleDeleteBackward() { super.deleteToBeginningOfLine(sender) }
    }

    override public func deleteWordForward(_ sender: Any?) {
        if !handleDeleteForward() { super.deleteWordForward(sender) }
    }

    override public func deleteToEndOfLine(_ sender: Any?) {
        if !handleDeleteForward() { super.deleteToEndOfLine(sender) }
    }

    override public func deleteToEndOfParagraph(_ sender: Any?) {
        if !handleDeleteForward() { super.deleteToEndOfParagraph(sender) }
    }

    /// Esc: a component's open source closes and the component is selected.
    override public func cancelOperation(_ sender: Any?) {
        if !closeOpenSource() { super.cancelOperation(sender) }
    }

    // MARK: - Smart Home

    // ⌘←, ⌃← and ⌃A: on a line's first row, the first press stops after its marker or indent.
    override public func moveToLeftEndOfLine(_ sender: Any?) { smartHome { super.moveToLeftEndOfLine(sender) } }
    override public func moveToBeginningOfLine(_ sender: Any?) { smartHome { super.moveToBeginningOfLine(sender) } }
    override public func moveToBeginningOfParagraph(_ sender: Any?) { smartHome { super.moveToBeginningOfParagraph(sender) } }

    private func smartHome(_ platform: () -> Void) {
        let old = selectedRange()
        platform()
        guard old.length == 0, !hasMarkedText() else { return }
        let now = selectedRange()
        guard now.length == 0, let target = smartHomeTarget(from: old.location, platformTarget: now.location), target != now.location else { return }
        setSelectedRange(NSRange(location: target, length: 0))
    }

    // MARK: - Smart double- and triple-click

    /// A triple-click on a line selects its text without its block marker (`- [ ] `, `> `,
    /// `## `); Select Line takes the marker too. A double-click's word is left to the selection
    /// rules: a word that is a styled span's whole content takes its hidden marks along (it
    /// looks the same, and copying it keeps the style).
    override public func selectionRange(forProposedRange proposedCharRange: NSRange, granularity: NSSelectionGranularity) -> NSRange {
        let r = super.selectionRange(forProposedRange: proposedCharRange, granularity: granularity)
        guard granularity == .selectByParagraph, !hasMarkedText(), !engine.document.lines.isEmpty else { return r }
        let doc = engine.document
        let i = doc.lineIndex(containing: proposedCharRange.location)
        let line = doc.lines[i]
        // Only a paragraph that is this one line (a drag over several keeps them whole).
        guard r.location <= line.start, NSMaxRange(r) >= line.end, NSMaxRange(r) <= line.fullEnd,
              let text = EditCommands.lineText(document: doc, rules: engine.selectionRules, at: line.start) else { return r }
        return NSRange(location: text.lowerBound, length: text.count)
    }

    /// Find's yellow bounce over `range`, once the layout a jump caused is done.
    func showFindIndicatorSoon(_ range: NSRange) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, NSMaxRange(range) <= (self.string as NSString).length else { return }
            self.showFindIndicator(for: range)
        }
    }

    /// Return on a selected table: its first cell. False for a component with nothing to focus.
    func focusUnitView(_ leaf: SelectionRules.Leaf) -> Bool {
        guard leaf.kind == .table, let n = engine.tables.firstIndex(where: { $0.range == leaf.range }), n < tableViews.count else { return false }
        tableViews[n].edit(row: 0, column: 0)
        return true
    }

    /// ⌘B
    @objc public func formatBold(_ sender: Any?) { wrapSelection("**"); undoManager?.setActionName("Bold") }

    /// ⌘I
    @objc public func formatItalic(_ sender: Any?) { wrapSelection("*"); undoManager?.setActionName("Italic") }

    /// ⌘K: start a page link (`[[`), which opens link completion.
    @objc public func insertPageLink(_ sender: Any?) { startPageLink(); undoManager?.setActionName("Link to Page") }

    /// ⇧⌘L: turn the line into a task (or back).
    @objc public func formatTask(_ sender: Any?) { toggleTaskLine(); undoManager?.setActionName("Task") }

    override public func paste(_ sender: Any?) {
        if !paste(from: NSPasteboard.general) { super.paste(sender) }
    }

    /// A paste from `pb`; false when it holds nothing bit reads (the platform's paste runs).
    @discardableResult
    func paste(from pb: NSPasteboard) -> Bool {
        if insertAttachments(from: pb) { return true }
        if importMarkdownFiles(from: pb, at: selectedRange().location) { return true }
        // ⌘V is the person's own paste, so reading the pasteboard here asks nothing; a link over
        // a selection is decided from what was read, never by probing the pasteboard beforehand.
        guard let s = pb.string(forType: .string) else { return false }
        isPasting = true
        defer { isPasting = false }
        if let (plain, link) = linkPaste(s) {
            pasteAsLink(plain, link) { insertText($0, replacementRange: selectedRange()) }
            return true
        }
        insertText(pastedText(s), replacementRange: selectedRange())
        return true
    }

    // MARK: - Attachments

    /// Images and PDFs from a pasteboard (paste or drop): stored as blobs, one
    /// line each. False when there are none (then it's text).
    @discardableResult
    func insertAttachments(from pb: NSPasteboard, at caret: Int? = nil) -> Bool {
        guard callbacks.storeAttachment != nil else { return false }
        var files: [IncomingFile] = []
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        for url in urls {
            guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type.conforms(to: .pdf),
                  let data = try? Data(contentsOf: url) else { continue }
            files.append(IncomingFile(data: data, mime: type.preferredMIMEType ?? "application/octet-stream", name: url.lastPathComponent))
        }
        // Image data counts when there is no text, or when the first item is first of all an
        // image: a browser's Copy Image also carries the image's address as text (B-23), while
        // text copied from a document lists its text types first and stays text.
        if files.isEmpty, pb.string(forType: .string) == nil || Self.leadsWithImage(pb) {
            if let png = pb.data(forType: .png) {
                files.append(IncomingFile(data: png, mime: "image/png"))
            } else if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
                // Photos arrive as TIFF.
                if let file = Self.imageFile(hasAlpha: rep.hasAlpha, png: { rep.representation(using: .png, properties: [:]) },
                                             jpeg: { rep.representation(using: .jpeg, properties: [.compressionFactor: $0]) }) {
                    files.append(file)
                }
            } else if let pdf = pb.data(forType: .pdf) {
                files.append(IncomingFile(data: pdf, mime: "application/pdf"))
            }
        }
        return storeAttachments(files, at: caret ?? selectedRange().location)
    }

    /// Whether the pasteboard's first item's preferred type (its first) is an image.
    static func leadsWithImage(_ pb: NSPasteboard) -> Bool {
        guard let type = pb.pasteboardItems?.first?.types.first, let ut = UTType(type.rawValue) else { return false }
        return ut.conforms(to: .image)
    }

    override public func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        let index = characterIndexForInsertion(at: point)
        if insertAttachments(from: sender.draggingPasteboard, at: index == NSNotFound ? nil : index) { return true }
        if importMarkdownFiles(from: sender.draggingPasteboard, at: index == NSNotFound ? selectedRange().location : index) { return true }
        if insertTextFiles(from: sender.draggingPasteboard, at: index == NSNotFound ? selectedRange().location : index) { return true }
        return super.performDragOperation(sender)
    }

    /// Markdown files dropped or pasted from Finder: each becomes a page
    /// (its front matter its properties) and a link to it goes in where they
    /// landed, as one undoable edit. Other text files: their text.
    private func importMarkdownFiles(from pb: NSPasteboard, at index: Int) -> Bool {
        guard let importer = callbacks.importMarkdownFiles else { return false }
        let urls = ((pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [])
            .filter { ["md", "markdown"].contains($0.pathExtension.lowercased()) }
        guard !urls.isEmpty else { return false }
        window?.makeFirstResponder(self)
        Task { @MainActor [weak self] in
            let links = await importer(urls)
            guard let self, !links.isEmpty else { return }
            let text = links.joined(separator: "\n")
            let at = min(index, (self.string as NSString).length)
            self.apply(TextEdit(range: at..<at, replacement: text, selection: (at + (text as NSString).length)..<(at + (text as NSString).length)))
            self.undoManager?.setActionName("Import Markdown")
        }
        return true
    }

    /// Markdown and plain-text files dropped from Finder: their text goes in
    /// where they're dropped (not their paths), as one undoable edit.
    private func insertTextFiles(from pb: NSPasteboard, at index: Int) -> Bool {
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        let texts = urls.compactMap { url -> String? in
            guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .plainText) == true,
                  let data = try? Data(contentsOf: url) else { return nil }
            return String(data: data, encoding: .utf8).map(Self.cleanPastedText)
        }
        guard !texts.isEmpty else { return false }
        let text = texts.joined(separator: "\n\n")
        let at = min(index, (string as NSString).length)
        window?.makeFirstResponder(self)
        apply(TextEdit(range: at..<at, replacement: text, selection: (at + (text as NSString).length)..<(at + (text as NSString).length)))
        undoManager?.setActionName("Insert Text")
        return true
    }

    private var attachmentClick: NSClickGestureRecognizer?

    /// A click on an image or a file chip opens it (Quick Look), and a click on a link, a date
    /// or a tag opens that. A recognizer
    /// that begins only over one of them, not a `mouseDown` override (that
    /// would put all of NSTextView's 27 selection gestures in compatibility mode).
    private func installAttachmentClicks() {
        let click = NSClickGestureRecognizer(target: self, action: #selector(attachmentClicked(_:)))
        click.delegate = self
        // A press that turns into a drag is the text's: it selects, from where the press was.
        click.delaysPrimaryMouseButtonEvents = true
        addGestureRecognizer(click)
        attachmentClick = click
    }

    public func gestureRecognizerShouldBegin(_ g: NSGestureRecognizer) -> Bool {
        if g === imagePan || g === attachmentClick, isOnImageHandle(g.location(in: self)) { return false }
        if g === imagePan { return imagePanShouldBegin(g) }
        guard g === attachmentClick else { return true }
        let p = g.location(in: self)
        return attachment(at: p) != nil || clickableLink(at: p) != nil || foldChevronLine(at: p) != nil
    }

    /// The image pan looks only at presses on an image, so every other click reaches the text at once.
    /// The click that opens looks only at plain clicks on an attachment or a link: with ⌥, ⇧ or ⌃
    /// held the click is the text's (⌥-click puts the caret in a link, to edit it).
    /// Neither looks at a press on the image's resize handle: that press is the handle's (B-11).
    public func gestureRecognizer(_ g: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        if g === imagePan || g === attachmentClick, isOnImageHandle(p) { return false }
        if g === attachmentClick {
            guard event.modifierFlags.intersection([.option, .shift, .control]).isEmpty else { return false }
            return attachment(at: p) != nil || clickableLink(at: p) != nil || foldChevronLine(at: p) != nil
        }
        guard g === imagePan else { return true }
        return isEditable && imageHit(at: p) != nil
    }

    /// Whether `p` (in this view) is on the shown resize handle of a hovered image.
    func isOnImageHandle(_ p: NSPoint) -> Bool {
        guard let handle = imageHandle, !handle.isHidden, handle.superview === self else { return false }
        return handle.frame.contains(p)
    }

    @objc private func attachmentClicked(_ g: NSClickGestureRecognizer) { openClick(at: g.location(in: self)) }

    private func openClick(at p: NSPoint) {
        if let line = foldChevronLine(at: p) { return toggleFold(line: line) }
        if let src = attachment(at: p) { open(.attachment(src)) } else if let hit = clickableLink(at: p) { open(hit.target) }
    }

    /// The link, date or tag a click at `p` opens: anywhere on its text, the full height of its
    /// lines. Not one whose source shows: the caret is on it, it is being edited, and a click
    /// in it moves the caret.
    func clickableLink(at p: NSPoint) -> LinkHit? {
        let index = characterIndexForInsertion(at: p)
        guard index != NSNotFound, let hit = linkHit(at: p, insertion: index), !showsSource(hit) else { return nil }
        return hit
    }

    // MARK: - Cursors

    /// The cursor of whatever is laid over the text at this event, if it isn't
    /// the text: subviews (panes, tables, the properties grid) and siblings
    /// over the text view (a collection page's rows). nil = the text's own.
    private func overlayCursor(_ event: NSEvent) -> NSCursor? {
        guard let hit = OverlayCursor.hitView(in: window, at: event.locationInWindow), hit !== self else { return nil }
        // Something outside the editor's column (the window's other views) never asks the text.
        return OverlayCursor.cursor(for: hit, windowPoint: event.locationInWindow)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override public func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        endHover()
    }

    override public func mouseMoved(with event: NSEvent) {
        updateHover(event)
        if let c = overlayCursor(event) { c.set(); return }
        super.mouseMoved(with: event)
        setOpeningCursor(event)
    }

    override public func cursorUpdate(with event: NSEvent) {
        if let c = overlayCursor(event) { c.set(); return }
        super.cursorUpdate(with: event)
        setOpeningCursor(event)
    }

    /// ⌥ went down or up over a link: the pointer follows (the I-beam with ⌥: that click edits).
    override public func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window, window.isKeyWindow else { return }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard visibleRect.contains(p), overlayCursor(event) == nil, clickableLink(at: p) != nil else { return }
        (event.modifierFlags.contains(.option) ? NSCursor.iBeam : NSCursor.pointingHand).set()
    }

    /// What opens on a click shows the pointing hand, not the I-beam: an image or a file chip,
    /// and a link, a date or a tag anywhere on its text, over the full height of its lines
    /// (AppKit's own link cursor covers only the lower part of the glyphs). With ⌥ held a click
    /// edits, and the I-beam says so.
    private func setOpeningCursor(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !engine.attachmentRuns.isEmpty, attachment(at: p) != nil { return NSCursor.pointingHand.set() }
        guard clickableLink(at: p) != nil else { return }
        (event.modifierFlags.contains(.option) ? NSCursor.iBeam : NSCursor.pointingHand).set()
    }

    // MARK: - Links, dates, checkboxes

    /// AppKit's own link click (a plain click on a link opens through `attachmentClicked`
    /// first; this is what is left: a click with a modifier, or on a link whose source shows).
    /// ⌥-click, and a click in a link being edited, put the caret where the click was.
    override public func clicked(onLink link: Any, at charIndex: Int) {
        let event = NSApp.currentEvent
        let p = event.map { convert($0.locationInWindow, from: nil) }
        if let p, let hit = linkHit(at: p, insertion: characterIndexForInsertion(at: p)),
           event?.modifierFlags.contains(.option) == true || showsSource(hit) {
            let at = characterIndexForInsertion(at: p)
            return setSelectedRange(NSRange(location: at == NSNotFound ? charIndex : at, length: 0))
        }
        if let target = engine.target(at: charIndex) { open(target) } else { super.clicked(onLink: link, at: charIndex) }
    }

    // MARK: - Spelling

    /// Every spelling and grammar mark AppKit shows is set through here, whoever asked for it
    /// (the checker's results, a recheck after an edit, ours). None lands on text that isn't
    /// prose: an image's line, an embed's, a hidden marker. Their text is 0.01 pt wide, so a
    /// mark on it showed as one stray dot at the left edge under the block.
    public override func setSpellingState(_ value: Int, range charRange: NSRange) {
        if value != 0, charRange.length > 0, !engine.isProse(charRange) { return }
        if charRange.length > 0, NSMaxRange(charRange) <= engine.storage.length {
            if value != 0 { checkSpellingMarked.insert(integersIn: charRange.location..<NSMaxRange(charRange)) }
            else { checkSpellingMarked.remove(integersIn: charRange.location..<NSMaxRange(charRange)) }
        }
        super.setSpellingState(value, range: charRange)
    }

    /// The characters under a spelling or grammar mark, as the view shows them (checks): the
    /// marks AppKit keeps on the layout (its rendering attributes), and, where it keeps none
    /// there, the ones that went through `setSpellingState`.
    @_spi(Checks) public var checkSpellingMarks: IndexSet {
        var marked = IndexSet()
        if let tlm = textLayoutManager {
            tlm.enumerateRenderingAttributes(from: tlm.documentRange.location, reverse: false) { tlm, attributes, range in
                if let state = attributes[.spellingState] as? Int, state != 0 {
                    let a = tlm.offset(from: tlm.documentRange.location, to: range.location), b = tlm.offset(from: tlm.documentRange.location, to: range.endLocation)
                    if b > a { marked.insert(integersIn: a..<b) }
                }
                return true
            }
        }
        return marked.isEmpty ? checkSpellingMarked : marked
    }

    /// No spelling marks on what markdown hides or never shows as prose
    /// (`EditorEngine.isProse`). Plus bit's own Korean checks: 몇일 →
    /// 며칠, 할수있다 → 할 수 있다. They are added to the system's results for
    /// the same changed range, so they cost nothing while typing and look
    /// exactly like system spelling.
    public func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types checkingTypes: NSTextCheckingTypes,
                         options: [NSSpellChecker.OptionKey: Any] = [:], results: [NSTextCheckingResult],
                         orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        let doc = engine.document
        guard !doc.lines.isEmpty else { return results }
        let text = string as NSString
        var out = results.filter { result in
            switch result.resultType {
            case .quote, .dash, .replacement, .correction:
                return keepsSubstitution(result, in: text)
            case .spelling, .grammar:
                break
            default:
                return true
            }
            guard engine.isProse(result.range) else { return false }
            guard result.resultType == .spelling, NSMaxRange(result.range) <= text.length else { return true }
            let line = text.paragraphRange(for: result.range)
            let word = text.substring(with: result.range)
            return !Self.isVaultWord(word) && SpellingFilter.keepsSystemMark(word, inLine: text.substring(with: line))
        }
        if checkingTypes & NSTextCheckingResult.CheckingType.spelling.rawValue != 0, NSMaxRange(range) <= doc.utf16Count {
            let t0 = CACurrentMediaTime()
            let ours = koreanIssues(in: range)
            KoreanCheckStats.shared.record(ms: (CACurrentMediaTime() - t0) * 1000, lines: doc.lineIndices(touching: range.location..<NSMaxRange(range)).count)
            if !ours.isEmpty {
                // Ours replace any system mark on the same text (its guesses don't know 며칠).
                out.removeAll { r in r.resultType == .spelling && ours.contains { NSIntersectionRange($0.range, r.range).length > 0 } }
                out += ours.map { NSTextCheckingResult.spellCheckingResult(range: $0.range) }
                // The view draws marks only where its own checker flagged a word,
                // so set ours explicitly once it has applied this round.
                // Each with its word: an edit in between may have moved other text under the range.
                let marks = ours.map { ($0.range, text.substring(with: $0.range)) }
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let now = self.string as NSString
                    for (r, word) in marks where NSMaxRange(r) <= now.length && now.substring(with: r) == word {
                        self.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: r)
                    }
                }
            }
        }
        return out
    }

    /// Text replacements and corrections land only in prose: never in code, math, a URL or a
    /// link's source (`TypingRules.context`). A capital the system puts on the first word after a
    /// list, task or quote marker, or in code, is dropped too. AppKit's smart quotes and dashes
    /// never land: bit makes them as they are typed (`applySmartPunctuation`), each its own undo
    /// step, from the same Edit ▸ Substitutions switches.
    func keepsSubstitution(_ result: NSTextCheckingResult, in text: NSString) -> Bool {
        if result.resultType == .quote || result.resultType == .dash { return false }
        let r = result.range
        guard r.location != NSNotFound, NSMaxRange(r) <= text.length else { return false }
        let doc = engine.document
        guard !doc.lines.isEmpty else { return true }
        let line = doc.lines[doc.lineIndex(containing: r.location)]
        guard line.style.block.isProse, NSMaxRange(r) <= line.end,
              TypingRules.context(text: text, document: doc, at: r.location) == .prose,
              r.length == 0 || TypingRules.context(text: text, document: doc, at: NSMaxRange(r) - 1) == .prose else { return false }
        if let replacement = result.replacementString, result.resultType == .correction || result.resultType == .replacement {
            let original = text.substring(with: r)
            if replacement != original, replacement.lowercased() == original.lowercased(),
               TypingRules.keepsCase(text: text, document: doc, at: r.location) { return false }
        }
        return true
    }

    /// Before AppKit checks a range: no automatic capital on the first word after a list, task or
    /// quote marker, or in code (`NSTextCheckingAutomaticCapitalizationEnabledKey`, macOS 26).
    public func textView(_ view: NSTextView, willCheckTextIn range: NSRange, options: [NSSpellChecker.OptionKey: Any] = [:],
                         types checkingTypes: UnsafeMutablePointer<NSTextCheckingTypes>) -> [NSSpellChecker.OptionKey: Any] {
        // Quotes and dashes are bit's own (see `keepsSubstitution`).
        checkingTypes.pointee &= ~(NSTextCheckingResult.CheckingType.quote.rawValue | NSTextCheckingResult.CheckingType.dash.rawValue)
        let text = string as NSString
        guard NSMaxRange(range) <= text.length, !engine.document.lines.isEmpty else { return options }
        var options = options
        // Paragraphs in another language than the usual one are checked in theirs (3.14).
        if let language = spellingLanguage(in: range) {
            options[.orthography] = NSOrthography.defaultOrthography(forLanguage: language)
            checkingTypes.pointee &= ~NSTextCheckingResult.CheckingType.orthography.rawValue
        }
        // The word the check ends on (spaces after it aside) is the one just typed.
        func isSpace(_ i: Int) -> Bool { CharacterSet.whitespacesAndNewlines.contains(UnicodeScalar(text.character(at: i)) ?? " ") }
        var start = NSMaxRange(range)
        while start > range.location, isSpace(start - 1) { start -= 1 }
        while start > range.location, !isSpace(start - 1) { start -= 1 }
        guard TypingRules.keepsCase(text: text, document: engine.document, at: start) else { return options }
        // `NSTextCheckingAutomaticCapitalizationEnabledKey`, whose name Swift doesn't import.
        options[NSSpellChecker.OptionKey(rawValue: "AutomaticCapitalizationEnabled")] = false
        return options
    }

    /// The language every paragraph `range` touches is in, when it is one other than the usual
    /// (`ParagraphLanguages`); nil when they differ or any is unknown yet.
    func spellingLanguage(in range: NSRange) -> String? {
        let doc = engine.document
        let text = string as NSString
        let lines = doc.lineIndices(touching: range.location..<NSMaxRange(range))
        guard !lines.isEmpty, lines.count <= 400 else { return nil }
        var found: String?
        var any = false
        for i in lines {
            let line = doc.lines[i]
            guard line.length > 0 else { continue }
            let language = ParagraphLanguages.shared.language(for: text.substring(with: NSRange(location: line.start, length: line.length)))
            guard let language, found == nil || found == language else { return nil }
            found = language
            any = true
        }
        return any ? found : nil
    }

    func installSpellingHelpers() {
        NotificationCenter.default.addObserver(self, selector: #selector(vaultWordsChanged), name: VaultSpelling.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(paragraphLanguagesDetected(_:)), name: ParagraphLanguages.detected, object: nil)
        applyVaultWords()
    }

    @objc private func vaultWordsChanged() {
        applyVaultWords()
        // Marks on words that are the vault's now go; the system checks the text again.
        if isContinuousSpellCheckingEnabled, (string as NSString).length > 0 {
            checkText(in: NSRange(location: 0, length: (string as NSString).length), types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:])
        }
    }

    /// The vault's words in this view's ignore list (`setIgnoredWords`), next to what the person
    /// ignored with Ignore Spelling. Never `learnWord`: that is the user's own dictionary.
    func applyVaultWords() {
        let checker = NSSpellChecker.shared
        let tag = spellCheckerDocumentTag
        var words = Set(checker.ignoredWords(inSpellDocumentWithTag: tag) ?? [])
        words.subtract(appliedVaultWords)
        words.formUnion(Self.vaultWords)
        checker.setIgnoredWords(Array(words), inSpellDocumentWithTag: tag)
        appliedVaultWords = Self.vaultWords
    }

    /// Paragraphs whose language just became known are checked again, in it.
    @objc private func paragraphLanguagesDetected(_ note: Notification) {
        guard isContinuousSpellCheckingEnabled, !hasMarkedText(), let texts = note.userInfo?["texts"] as? [String] else { return }
        let doc = engine.document
        for i in lineIndices(withText: Set(texts)) {
            let line = doc.lines[i]
            let range = NSRange(location: line.start, length: line.length)
            guard let language = spellingLanguage(in: range) else { continue }
            checkText(in: range, types: NSTextCheckingResult.CheckingType.spelling.rawValue,
                      options: [.orthography: NSOrthography.defaultOrthography(forLanguage: language)])
        }
    }

    /// bit's Korean issues in the lines touching `range` (in the text), minus learned and ignored ones.
    private func koreanIssues(in range: NSRange) -> [(range: NSRange, issue: KoreanCheck.Issue)] {
        let doc = engine.document
        let text = string as NSString
        let checker = NSSpellChecker.shared
        let ignored = Set(checker.ignoredWords(inSpellDocumentWithTag: spellCheckerDocumentTag) ?? [])
        var out: [(range: NSRange, issue: KoreanCheck.Issue)] = []
        for i in doc.lineIndices(touching: range.location..<NSMaxRange(range)) {
            let line = doc.lines[i]
            let lineText = text.substring(with: NSRange(location: line.start, length: line.length))
            for issue in engine.koreanIssues(line: i, text: lineText, accepted: { ignored.contains($0) || checker.hasLearnedWord($0) }) {
                out.append((NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count), issue))
            }
        }
        return out
    }

    /// Right-click on one of bit's Korean marks: its fixes first, then Ignore
    /// and Learn (the system's own items act on the system's idea of the word).
    override public func menu(for event: NSEvent) -> NSMenu? {
        // An image's own menu: Quick Look, Caption, Size.
        if let images = imageMenu(at: convert(event.locationInWindow, from: nil)) { return images }
        let menu = super.menu(for: event)
        if let menu {
            let linked = addLinkItems(to: menu, at: convert(event.locationInWindow, from: nil))
            addFormatSubmenu(to: menu)
            // (The link's items stay first.)
            if linked > 0 { for item in menu.items.prefix(linked + 1).reversed() { menu.removeItem(item); menu.insertItem(item, at: 0) } }
            // The owner's own commands first (a journal day: Open Page), then Link to ‹Title›.
            if let (title, edit) = selectionPageLink {
                let link = MenuClosure.item("Link to “\(title)”") { [weak self] in
                    self?.apply(edit)
                    self?.undoManager?.setActionName("Link to Page")
                }
                menu.insertItem(.separator(), at: 0)
                menu.insertItem(link, at: 0)
            }
            let own = callbacks.contextItems?() ?? []
            if !own.isEmpty {
                menu.insertItem(.separator(), at: 0)
                for item in own.reversed() { menu.insertItem(item, at: 0) }
            }
        }
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        guard let menu, index != NSNotFound, index <= (string as NSString).length,
              let (range, issue) = koreanIssues(in: NSRange(location: index, length: 0))
                .first(where: { index >= $0.range.location && index < NSMaxRange($0.range) }) else { return menu }
        // Drop the system's own spelling section for this spot (its guesses,
        // Ignore/Learn and macOS 27's feedback items, up to the first separator):
        // it acts on the system's idea of the word, not on bit's mark.
        func isSystemSpelling(_ item: NSMenuItem) -> Bool {
            guard let a = item.action.map(NSStringFromSelector) else { return false }
            return ["_changeSpellingFromMenu:", "_ignoreSpellingFromMenu:", "_learnSpellingFromMenu:", "ignoreSpelling:", "learnSpelling:"].contains(a)
                || a.hasPrefix("_invokeProofreadingFeedback")
        }
        while let sep = menu.items.firstIndex(where: \.isSeparatorItem), sep > 0,
              menu.items[..<sep].allSatisfy({ isSystemSpelling($0) || ($0.action == nil && !$0.isEnabled) }) {
            for _ in 0...sep { menu.removeItem(at: 0) }
        }
        var items: [NSMenuItem] = issue.replacements.map { fix in
            let item = NSMenuItem(title: fix, action: #selector(applyKoreanFix(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = KoreanFix(range: range, original: issue.text, replacement: fix)
            item.attributedTitle = NSAttributedString(string: fix, attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
            return item
        }
        items.append(.separator())
        let ignore = NSMenuItem(title: "Ignore Spelling", action: #selector(ignoreKorean(_:)), keyEquivalent: "")
        let learn = NSMenuItem(title: "Learn Spelling", action: #selector(learnKorean(_:)), keyEquivalent: "")
        for item in [ignore, learn] {
            item.target = self
            item.representedObject = KoreanFix(range: range, original: issue.text, replacement: issue.text)
        }
        items += [ignore, learn, .separator()]
        for (n, item) in items.enumerated() { menu.insertItem(item, at: n) }
        return menu
    }

    /// Right-click on a page link or a web link: Open Link, Edit Link (the caret goes into it and
    /// its source shows) and Copy Link, first in the menu. AppKit's own link items, which lead
    /// its menu (Open With, Copy Link: they act on the `.link` value, which for a page link is
    /// bit's own stand-in URL), go. Returns how many items it put in (0: no link there).
    @discardableResult
    private func addLinkItems(to menu: NSMenu, at p: NSPoint) -> Int {
        let index = characterIndexForInsertion(at: p)
        guard index != NSNotFound, let hit = linkHit(at: p, insertion: index), hit.isLink else { return 0 }
        func isSystemLink(_ item: NSMenuItem) -> Bool {
            guard let action = item.action.map(NSStringFromSelector) else { return false }
            return action == "openLink:" || action == "copyLink:" || action.contains("LinkFromMenu")
        }
        if let end = menu.items.lastIndex(where: isSystemLink),
           menu.items[...end].allSatisfy({ isSystemLink($0) || $0.isSeparatorItem || $0.hasSubmenu }) {
            // The whole leading section (its submenu, Open With, lists apps for the URL).
            for _ in 0...end { menu.removeItem(at: 0) }
        } else {
            for item in menu.items where isSystemLink(item) { menu.removeItem(item) }
        }
        while menu.items.first?.isSeparatorItem == true { menu.removeItem(at: 0) }
        let items = [("Open Link", #selector(openLinkFromMenu(_:))), ("Edit Link", #selector(editLinkFromMenu(_:))),
                     ("Copy Link", #selector(copyLinkFromMenu(_:)))].map { title, action in
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = LinkMenuTarget(hit)
            return item
        }
        if !menu.items.isEmpty { menu.insertItem(.separator(), at: 0) }
        for item in items.reversed() { menu.insertItem(item, at: 0) }
        return items.count
    }

    final class LinkMenuTarget: NSObject {
        let hit: LinkHit
        init(_ hit: LinkHit) { self.hit = hit }
    }

    @objc private func openLinkFromMenu(_ sender: NSMenuItem) {
        if let hit = (sender.representedObject as? LinkMenuTarget)?.hit { open(hit.target) }
    }

    @objc private func editLinkFromMenu(_ sender: NSMenuItem) {
        guard let hit = (sender.representedObject as? LinkMenuTarget)?.hit else { return }
        window?.makeFirstResponder(self)
        editLink(hit)
    }

    @objc private func copyLinkFromMenu(_ sender: NSMenuItem) {
        guard let hit = (sender.representedObject as? LinkMenuTarget)?.hit, let text = linkText(hit) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A press, its moves and its release (`events`), taken as the window and the click
    /// recognizer take them (checks). A check's window is in the background, where a first
    /// click through `NSWindow.sendEvent` would bring it forward over the person's work, and a
    /// recognizer can't be fed events from outside the window's dispatch. So the recognizer's
    /// part is stood in for: its delegate is asked whether it attempts the press (the real
    /// question, with the real event); a press it attempts that ends without a move is a
    /// click, and opens what the recognizer's action opens; a press it doesn't attempt, or one
    /// that moves (the recognizer fails), goes to the text, with the rest of the events waiting
    /// in the app's queue as a real mouse's do. Returns who took it.
    @_spi(Checks) public func checkPress(_ events: [NSEvent]) -> String {
        guard let down = events.first, let click = attachmentClick else { return "nothing" }
        let rest = Array(events.dropFirst())
        let p = convert(down.locationInWindow, from: nil)
        if gestureRecognizer(click, shouldAttemptToRecognizeWith: down), !rest.contains(where: { $0.type == .leftMouseDragged }) {
            openClick(at: p)
            return "the click recognizer"
        }
        guard !rest.isEmpty else { return "nothing" }
        for event in rest { NSApp.postEvent(event, atStart: false) }
        checkActsAsMouse = true
        mouseDown(with: down)
        checkActsAsMouse = false
        return "the text"
    }

    /// The titles of the right-click menu at `p` (checks).
    @_spi(Checks) public func checkMenuTitles(at p: NSPoint) -> [String] {
        guard let window, let event = NSEvent.mouseEvent(with: .rightMouseDown, location: convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return [] }
        return (menu(for: event)?.items ?? []).map { $0.isSeparatorItem ? "-" : $0.title + ($0.target === self ? "" : " [\($0.action.map(NSStringFromSelector) ?? "")]") }
    }

    /// The menu's Edit Link at `p`, as chosen (checks). False when there is no link there.
    @_spi(Checks) public func checkEditLink(at p: NSPoint) -> Bool {
        let index = characterIndexForInsertion(at: p)
        guard index != NSNotFound, let hit = linkHit(at: p, insertion: index), hit.isLink else { return false }
        editLink(hit)
        return true
    }

    /// The first link of the page whose text has `needle`: the rects of its lines (checks).
    @_spi(Checks) public func checkLinkRects(containing needle: String) -> [CGRect] {
        let string = engine.storage.string as NSString
        let found = string.range(of: needle)
        guard found.location != NSNotFound else { return [] }
        let paragraph = string.paragraphRange(for: found)
        var range = NSRange()
        for key in [NSAttributedString.Key.bitLink, .bitURL] where engine.storage.attribute(key, at: found.location, longestEffectiveRange: &range, in: paragraph) != nil {
            return lineRects(for: range)
        }
        return []
    }

    final class KoreanFix: NSObject {
        let range: NSRange, original: String, replacement: String
        init(range: NSRange, original: String, replacement: String) {
            self.range = range; self.original = original; self.replacement = replacement
        }
    }

    @objc private func applyKoreanFix(_ sender: NSMenuItem) {
        guard let fix = sender.representedObject as? KoreanFix else { return }
        applySpellingFix(fix.range, original: fix.original, replacement: fix.replacement)
    }

    @objc private func ignoreKorean(_ sender: NSMenuItem) {
        guard let fix = sender.representedObject as? KoreanFix else { return }
        NSSpellChecker.shared.ignoreWord(fix.original, inSpellDocumentWithTag: spellCheckerDocumentTag)
        recheckKorean(fix.range)
    }

    @objc private func learnKorean(_ sender: NSMenuItem) {
        guard let fix = sender.representedObject as? KoreanFix else { return }
        NSSpellChecker.shared.learnWord(fix.original)
        recheckKorean(fix.range)
    }

    /// Rechecks the paragraph now, so the mark goes away at once.
    private func recheckKorean(_ range: NSRange) {
        checkText(in: (string as NSString).paragraphRange(for: range), types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:])
    }

    // MARK: - Marked text (IME)

    override public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // The first keystroke of a composition on a selected component: it starts the paragraph below.
        var replacementRange = replacementRange
        if !hasMarkedText(), selectedUnit != nil, !typeOnUnit(nil) { replacementRange = NSRange(location: NSNotFound, length: 0) }
        // Over a whole bold word: the composition goes on inside its marks.
        if !hasMarkedText(), replacementRange.location == NSNotFound || replacementRange == self.selectedRange(), typeOverSpan(nil) {
            replacementRange = NSRange(location: NSNotFound, length: 0)
        }
        composing = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        markedTextDidChange()
    }

    override public func unmarkText() {
        super.unmarkText()
        compositionDidEnd(force: true)
    }

    override public func insertText(_ string: Any, replacementRange: NSRange) {
        var replacementRange = replacementRange
        let typed = string as? String ?? (string as? NSAttributedString)?.string
        if !isPasting, !hasMarkedText(), selectedUnit != nil {
            if typeOnUnit(typed) { return }
            replacementRange = NSRange(location: NSNotFound, length: 0)
        }
        if !isPasting, !hasMarkedText(), replacementRange.location == NSNotFound || replacementRange == selectedRange(),
           applyTypingRule(typed) || typeOverSpan(typed) { return }
        let wasComposing = hasMarkedText()
        if !isPasting, !wasComposing { noteTypingPause() }
        isTyping = true
        super.insertText(string, replacementRange: replacementRange)
        isTyping = false
        compositionDidEnd(force: false)
        settleSelectionAfterEdit(typed: true)
        // Smart quotes, dashes and `...` as Edit ▸ Substitutions says (`keepsSubstitution`).
        if !isPasting, !wasComposing {
            var options: TypingRules.Punctuation = []
            if isAutomaticQuoteSubstitutionEnabled { options.insert(.quotes) }
            if isAutomaticDashSubstitutionEnabled { options.formUnion([.dashes, .ellipsis]) }
            applySmartPunctuation(typed, options: options)
        }
    }

    // MARK: - English in code

    /// While the caret is in code (a code block or span), only Roman keyboards: a Korean one
    /// switches to the person's English one, and back when the caret leaves. Only on a caret
    /// move, never while composing.
    func updateCodeInput() {
        guard !hasMarkedText(), let context = inputContext else { return }
        let sel = selectedRange()
        let code = isEditingText && sel.length == 0
            && TypingRules.context(text: string as NSString, document: engine.document, at: sel.location) == .code
        if code, savedInputSource == nil {
            savedInputSource = context.selectedKeyboardInputSource ?? ""
            context.allowedInputSourceLocales = [NSAllRomanInputSourcesLocaleIdentifier]
        } else if !code, let saved = savedInputSource {
            savedInputSource = nil
            context.allowedInputSourceLocales = nil
            if !saved.isEmpty, context.selectedKeyboardInputSource != saved { context.selectedKeyboardInputSource = saved }
        }
    }

    // MARK: - Shims for BitTextView+Shared

    var textSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }
    var textOrigin: CGPoint { textContainerOrigin }
    /// The top of what is on screen, in the view's coordinates.
    var visibleTop: CGFloat { visibleRect.minY }
    func scrollTop(to y: CGFloat) {
        guard abs(y - visibleRect.minY) > 0.5 else { return }
        scroll(NSPoint(x: visibleRect.minX, y: max(0, y)))
    }
    var columnWidth: CGFloat { textContainer?.size.width ?? bounds.width }
    /// Read-only text (a preview, the markdown viewer) never reveals markers, focused or not.
    var isEditingText: Bool { isEditable && window?.firstResponder === self }
    var hasComposition: Bool { hasMarkedText() }
    func focusText() { window?.makeFirstResponder(self) }

    /// With no text there is nothing to take the caret's size from, so TextKit
    /// falls back to the view's own font (12 pt). Give it the title's.
    func matchEmptyCaret(_ attributes: [NSAttributedString.Key: Any]) {
        guard (textStorage?.length ?? 0) == 0, let font = attributes[.font] as? NSFont else { return }
        if self.font != font { self.font = font }
        if let p = attributes[.paragraphStyle] as? NSParagraphStyle, defaultParagraphStyle != p { defaultParagraphStyle = p }
    }
}
#endif
