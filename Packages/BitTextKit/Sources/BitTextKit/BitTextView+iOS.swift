#if os(iOS)
import UIKit
import os
import UniformTypeIdentifiers
import BitKit

/// A collection shown inside a page (`bit-view`), made by the app.
@MainActor
public protocol EmbedView: AnyObject {
    var embedKey: String { get }
    /// The text's side margins: the view runs edge to edge (its sideways
    /// scrolling ignores the text padding) and lines its content up with the text.
    var sideMargins: (left: CGFloat, right: CGFloat) { get set }
    var onHeightChange: (() -> Void)? { get set }
    func fittingHeight(width: CGFloat) -> CGFloat
    /// Around a value field's resign in the view: the text view refuses the
    /// focus UIKit hands it then (as for tables).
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
    // No `undoManager` override: UITextView keeps one undo manager per view, and
    // UITextInputController registers typing on it. Overriding it splits typing
    // off from the steps bit names, so shake and the bar's Undo would undo nothing.
    public weak var completionDelegate: BitTextViewCompletionDelegate?
    /// Lay out the whole document after load in idle chunks. Benchmarks
    /// turn it off, and so do views that lay out their text themselves.
    public var automaticFullLayout = true

    var composing = false
    var completionActive = false
    /// The `=` result after the caret (`MathGhost`).
    let mathGhost = MathGhost()
    /// The rows `setQuickType` put in the QuickType bar, and what a tap on one calls (its index).
    var quickTypeTitles: [String] = []
    public var onQuickTypePick: ((Int) -> Void)?
    var isLoading = false
    /// The selection is being put where the rules want it (the delegate hears of it again).
    var isSnapping = false
    /// A key's text is being inserted: its selection settles after the edit (`settleSelectionAfterEdit`).
    var isTyping = false
    /// The caret is being put inside a component's source on purpose (`openSource(at:)`).
    var isOpeningSource = false
    var isPasting = false
    /// A view the owner pins over the text's bottom edge (the iPhone's formatting bar): the
    /// caret is kept clear of it (`unobscuredContentRect`).
    public weak var pinnedBar: UIView?
    /// The selection or the text changed (the formatting bar's context group and undo follow it).
    public var onSelectionChange: (() -> Void)?
    /// The formatting bar is dragging the caret (`BitTextView+iOSBar`): where it began, the
    /// selection's fixed end while extending, and the loupe.
    var barDrag: BarDrag?
    var overlayLayoutPending = false
    /// Measured heights of `bit-view` embeds (plus padding), by the block's number (`EditorEngine.blockID`).
    var embedHeights: [Int: CGFloat] = [:]
    /// What was being read when a change from elsewhere landed above it (`restore(_:afterReplacing:withLength:)`).
    var heldAnchor: HeldAnchor?
    private let proxy = DelegateProxy()
    let tapHandler = TapHandler()
    private let pasteHandler = PasteHandler()
    let linkMenuHandler = LinkMenuHandler()
    let imageDrag = ImageDragHandler()
    var isApplying = false
    /// A change from elsewhere is going in (`applyExternalText`).
    var isApplyingExternal = false
    /// The next change renumbers its lists even with no line added or removed (an indent).
    var renumbersNextEdit = false
    var isRenumbering = false
    /// While the caret is in code: an English keyboard, and the one the person had before (`updateInputTraits`).
    var codeInputMode: UITextInputMode?
    var savedInputMode: UITextInputMode?
    /// Set for one reload: the keyboard to go back to.
    var restoringInputMode: UITextInputMode?
    /// Times UIKit changed a block's replacement and it was put back (`-BitShow blockundo` logs it; expected 0).
    @_spi(Checks) public internal(set) var replacementFixups = 0
    /// What UIKit made of the last replacement it changed.
    @_spi(Checks) public internal(set) var lastFixup: String?
    /// The selection before the change being handled (UIKit only tells after it changed).
    private var lastSelection = NSRange(location: 0, length: 0)

    /// Number of TextKit 1 fallbacks seen (must stay 0).
    @_spi(Checks) public internal(set) static var fallbackCount = 0

