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
}

/// The iPhone editor: a stock `UITextView` on TextKit 2 with live preview.
///
/// UIKit has no TextKit 1 fallback notification, so the guard is an override of
/// `layoutManager` (accessing it is what triggers the fallback) plus a check that
/// `textLayoutManager` is still there after every edit.
public final class BitTextView: UITextView {

    public let engine: EditorEngine
    public let fullLayout = FullLayoutScheduler()
    public var callbacks = BitTextViewCallbacks()
    /// Undo of its own (journal days, M5): reusing a view for another day
    /// clears only its history, never the window's or another day's.
    public var ownsUndo = false { didSet { ownUndo = ownsUndo ? UndoManager() : nil } }
    private var ownUndo: UndoManager?
    override public var undoManager: UndoManager? { ownUndo ?? super.undoManager }
    public weak var completionDelegate: BitTextViewCompletionDelegate?
    /// Lay out the whole document after load in idle chunks (M0-4). Benchmarks turn it off.
    public var automaticFullLayout = true

    private let layoutDelegate = BitTextLayoutDelegate()
    private let proxy = DelegateProxy()
    private let tapHandler = TapHandler()
    private var composing = false
    private var completionActive = false
    private var isLoading = false
    private var isApplying = false
    private var isSnapping = false
    private var lastCaret = 0

    /// Number of TextKit 1 fallbacks seen (must stay 0).
    public private(set) static var fallbackCount = 0

    public init(theme: EditorTheme = .iPhone) {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container
        engine = EditorEngine(storage: contentStorage.textStorage!, theme: theme)
        super.init(frame: .zero, textContainer: container)
        layoutManager.delegate = layoutDelegate
        engine.isComposing = { [unowned self] in composing || markedTextRange != nil }
        engine.onFullRestyle = { [unowned self] in
            if automaticFullLayout { fullLayout.start(textLayoutManager) }
        }
        engine.onTablesChanged = { [unowned self] in setNeedsTableLayout() }
        engine.embedHeight = { [unowned self] block in embedHeight(block) }
        fullLayout.viewDidComplete = { [weak self] in
            // The content size is the estimate until the viewport lays out again.
            self?.textLayoutManager?.textViewportLayoutController.layoutViewport()
            self?.setNeedsLayout()
        }
        proxy.owner = self
        delegate = proxy
        tapHandler.install(on: self)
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
        textContainerInset = UIEdgeInsets(top: 12, left: 20, bottom: 48, right: 20)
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

    public var isOnTextKit2: Bool { textLayoutManager != nil && BitTextView.fallbackCount == 0 }

    private func assertTextKit2() {
        #if DEBUG
        assert(textLayoutManager != nil, "BitTextView fell back to TextKit 1")
        #endif
    }

    override public var bounds: CGRect {
        didSet {
            // A new width rewraps everything: lay it all out again.
            if oldValue.width != bounds.width, automaticFullLayout, !text.isEmpty, fullLayout.isComplete {
                fullLayout.start(textLayoutManager)
            }
        }
    }

    // MARK: - Text

    /// Replaces the whole text (opening a page) and goes to the top. Clears undo.
    public func load(_ text: String) {
        isLoading = true
        closeCompletion()
        engine.load(text)
        selectedRange = NSRange(location: 0, length: 0)
        lastCaret = 0
        undoManager?.removeAllActions()
        scrollToTop()
        isLoading = false
        scheduleSpelling(after: 0.6)
    }

    /// "Go to top" (M0-14): `scrollRangeToVisible(0,0)` doesn't scroll back to
    /// the start on a TextKit 2 `UITextView` (27.3), so set the offset.
    /// Full-height caret on an empty line (M2-30).
    override public func caretRect(for position: UITextPosition) -> CGRect {
        let r = super.caretRect(for: position)
        let offset = self.offset(from: beginningOfDocument, to: position)
        guard let h = engine.emptyLineCaretHeight(at: offset), h > r.height else { return r }
        return CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h)
    }

    public func scrollToTop(animated: Bool = false) {
        setContentOffset(CGPoint(x: 0, y: -adjustedContentInset.top), animated: animated)
    }