    public init(theme: EditorTheme = .iPhone) {
        let (container, engine) = Self.makeStack(theme: theme)
        self.engine = engine
        super.init(frame: .zero, textContainer: container)
        _ = KeyboardFrame.observer
        wireEngine()
        // The caret on an image's line shows its source and keeps the image, under it.
        engine.keepsRevealedBlocks = !Self.rendersAsBefore
        // Fragments keep what they drew across scroll steps (`FragmentSurfaces`); what changes how
        // they draw without making new ones lets go of it.
        FragmentSurfaces.install()
        engine.layoutDelegate.drawStateChanged = { FragmentSurfaces.invalidateOnMain() }
        // Light and dark change how fragments draw without making new ones.
        registerForTraitChanges(UITraitCollection.systemTraitsAffectingColorAppearance) { (view: BitTextView, _: UITraitCollection) in
            view.redrawOnScreenFragments()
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

    /// No AI in the editor.
    private func configureNoAI() {
        writingToolsBehavior = .none
        inlinePredictionType = .no
        grammarCheckingType = .no
        mathExpressionCompletionType = .no
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        // bit draws its own spelling marks (SpellingMarks): the system's can't be filtered
        // on UITextView, and they flag correct Korean and romanized names.
        // https://developer.apple.com/documentation/uikit/uitextinputtraits/spellcheckingtype
        spellCheckingType = .no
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

    /// Checked after every edit, in release builds too: UIKit has no fallback notification, and a
    /// view on TextKit 1 would draw and lay out with none of bit's fragments. A fallback is
    /// counted and reported once (a debug build stops on it).
    func assertTextKit2() {
        guard textLayoutManager == nil, !Self.reportedFallback else { return }
        Self.reportedFallback = true
        BitTextView.fallbackCount += 1
        Self.log.fault("BitTextView fell back to TextKit 1")
        assertionFailure("BitTextView fell back to TextKit 1")
    }
    private static var reportedFallback = false
    private static let log = Logger(subsystem: "dev.ij5.bit", category: "editor")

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
        holdReadingAnchor()
    }

    /// Set by what can move lines; the next layout pass places the views over the text.
    var linesMayHaveMoved = false
    /// Between TextKit's `WillLayout` and `DidLayout` of the viewport.
    var isInViewportLayout = false
    var viewportRedrawPending = false
    /// Whether the full overlay pass has run since the text was loaded.
    var overlaysSettled = false

    var isInLayoutPass = false
    /// How often the view was laid out and how often its viewport was (checks).
    @_spi(Checks) public internal(set) var layoutPasses = 0
    @_spi(Checks) public internal(set) var viewportLayouts = 0
    /// Called at the end of every viewport layout, with whether it ran inside this view's own layout pass (checks).
    @_spi(Checks) public var onViewportLayout: ((Bool) -> Void)?

    // MARK: - Text

    /// Replaces the whole text (opening a page) and goes to the top. Clears undo.
    /// `foldKey` (the page's id) keeps its folded headings on this device; nil keeps none.
    public func load(_ text: String, foldKey: String? = nil) {
        isLoading = true
        engine.foldKey = foldKey
        overlaysSettled = false
        closeCompletion()
        mathGhost.forget()
        embedHeights = [:]
        engine.load(text)
        selectedRange = NSRange(location: 0, length: 0)
        lastSelection = selectedRange
        undoManager?.removeAllActions()
        scrollToTop()
        isLoading = false
        scheduleSpelling(after: 0.6)
    }

    /// Full-height caret on an empty line; after the marker on an empty list item.
    override public func caretRect(for position: UITextPosition) -> CGRect {
        var r = super.caretRect(for: position)
        let offset = self.offset(from: beginningOfDocument, to: position)
        // An empty list item (`- ` and nothing after): the marker's last character is padded
        // with kern out to the text edge, but TextKit drops kern on a line's last character,
        // so the caret sat left of the bullet. Only a marker lies left of the head indent, and
        // the caret never stops inside one, so a caret there belongs at the text edge.
        let ns = textStorage.string as NSString
        if offset > 0, offset <= ns.length, ns.character(at: offset - 1) != 0x0A,
           let style = textStorage.attribute(.paragraphStyle, at: offset - 1, effectiveRange: nil) as? NSParagraphStyle,
           style.headIndent > style.firstLineHeadIndent {
            let edge = textContainerInset.left + textContainer.lineFragmentPadding + style.headIndent
            if r.minX < edge - 1 { r.origin.x = edge }
        }
        guard let h = engine.emptyLineCaretHeight(at: offset), h > r.height else { return r }
        return CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
    }

    /// "Go to top": `scrollRangeToVisible(0,0)` doesn't scroll back to
    /// the start on a TextKit 2 `UITextView` (27.3), so set the offset.
    public func scrollToTop(animated: Bool = false) {
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: animated)
    }

    /// Jumps land where the text really is: past the idle layout, positions are
    /// only estimates, so finish it first. Location 0 is "go to top" (the
    /// stock call doesn't scroll back to the start on TextKit 2).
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

    func textRange(_ r: Range<Int>) -> UITextRange? {
        guard let start = position(from: beginningOfDocument, offset: r.lowerBound),
              let end = position(from: start, offset: r.count) else { return nil }
        return textRange(from: start, to: end)
    }

    /// Undoing a command brings back what was selected before it (UIKit's undo selects
    /// what it put back, after the whole group has run). Redo registers this again for the next undo.
    private func restoreSelectionOnUndo(_ selection: NSRange) {
        undoManager?.registerUndo(withTarget: self) { view in
            guard view.undoManager?.isUndoing == true else { return }
            let text: String = view.text
            DispatchQueue.main.async {
                guard view.text == text, !view.hasComposition, NSMaxRange(selection) <= (text as NSString).length else { return }
                view.selectedRange = selection
            }
            view.undoManager?.registerUndo(withTarget: view) { $0.restoreSelectionOnUndo(selection) }
        }
    }

    /// Applies a command's edit through the undo-aware path.
    public func apply(_ edit: TextEdit) {
        guard !edit.isNoOp, let range = textRange(edit.range) else { return }
        // Registered before the text's own undo, so it runs after it.
        restoreSelectionOnUndo(selectedRange)
        isApplying = true
        replace(range, withText: edit.replacement)
        isApplying = false
        selectedRange = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
        textDidChange()
        revealSelection()
    }

    /// Brings the text to `newText` (a change made elsewhere) with one minimal
    /// replacement, so the caret and scroll position stay put.
    public func applyExternalText(_ newText: String) {
        guard let (range, replacement) = text.minimalEdit(to: newText), let r = textRange(range) else { return }
        let sel = Self.shiftedSelection(selectedRange, afterReplacing: NSRange(location: range.lowerBound, length: range.count),
                                        withLength: (replacement as NSString).length)
        let offset = contentOffset
        let anchor = readingAnchor()
        isApplying = true
        replace(r, withText: replacement)
        isApplying = false
        selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: 0)
        setContentOffset(offset, animated: false)
        isApplyingExternal = true
        textDidChange()
        isApplyingExternal = false
        // What is being read stays where it is on screen (a change above it moved it).
        restore(anchor, afterReplacing: NSRange(location: range.lowerBound, length: range.count), withLength: (replacement as NSString).length)
    }

    func textDidChange() {
        linesMayHaveMoved = true
        if !isResizingImage { deselectImage() }
        if !isTyping { settleSelectionAfterEdit(typed: false) }
        flushStyles()
        if !isLoading { callbacks.textChanged?() }
        updateCompletion(textChanged: true)
        onSelectionChange?()
        scheduleSpelling()
        renumberAfterEdit()
    }

    fileprivate func selectionDidChange() {
        guard !isSnapping else { return }
        if tapHandler.lastTouchWasTap() { deselectImage() }
        defer { lastSelection = selectedRange }
        // UIKit has already moved the selection: put it where the rules allow (a caret never
        // rests in source that isn't shown; a range takes components whole).
        let dragging = trackSelectionGesture()
        if normalizesSelection, selectedRange.length > 0, isTripleTap(),
           let line = EditCommands.lineText(document: engine.document, rules: engine.selectionRules, at: selectedRange.location) {
            // A triple-tap on one line: its text, without its block marker (Select Line takes that too).
            let l = engine.document.lines[engine.document.lineIndex(containing: selectedRange.location)]
            if selectedRange.location <= l.start, NSMaxRange(selectedRange) >= l.end, NSMaxRange(selectedRange) <= l.fullEnd {
                isSnapping = true
                selectedRange = NSRange(location: line.lowerBound, length: line.count)
                isSnapping = false
            }
        }
        if normalizesSelection {
            let move: SelectionRules.Move = dragging && selectedRange.length == 0 ? .drag : tapHandler.lastTouchWasTap() ? .pointer : .other
            let to = normalizedSelection(selectedRange, from: lastSelection, move: move)
            if to != selectedRange {
                isSnapping = true
                selectedRange = to
                isSnapping = false
            }
        }
        flushStyles()
        updateFoldMarks()
        if !dragging { updateInputTraits() }
        updateCompletion(textChanged: false)
        showSpellingMenuIfTapped()
        onSelectionChange?()
    }

    // MARK: - Selection gestures