    /// Jumps land where the text really is: past the idle layout, positions are
    /// only estimates, so finish it first. Location 0 is "go to top" (M0-14:
    /// the stock call doesn't scroll back to the start on TextKit 2).
    override public func scrollRangeToVisible(_ range: NSRange) {
        if range.location == 0 && range.length == 0 {
            scrollToTop()
            return
        }
        if NSMaxRange(range) > fullLayout.laidOutOffset {
            fullLayout.finishNow()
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
        var sel = selectedRange
        let delta = (replacement as NSString).length - range.count
        if sel.location >= range.upperBound { sel.location += delta }
        else if sel.location > range.lowerBound { sel.location = range.lowerBound + (replacement as NSString).length; sel.length = 0 }
        let offset = contentOffset
        isApplying = true
        replace(r, withText: replacement)
        isApplying = false
        selectedRange = NSRange(location: min(sel.location, (text as NSString).length), length: 0)
        setContentOffset(offset, animated: false)
        textDidChange()
    }

    fileprivate func textDidChange() {
        flushStyles()
        if !isLoading { callbacks.textChanged?() }
        updateCompletion(textChanged: true)
        scheduleSpelling()
    }

    fileprivate func selectionDidChange() {
        let before = lastCaret
        snapCaret()
        snapOutOfTable(from: before)
        adjustTappedCaret()
        flushStyles()
        updateCompletion(textChanged: false)
        showSpellingMenuIfTapped()
    }

    // MARK: - Tables (D8)

    private var tableGrids: [BitTableGrid] = []
    /// Set while a table cell field resigns (see `BitTableGrid.onFieldResigning`).
    private var refusesFocus = false

    override public func becomeFirstResponder() -> Bool {
        refusesFocus ? false : super.becomeFirstResponder()
    }
    private var tableLayoutPending = false

    private func setNeedsTableLayout() {
        guard !tableLayoutPending else { return }
        tableLayoutPending = true
        DispatchQueue.main.async { [weak self] in
            self?.tableLayoutPending = false
            self?.layoutTables()
        }
    }

    override public func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        super.textViewportLayoutControllerDidLayout(controller)
        setNeedsTableLayout()
    }