    /// Whether the selection change comes from the text's own triple-tap (a paragraph).
    private func isTripleTap() -> Bool {
        gestureRecognizers?.contains { g in
            guard let tap = g as? UITapGestureRecognizer, tap.numberOfTapsRequired == 3 else { return false }
            return tap.state == .ended
        } ?? false
    }

    /// The space bar or a trackpad is dragging the caret (`beginFloatingCursor` to `endFloatingCursor`).
    private var floatingCursor = false

    /// Whether a finger is dragging the caret or a selection handle. While it does, marks and
    /// sources keep the state they had (`EditorEngine.revealFrozen`); the styles flush once
    /// when it lifts. A loupe or handle drag is one of the text view's own long-press or pan
    /// recognizers, down.
    private func trackSelectionGesture() -> Bool {
        guard !floatingCursor else { return true }
        let active = gestureRecognizers?.first { g in
            (g.state == .began || g.state == .changed) && g !== panGestureRecognizer
                && (g is UILongPressGestureRecognizer || g is UIPanGestureRecognizer)
        }
        guard let active else {
            engine.revealFrozen = false
            return false
        }
        // Adding the same target twice is ignored.
        active.addTarget(self, action: #selector(selectionGestureMoved(_:)))
        engine.revealFrozen = true
        return true
    }

    @objc private func selectionGestureMoved(_ g: UIGestureRecognizer) {
        guard g.state == .ended || g.state == .cancelled || g.state == .failed else { return }
        selectionGestureEnded()
    }

    private func selectionGestureEnded() {
        guard engine.revealFrozen, !floatingCursor else { return }
        engine.revealFrozen = false
        selectionDidChange()
    }

    override public func beginFloatingCursor(at point: CGPoint) {
        floatingCursor = true
        engine.revealFrozen = true
        super.beginFloatingCursor(at: point)
    }

    override public func endFloatingCursor() {
        super.endFloatingCursor()
        floatingCursor = false
        selectionGestureEnded()
    }

    /// The formatting bar drags the caret as the space bar does: reveals hold until it lifts.
    func beginBarFloatingCursor() {
        floatingCursor = true
        engine.revealFrozen = true
    }

    func endBarFloatingCursor() {
        floatingCursor = false
        selectionGestureEnded()
    }

    // MARK: - Marked text (IME)

    override public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        // The first keystroke of a composition on a selected component: it starts the paragraph below.
        // Over a whole bold word: the composition goes on inside its marks.
        if markedTextRange == nil, !typeOnUnit(nil) { _ = typeOverSpan(nil) }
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
        if !isPasting, typeOnUnit(text) || markedTextRange == nil && applyTypingRule(text) || typeOverSpan(text) { return }
        let wasComposing = markedTextRange != nil
        isTyping = true
        super.insertText(text)
        isTyping = false
        compositionDidEnd(force: false)
        settleSelectionAfterEdit(typed: true)
        // The keyboard's own smart punctuation is off (it can't tell code from prose): bit's.
        if !isPasting, !wasComposing { applySmartPunctuation(text, options: Self.punctuation) }
    }

    /// Smart quotes, dashes and `...`, as the remembered choices say (on unless turned off).
    static var punctuation: TypingRules.Punctuation {
        var options: TypingRules.Punctuation = []
        if TextPreferences.value(TextPreferences.quotes) { options.insert(.quotes) }
        if TextPreferences.value(TextPreferences.dashes) { options.formUnion([.dashes, .ellipsis]) }
        return options
    }

    /// While the caret is in code: an English keyboard (`updateInputTraits`).
    override public var textInputMode: UITextInputMode? {
        restoringInputMode ?? codeInputMode ?? super.textInputMode
    }

    // MARK: - Where you are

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
    /// The top of what is on screen (under the bars), in the view's coordinates.
    var visibleTop: CGFloat { bounds.minY + adjustedContentInset.top }
    func scrollTop(to y: CGFloat) {
        let maxY = max(-adjustedContentInset.top, contentSize.height - bounds.height + adjustedContentInset.bottom)
        let target = min(max(y - adjustedContentInset.top, -adjustedContentInset.top), maxY)
        if abs(target - contentOffset.y) > 0.5 { setContentOffset(CGPoint(x: contentOffset.x, y: target), animated: false) }
    }
    var isEditingText: Bool { isFirstResponder }
    var hasComposition: Bool { markedTextRange != nil }
    func focusText() { _ = becomeFirstResponder() }

    /// Has `fragment` drawn again: its views are marked (`FragmentSurfaces.redraw(_:)`), with its
    /// layout left alone. With the hook off, UIKit has no call that marks one fragment's view, so
    /// its layout is invalidated (`invalidateLayout(for:)`, the documented way to say a fragment
    /// changed): the next viewport layout lays it out and draws it, now if it is on screen.
    func redrawFragment(_ fragment: NSTextLayoutFragment) -> Bool {
        if FragmentSurfaces.isOn {
            FragmentSurfaces.redraw(fragment)
            return true
        }
        guard let tlm = textLayoutManager else { return false }
        tlm.invalidateLayout(for: fragment.rangeInElement)
        if isOnScreen(fragment) { setNeedsViewportRedraw() }
        return true
    }

    /// Every fragment on screen draws again (light and dark, back in a window, the spelling marks
    /// shown or hidden): their layout is invalidated and the viewport laid out again.
    func redrawOnScreenFragments() {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager, engine.storage.length > 0 else { return }
        let origin = textOrigin
        let top = CGPoint(x: 0, y: max(0, bounds.minY - origin.y))
        let bottom = CGPoint(x: 0, y: max(0, bounds.maxY - origin.y))
        guard let first = tlm.textLayoutFragment(for: top)?.rangeInElement.location ?? Optional(cm.documentRange.location),
              let last = tlm.textLayoutFragment(for: bottom)?.rangeInElement.endLocation ?? Optional(cm.documentRange.endLocation),
              let range = NSTextRange(location: first, end: last) else { return }
        FragmentSurfaces.invalidate()
        tlm.invalidateLayout(for: range)
        setNeedsViewportRedraw()
    }