    /// A view laid over the space after the title (the properties grid, M4).
    /// Set `engine.titleAccessoryHeight` to its height to make the room.
    public var titleAccessory: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let titleAccessory { addSubview(titleAccessory) }
            setNeedsTableLayout()
        }
    }

    private func layoutTitleAccessory() {
        guard let accessory = titleAccessory, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        let gap = engine.titleAccessoryHeight
        accessory.isHidden = gap < 1 || engine.document.lines.count < 2
        guard !accessory.isHidden else { return }
        let second = engine.document.lines[1].start
        guard let location = cm.location(cm.documentRange.location, offsetBy: second),
              let fragment = tlm.textLayoutFragment(for: location) else { return }
        let spacing = (engine.theme.bodySize * 0.6).rounded()
        let frame = CGRect(x: textContainerInset.left, y: textContainerInset.top + fragment.layoutFragmentFrame.minY - gap - spacing / 2,
                           width: bounds.width - textContainerInset.left - textContainerInset.right, height: gap)
        if accessory.frame != frame { accessory.frame = frame }
    }

    private func layoutTables() {
        layoutTitleAccessory()
        layoutEmbeds()
        let shown = engine.shownTables
        while tableGrids.count > shown.count { tableGrids.removeLast().removeFromSuperview() }
        guard !shown.isEmpty, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        for (n, block) in shown.enumerated() {
            let grid: BitTableGrid
            if n < tableGrids.count {
                grid = tableGrids[n]
                grid.update(table: block.table, theme: engine.theme)
            } else {
                grid = BitTableGrid(table: block.table, theme: engine.theme)
                addSubview(grid)
                tableGrids.append(grid)
            }
            grid.onChange = { [weak self] t in self?.replaceTable(at: n, with: t) }
            grid.onDelete = { [weak self] in self?.deleteTable(at: n) }
            grid.onFieldResigning = { [weak self] on in self?.refusesFocus = on }
            grid.onReveal = { [weak self, weak grid] rect in
                guard let self, let grid else { return }
                self.scrollRectToVisible(grid.convert(rect, to: self), animated: true)
            }
            grid.onEdit = { [weak self, weak grid] in
                guard let self, let grid else { return }
                // The grid's table, not `block.table`: a cell edit may have just landed.
                self.callbacks.editTable?(grid.table) { [weak self] t in self?.replaceTable(at: n, with: t) }
            }
            guard let location = cm.location(cm.documentRange.location, offsetBy: block.range.lowerBound),
                  let fragment = tlm.textLayoutFragment(for: location) else { continue }
            let f = fragment.layoutFragmentFrame
            let frame = CGRect(x: 0, y: textContainerInset.top + f.minY, width: bounds.width,
                               height: engine.theme.tableHeight(rows: block.table.rows.count))
            if grid.frame != frame { grid.frame = frame }
            grid.margins = (textContainerInset.left, textContainerInset.right)
        }
    }

    // MARK: - Collection views in the text (M4)

    /// Made by the app (it owns the data): a compact view of a collection for a
    /// `bit-view` block, and its height at a width.
    public var makeEmbed: ((_ collectionId: String, _ view: String?) -> UIView & EmbedView)?
    private var embedViews: [UIView & EmbedView] = []
    private var embedHeights: [String: CGFloat] = [:]

    private func layoutEmbeds() {
        let blocks = engine.embeds
        while embedViews.count > blocks.count { embedViews.removeLast().removeFromSuperview() }
        guard !blocks.isEmpty, let make = makeEmbed, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        let width = bounds.width - textContainerInset.left - textContainerInset.right
        for (n, block) in blocks.enumerated() {
            let key = "\(block.collectionId)|\(block.view ?? "")"
            let v: UIView & EmbedView
            if n < embedViews.count, embedViews[n].embedKey == key { v = embedViews[n] } else {
                v = make(block.collectionId, block.view)
                if n < embedViews.count { embedViews[n].removeFromSuperview(); embedViews[n] = v } else { embedViews.append(v) }
                addSubview(v)
            }
            v.onHeightChange = { [weak self, weak v] in
                guard let self, let v else { return }
                let h = v.fittingHeight(width: width) + 12
                if abs((self.embedHeights[key] ?? 0) - h) > 0.5 {
                    self.embedHeights[key] = h
                    self.engine.invalidateEmbeds()
                }
            }
            if embedHeights[key] == nil { v.onHeightChange?() }
            guard let location = cm.location(cm.documentRange.location, offsetBy: block.range.lowerBound),
                  let fragment = tlm.textLayoutFragment(for: location) else { continue }
            let f = fragment.layoutFragmentFrame
            let frame = CGRect(x: 0, y: textContainerInset.top + f.minY + 6, width: bounds.width,
                               height: max(40, (embedHeights[key] ?? 120) - 12))
            if v.frame != frame { v.frame = frame }
            v.sideMargins = (textContainerInset.left, textContainerInset.right)
        }
    }

    private func embedHeight(_ block: EditorEngine.EmbedBlock) -> CGFloat {
        embedHeights["\(block.collectionId)|\(block.view ?? "")"] ?? 120
    }

    /// Taps and presses on a table belong to the table; scrolling still passes through.
    override public func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g.view === self, !(g is UIPanGestureRecognizer),
           tableGrids.contains(where: { !$0.isHidden && $0.frame.contains(g.location(in: self)) }) {
            return false
        }
        return super.gestureRecognizerShouldBegin(g)
    }

    /// A change from the grid or the edit sheet: one undoable text edit of the
    /// table's lines; the caret and scroll position stay.
    private func replaceTable(at n: Int, with table: PipeTable) {
        let shown = engine.shownTables
        guard n < shown.count else { return }
        let r = shown[n].range
        replaceTextDirectly(NSRange(location: r.lowerBound, length: r.count), with: table.markdown(), actionName: "Edit Table")
    }

    private func deleteTable(at n: Int) {
        let shown = engine.shownTables
        guard n < shown.count else { return }
        let r = shown[n].range
        let length = (text as NSString).length
        let range = r.upperBound < length ? NSRange(location: r.lowerBound, length: r.count + 1)
                                          : NSRange(location: max(0, r.lowerBound - 1), length: r.count + (r.lowerBound > 0 ? 1 : 0))
        replaceTextDirectly(range, with: "", actionName: "Delete Table")
    }

    /// Edits the storage directly, with our own undo. UIKit's
    /// `replace(_:withText:)` on a view that isn't first responder (the table
    /// sheet has the focus) turned `---` into em dashes, whatever the
    /// text view's smart-dash setting says.
    private func replaceTextDirectly(_ range: NSRange, with replacement: String, actionName: String) {
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return }
        let old = ns.substring(with: range)
        guard old != replacement else { return }
        var sel = selectedRange
        let delta = (replacement as NSString).length - range.length
        if sel.location >= NSMaxRange(range) { sel.location += delta } else if sel.location > range.location { sel = NSRange(location: range.location, length: 0) }
        let offset = contentOffset
        isApplying = true
        engine.storage.replaceCharacters(in: range, with: replacement)
        isApplying = false
        selectedRange = sel
        setContentOffset(offset, animated: false)
        textDidChange()
        undoManager?.registerUndo(withTarget: self) { tv in
            tv.replaceTextDirectly(NSRange(location: range.location, length: (replacement as NSString).length), with: old, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }

    // MARK: - Korean spelling marks (M3-1)

    /// UIKit can't take extra results into its own checker, so bit's Korean
    /// checks are its own marks: checked when typing pauses, only for lines
    /// that changed, drawn as the system's red dotted underline. A tap on one
    /// opens its fixes, Ignore and Learn Spelling.
    public let spelling = SpellingMarks()
    private var spellingTimer: Timer?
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
        guard let lines = engine.takeSpellDirtyLines(maxLines: 150) else { return }
        engine.restyleLines(spelling.check(engine, lines: lines))
        if engine.spellDirty != nil { scheduleSpelling(after: 0.05) }   // a long page: the rest in small passes
    }

    /// The issue under a caret placed by a tap, if any.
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
            UIAction(title: fix) { [weak self] _ in
                guard let self, NSMaxRange(range) <= self.engine.storage.length,
                      (self.engine.storage.string as NSString).substring(with: range) == issue.text else { return }
                let after = range.location + (fix as NSString).length
                self.apply(TextEdit(range: range.location..<NSMaxRange(range), replacement: fix, selection: after..<after))
            }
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
        guard layoutDelegate.showsSpelling != on else { return }
        layoutDelegate.showsSpelling = on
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

    /// A text-view-relative rect for a range (TextKit 2 segments).
    func rect(for range: NSRange) -> CGRect? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let start = cm.location(cm.documentRange.location, offsetBy: range.location),
              let end = cm.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return nil }
        var result: CGRect?
        tlm.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            result = result.map { $0.union(frame) } ?? frame
            return true
        }
        return result.map { $0.offsetBy(dx: textContainerInset.left, dy: textContainerInset.top) }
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

    fileprivate func flushStyles() {
        assertTextKit2()
        let sel = selectedRange
        // Markers reveal only while editing.
        engine.flush(selection: isFirstResponder ? sel : nil)
        if sel.length == 0, !engine.isComposing() {
            let attributes = engine.typingAttributes(at: sel.location)
            typingAttributes = attributes
            // With no text, the caret takes the view's own font: give it the title's.
            if engine.storage.length == 0, let font = attributes[.font] as? UIFont, self.font != font { self.font = font }
        }
    }

    /// The caret never stops inside a table's hidden text (the grid and the sheet edit it).
    private func snapOutOfTable(from old: Int) {
        let sel = selectedRange
        guard !isSnapping, !isLoading, !isApplying, sel.length == 0, markedTextRange == nil,
              let snap = engine.tableSnap(from: old, to: sel.location) else { return }
        isSnapping = true
        defer { isSnapping = false }
        switch snap {
        case .move(let to):
            selectedRange = NSRange(location: to, length: 0)
            lastCaret = to
        case .appendLine:
            let end = (text as NSString).length
            apply(TextEdit(range: end..<end, replacement: "\n", selection: (end + 1)..<(end + 1)))
            lastCaret = end + 1
        }
    }

    /// A tap right after a bold word or a link puts the caret after the hidden marker.
    private func adjustTappedCaret() {
        let sel = selectedRange
        guard sel.length == 0, !isSnapping, !isLoading, !isApplying, markedTextRange == nil,
              tapHandler.lastTouchWasTap(),
              let to = EditCommands.tapCaret(sel.location, document: engine.document), to != sel.location else { return }
        isSnapping = true
        selectedRange = NSRange(location: to, length: 0)
        lastCaret = to
        isSnapping = false
    }

    /// The caret never seems stuck on the hidden `|p:id` of a link.
    private func snapCaret() {
        let sel = selectedRange
        defer { lastCaret = selectedRange.location }
        guard !isSnapping, !isLoading, sel.length == 0, markedTextRange == nil,
              let to = EditCommands.snapCaret(from: lastCaret, to: sel.location, document: engine.document,
                                              length: (text as NSString).length,
                                              hangingHeadings: engine.theme.hangsHeadingMarkers),
              to != sel.location else { return }
        isSnapping = true
        selectedRange = NSRange(location: to, length: 0)
        isSnapping = false
    }

    // MARK: - Completion

    private func updateCompletion(textChanged: Bool) {
        guard let delegate = completionDelegate, !isLoading else { return }
        let sel = selectedRange
        let trigger = sel.length == 0 && isFirstResponder ? engine.completionTrigger(caret: sel.location) : nil
        guard completionActive || (textChanged && trigger != nil) else { return }
        completionActive = trigger != nil
        delegate.textView(self, completionChanged: trigger)
    }

    public func closeCompletion() {
        guard completionActive else { return }
        completionActive = false
        completionDelegate?.textView(self, completionChanged: nil)
    }

    public var isCompleting: Bool { completionActive }

    // MARK: - Commands (PLAN §16.2)

    private var selection: Range<Int> { selectedRange.location..<(selectedRange.location + selectedRange.length) }

    /// Return: accept a completion, or continue a list.
    fileprivate func shouldChange(in range: NSRange, replacement: String) -> Bool {
        guard !isApplying, markedTextRange == nil, replacement == "\n" else { return true }
        if completionActive, let delegate = completionDelegate, delegate.textView(self, completionCommand: .accept) {
            return false
        }
        let sel = range.location..<(range.location + range.length)
        if let edit = EditCommands.newline(text: text as NSString, document: engine.document, selection: sel) {
            apply(edit)
            return false
        }
        return true
    }

    override public func deleteBackward() {
        // Backspace at the start of the line after a table would pull that line into it.
        if markedTextRange == nil, selectedRange.length == 0, engine.isTableEdge(selectedRange.location, deletingForward: false) { return }
        if markedTextRange == nil,
           let edit = EditCommands.deleteBackward(text: text as NSString, document: engine.document, selection: selection) {
            if !edit.isNoOp { apply(edit) }
            return
        }
        super.deleteBackward()
    }

    public func indent(outdent: Bool) {
        if let edit = EditCommands.indent(text: text as NSString, document: engine.document, selection: selection, outdent: outdent) {
            apply(edit)
        } else if !outdent {
            insertText("\t")
        }
    }

    /// ⌘B (also Edit menu ▸ Bold): markdown, not rich text.
    override public func toggleBoldface(_ sender: Any?) {
        apply(EditCommands.wrap(text: text as NSString, selection: selection, marker: "**"))
    }

    override public func toggleItalics(_ sender: Any?) {
        apply(EditCommands.wrap(text: text as NSString, selection: selection, marker: "*"))
    }

    override public func toggleUnderline(_ sender: Any?) {}

    /// ⌘K and the bar's `[[` button.
    @objc public func insertPageLink() {
        apply(EditCommands.link(text: text as NSString, selection: selection))
    }

    /// The bar's `@` button.
    @objc public func insertDateMarker() {
        let sel = selection
        let ns = text as NSString
        // `@` must start a word to trigger completion.
        let needsSpace = sel.lowerBound > 0 && LineParserAccess.isAlnum(ns.character(at: sel.lowerBound - 1))
        let insert = needsSpace ? " @" : "@"
        let caret = sel.lowerBound + (insert as NSString).length
        apply(TextEdit(range: sel, replacement: insert, selection: caret..<caret))
    }

    /// The bar's task button and ⇧⌘L.
    @objc public func formatTask() {
        if let edit = EditCommands.makeTask(text: text as NSString, document: engine.document, selection: selection) {
            apply(edit)
        }
    }

    /// The keyboard bar's `#` (none → H2 → H3 → none).
    @objc public func formatHeading() {
        if let edit = EditCommands.cycleHeading(text: text as NSString, document: engine.document, selection: selection) {
            apply(edit)
        }
    }

    override public var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(title: "Link", action: #selector(insertPageLink), input: "k", modifierFlags: .command),
            UIKeyCommand(title: "Task", action: #selector(formatTask), input: "l", modifierFlags: [.command, .shift]),
        ]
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

    /// Plain text only, with Windows line endings normalized (§16.2).
    override public func paste(_ sender: Any?) {
        if insertPastedAttachments() { return }
        guard let s = UIPasteboard.general.string else { return super.paste(sender) }
        // Line endings normalized, and Unicode NFC (decomposed Hangul from some apps).
        let clean = PageText.nfc(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        insertText(clean)
    }

    // MARK: - Attachments (M3)

    /// Images (and PDFs) on the pasteboard: stored as blobs, one line each.
    private func insertPastedAttachments() -> Bool {
        let pb = UIPasteboard.general
        guard let store = callbacks.storeAttachment, !pb.hasStrings || pb.hasImages else { return false }
        var items: [(Data, String, String?)] = []
        if let pdf = pb.data(forPasteboardType: UTType.pdf.identifier) { items.append((pdf, "application/pdf", nil)) }
        for image in pb.images ?? [] {
            // Photos as JPEG, anything with transparency as PNG.
            let alpha = image.cgImage.map { [.first, .last, .premultipliedFirst, .premultipliedLast].contains($0.alphaInfo) } ?? false
            if alpha, let png = image.pngData() { items.append((png, "image/png", nil)) }
            else if let jpg = image.jpegData(compressionQuality: 0.88) { items.append((jpg, "image/jpeg", nil)) }
        }
        guard !items.isEmpty else { return false }
        let at = selectedRange.location
        Task { @MainActor in
            var lines: [String] = []
            for (data, mime, name) in items { if let md = await store(data, mime, name) { lines.append(md) } }
            guard !lines.isEmpty else { return }
            apply(AttachmentInsert.edit(lines: lines, text: text as NSString, document: engine.document, caret: min(at, (text as NSString).length)))
        }
        return true
    }

    /// Inserts attachment lines picked elsewhere (the /image picker) at the caret.
    public func insertAttachmentLines(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        apply(AttachmentInsert.edit(lines: lines, text: text as NSString, document: engine.document, caret: min(selectedRange.location, (text as NSString).length)))
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width - textContainerInset.left - textContainerInset.right
        if w > 0, abs(engine.containerWidth - w) > 0.5 {
            engine.containerWidth = w
            BitLayoutFragment.bodySize = engine.theme.bodySize
            BitLayoutFragment.attachmentMaxHeight = engine.attachmentMaxHeight
        }
    }

    private func attachment(at point: CGPoint) -> String? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return nil }
        for b in engine.attachmentBlocks {
            guard engine.storage.attribute(.bitAttachments, at: b.range.lowerBound, effectiveRange: nil) != nil,
                  let loc = cm.location(cm.documentRange.location, offsetBy: b.range.lowerBound),
                  let f = tlm.textLayoutFragment(for: loc)?.layoutFragmentFrame else { continue }
            let local = CGPoint(x: point.x - textContainerInset.left, y: point.y - textContainerInset.top - f.minY)
            guard local.y >= 0, local.y <= f.height else { continue }
            if let src = engine.attachment(atBlockStartingAt: b.range.lowerBound, point: local) { return src }
        }
        return nil
    }

    // MARK: - Taps on links, dates and checkboxes

    fileprivate enum TapTarget { case page(String), date(String), task(line: Int), attachment(String) }

    fileprivate func tapTarget(at point: CGPoint) -> TapTarget? {
        if let src = attachment(at: point) { return .attachment(src) }
        guard !engine.document.lines.isEmpty, let pos = closestPosition(to: point) else { return nil }
        let offset = self.offset(from: beginningOfDocument, to: pos)
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: offset)]
        // Checkbox: the drawn box sits over the hidden `- [ ] ` slot.
        if case .task = line.style.block,
           let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }),
           let r = textRange((line.start + marker.range.lowerBound)..<(line.start + marker.range.upperBound)) {
            // The drawn box sits at the start of the slot; the rest of the slot is
            // the gap before the text, where a tap should place the caret.
            let slot = firstRect(for: r)
            let side = (slot.height * 0.7).rounded()
            let rect = CGRect(x: slot.minX - 6, y: slot.minY - 6, width: side + 12, height: slot.height + 12)
            if rect.contains(point), engine.storage.length > line.start + marker.range.lowerBound,
               engine.storage.attribute(.bitDecoration, at: line.start + marker.range.lowerBound, effectiveRange: nil) != nil {
                return .task(line: doc.lineIndex(containing: offset))
            }
        }
        guard let charRange = characterRange(at: point) else { return nil }
        let index = self.offset(from: beginningOfDocument, to: charRange.start)
        guard index < engine.storage.length else { return nil }
        // Only a tap on the glyphs counts (characterRange returns the nearest one).
        guard firstRect(for: charRange).insetBy(dx: -2, dy: -4).contains(point) else { return nil }
        if let link = engine.storage.attribute(.bitLink, at: index, effectiveRange: nil) as? String, link.hasPrefix("p:") {
            return .page(String(link.dropFirst(2)))
        }
        if let date = engine.storage.attribute(.bitDate, at: index, effectiveRange: nil) as? String {
            return .date(date)
        }
        return nil
    }

    fileprivate func handleTap(_ target: TapTarget) {
        switch target {
        case .page(let id): callbacks.openPage?(id)
        case .date(let iso): callbacks.openDate?(iso)
        case .attachment(let src): callbacks.openAttachment?(src)
        case .task(let line):
            guard let edit = EditCommands.toggleTask(text: text as NSString, document: engine.document, line: line) else { return }
            let keep = selectedRange
            let wasEditing = isFirstResponder
            apply(edit)
            selectedRange = keep
            if !wasEditing { flushStyles() }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    // MARK: - Marked text (IME)

    override public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        composing = true
        super.setMarkedText(markedText, selectedRange: selectedRange)
        if markedTextRange == nil {
            composing = false
            flushStyles()
        }
        updateCompletion(textChanged: true)
    }

    override public func unmarkText() {
        super.unmarkText()
        composing = false
        flushStyles()
    }

    override public func insertText(_ text: String) {
        super.insertText(text)
        if markedTextRange == nil {
            composing = false
            flushStyles()
        }
    }

    /// Internal delegate so the view styles itself.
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
                    guard let owner else { return }
                    owner.apply(EditCommands.wrap(text: owner.text as NSString, selection: owner.selection, marker: "`"))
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

    /// A tap recognizer that only begins on a link, date chip or checkbox. The
    /// text view's own taps wait for it to fail, so those taps don't move the
    /// caret or bring up the keyboard.
    private final class TapHandler: NSObject, UIGestureRecognizerDelegate {
        weak var view: BitTextView?
        let recognizer = UITapGestureRecognizer()
        private var pending: TapTarget?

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
            return true
        }

        @objc private func tapped() {
            guard let target = pending else { return }
            pending = nil
            view?.handleTap(target)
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

/// Character classes the editor needs from the parser.
enum LineParserAccess {
    static func isAlnum(_ c: UInt16) -> Bool {
        guard let s = Unicode.Scalar(c) else { return false }
        return s.properties.isAlphabetic || s.properties.numericType != nil
    }
}
#endif