    /// A viewport layout now, or right after the one that is running (it would re-enter it).
    private func setNeedsViewportRedraw() {
        guard isInViewportLayout else {
            textLayoutManager?.textViewportLayoutController.layoutViewport()
            return
        }
        guard !viewportRedrawPending else { return }
        viewportRedrawPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.viewportRedrawPending = false
            self.textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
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
            owner?.updateFoldMarks()
            owner?.setSpellingVisible(true)
        }
        func textViewDidEndEditing(_ textView: UITextView) {
            owner?.closeCompletion()
            owner?.updateMathGhost()
            owner?.flushStyles()
            owner?.updateFoldMarks()
            owner?.setSpellingVisible(false)
        }
        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
            owner?.shouldChange(in: range, replacement: text) ?? true
        }
        /// The edit menu gets bit's markdown formats (best-in-class p935): a
        /// Format submenu that stays open while you pick, after the system's actions.
        func textView(_ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard let owner, owner.isEditable else { return nil }
            let unit = owner.unitEditActions()
            if !unit.isEmpty { return UIMenu(children: unit) }
            var formats: [UIMenuElement] = [
                UIAction(title: "Bold", image: UIImage(systemName: "bold")) { [weak owner] _ in owner?.toggleBoldface(nil) },
                UIAction(title: "Italic", image: UIImage(systemName: "italic")) { [weak owner] _ in owner?.toggleItalics(nil) },
                UIAction(title: "Code", image: UIImage(systemName: "chevron.left.forwardslash.chevron.right")) { [weak owner] _ in
                    owner?.formatCode()
                },
                UIAction(title: "Link to Page", image: UIImage(systemName: "link")) { [weak owner] _ in owner?.insertPageLink() },
                UIAction(title: "Link to Section", image: UIImage(systemName: "number")) { [weak owner] _ in
                    owner?.named("Link to Section") { owner?.startSectionLink() }
                },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Heading", image: UIImage(systemName: "textformat.size")) { [weak owner] _ in owner?.formatHeading() },
                    UIAction(title: "Task", image: UIImage(systemName: "checkmark.square")) { [weak owner] _ in owner?.formatTask() },
                ]),
            ]
            // Several lines selected: one list, or a table (pull, never automatic).
            if owner.selectsSeveralLines {
                formats.append(UIMenu(options: .displayInline, children: [
                    UIAction(title: "Make List", image: UIImage(systemName: "list.bullet")) { [weak owner] _ in owner?.makeList(.bullets) },
                    UIAction(title: "Make Tasks", image: UIImage(systemName: "checklist")) { [weak owner] _ in owner?.makeList(.tasks) },
                    UIAction(title: "Make Numbered List", image: UIImage(systemName: "list.number")) { [weak owner] _ in owner?.makeList(.numbered) },
                    UIAction(title: "Make Table", image: UIImage(systemName: "tablecells")) { [weak owner] _ in owner?.makeTable() },
                ]))
            }
            let format = UIMenu(title: "Format", image: UIImage(systemName: "bold.italic.underline"), options: [], children: formats)
            // Selecting by structure: a selection grows a step (word, span, line, block, section).
            var select: [UIMenuElement] = []
            if range.length > 0 {
                select.append(UIAction(title: "Expand Selection", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { [weak owner] _ in
                    owner?.expandSelection()
                })
            }
            select.append(UIAction(title: "Select Line", image: UIImage(systemName: "text.line.first.and.arrowtriangle.forward")) { [weak owner] _ in
                owner?.selectLine()
            })
            select.append(UIAction(title: "Select Paragraph", image: UIImage(systemName: "text.justify.left")) { [weak owner] _ in
                owner?.selectParagraph()
            })
            // The selection names a page: Link to ‹Title› leads.
            var lead: [UIMenuElement] = []
            if range.length > 0, let (title, edit) = owner.selectionPageLink {
                lead.append(UIAction(title: "Link to “\(title)”", image: UIImage(systemName: "link")) { [weak owner] _ in
                    owner?.named("Link to Page") { owner?.apply(edit) }
                })
            }
            return UIMenu(children: lead + suggestedActions + [UIMenu(options: .displayInline, children: select), format])
        }
    }

    /// A tap recognizer that only begins on a link, date chip, checkbox or
    /// attachment. The text view's own taps wait for it to fail, so those taps
    /// don't move the caret or bring up the keyboard.
    /// Pastes and drops of `.md` files go through the shared
    /// `callbacks.importMarkdownFiles`, as on the Mac; everything else as UIKit does it.
    final class PasteHandler: NSObject, UITextPasteDelegate {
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

    final class TapHandler: NSObject, UIGestureRecognizerDelegate {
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

    // MARK: - State of the features in the other BitTextView+iOS files

    var tableGrids: [BitTableGrid] = []
    var tableGridIDs: [Int?] = []
    /// Set while a table cell field resigns (see `BitTableGrid.onFieldResigning`).
    var refusesFocus = false
    /// Made by the app (it owns the data): a compact view of a collection for a
    /// `bit-view` block, and its height at a width.
    public var makeEmbed: ((_ collectionId: String, _ view: String?) -> UIView & EmbedView)?
    var embedViews: [UIView & EmbedView] = []
    var embedViewIDs: [Int?] = []
    var isSyncingEmbeds = false
    /// UIKit can't take extra results into its own checker, so bit's Korean
    /// checks are its own marks: checked when typing pauses, only for lines
    /// that changed, drawn as the system's red dotted underline. A tap on one
    /// opens its fixes, Ignore and Learn Spelling.
    let spelling = SpellingMarks()
    var spellingTimer: Timer?
    lazy var spellingMenu = UIEditMenuInteraction(delegate: spellingMenuDelegate)
    let spellingMenuDelegate = SpellingMenuDelegate()
    var menuIssue: (range: NSRange, issue: KoreanCheck.Issue)?
    var undoObservers: [NSObjectProtocol] = []
    /// The image a tap selected: an outline, a corner handle that resizes a
    /// single image (snapping to 25 / 50 / 75 / 100 % of the column and its own
    /// width, a light tap on each snap), and its edit menu (Open, Add Caption,
    /// Reset Size). A tap on it again opens it; a tap elsewhere or an edit lets go.
    internal(set) var selectedImage: ImageHit?
    let imageOutline = UIView()
    let imageHandle = UIView()
    var isResizingImage = false
    var resizeStart: CGRect = .zero
    var resizeWidth: CGFloat = 0
    lazy var imageMenu = UIEditMenuInteraction(delegate: imageMenuDelegate)
    let imageMenuDelegate = ImageMenuDelegate()
    var installedTouchInteractions = false

    /// Touch and hold a page link: the app's menu for it (a preview of the
    /// page, at the heading for a heading link; Open, Copy Link), ending in the
    /// `edit` action it is handed (Edit Link). Committing the preview opens the
    /// link as a tap does.
    public var linkMenu: ((_ pageId: String, _ heading: String?, _ edit: UIAction) -> UIContextMenuConfiguration?)?

    /// A view laid over the space after the title (the properties grid).
    /// Set `titleAccessoryHeight` to its height to make the room.
    public var titleAccessory: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleAccessory { addSubview(titleAccessory) }
            setNeedsOverlayLayout()
        }
    }
}
#endif
