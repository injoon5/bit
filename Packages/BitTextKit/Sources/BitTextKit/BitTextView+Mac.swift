#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import BitKit

/// The Mac editor: a stock `NSTextView` on TextKit 2 with live preview.
///
/// Guardrails:
/// - TextKit 1 fallback is a debug assertion (`willSwitchToNSLayoutManagerNotification`).
/// - No restyling while marked text (Korean IME) is active; see `EditorEngine.flush`.
/// - AI is off: Writing Tools, inline predictions, grammar checking.
public final class BitTextView: NSTextView, NSTextViewDelegate, NSGestureRecognizerDelegate {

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
    private var composing = false
    private var fallbackObserver: NSObjectProtocol?
    private var completionActive = false
    private var isLoading = false
    private var isSnapping = false
    private var isApplyingExternal = false

    /// Number of TextKit 1 fallbacks seen (must stay 0).
    public private(set) static var fallbackCount = 0

    public init(theme: EditorTheme = .mac) {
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
        engine.isComposing = { [unowned self] in composing || hasMarkedText() }
        engine.onFullRestyle = { [unowned self] in
            if automaticFullLayout { fullLayout.start(textLayoutManager) }
        }
        engine.onTablesChanged = { [unowned self] in setNeedsTableLayout() }
        engine.embedHeight = { [unowned self] block in embedHeight(block) }
        fullLayout.viewDidComplete = { [weak self] in
            // The height is the estimate until the viewport lays out again.
            self?.textLayoutManager?.textViewportLayoutController.layoutViewport()
            self?.needsLayout = true
        }
        configure()
        installFallbackGuard()
        delegate = self
        installAttachmentClicks()
    }

    private var attachmentClick: NSClickGestureRecognizer?

    public func gestureRecognizerShouldBegin(_ g: NSGestureRecognizer) -> Bool {
        guard g === attachmentClick else { return true }
        return attachment(at: g.location(in: self)) != nil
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
        textContainerInset = NSSize(width: 24, height: 36)
        // Selection paints a background only. The default also recolors the
        // selected text, which made hidden (clear) markers show up as soon as
        // a selection covered them.
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        // Links keep the editor's own styling; only the cursor changes.
        linkTextAttributes = [.cursor: NSCursor.pointingHand]
    }

    /// PLAN §0.6: no AI in the editor. There is no global switch, so every view does this.
    private func configureNoAI() {
        writingToolsBehavior = .none
        inlinePredictionType = .no
        isGrammarCheckingEnabled = false
        isAutomaticTextCompletionEnabled = false
        // bit stores raw markdown: no smart substitutions either.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        smartInsertDeleteEnabled = false
        isContinuousSpellCheckingEnabled = true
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
    public var isOnTextKit2: Bool { textLayoutManager != nil && BitTextView.fallbackCount == 0 }

    // MARK: - Layout: a centered text column

    override public func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        updateColumnInsets()
        // A new width rewraps everything: lay it all out again.
        if widthChanged, automaticFullLayout, !isLoading, !string.isEmpty, fullLayout.isComplete {
            fullLayout.start(textLayoutManager)
        }
    }

    public func updateColumnInsets() {
        let theme = engine.theme
        engine.containerWidth = theme.width.columnWidth
        BitLayoutFragment.bodySize = theme.bodySize
        BitLayoutFragment.attachmentMaxHeight = engine.attachmentMaxHeight
        // The container is exactly the column. The inset leaves room on the
        // left for heading markers, which hang outside it.
        let column = theme.width.columnWidth
        let side = max(16 + theme.hangMargin, ((bounds.width - column) / 2).rounded())
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: textContainerInset.height)
        }
    }

    // MARK: - Text

    /// Replaces the whole text (opening a page). Clears undo.
    public func load(_ text: String) {
        isLoading = true
        closeCompletion()
        engine.load(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        undoManager?.removeAllActions()
        isLoading = false
    }

    /// Applies a command's edit through the undo-aware path.
    public func apply(_ edit: TextEdit) {
        guard !edit.isNoOp else { return }
        let range = NSRange(location: edit.range.lowerBound, length: edit.range.count)
        guard shouldChangeText(in: range, replacementString: edit.replacement) else { return }
        textStorage?.replaceCharacters(in: range, with: edit.replacement)
        didChangeText()
        setSelectedRange(NSRange(location: edit.selection.lowerBound, length: edit.selection.count))
        scrollRangeToVisible(selectedRange())
    }

    /// Brings the text to `newText` (a change made elsewhere: another window,
    /// a rename, a task ticked in the agenda) with one minimal replacement, so
    /// the caret and scroll position stay put. Undoable like any edit.
    public func applyExternalText(_ newText: String) {
        guard let (range, replacement) = string.minimalEdit(to: newText) else { return }
        var sel = selectedRange()
        let delta = (replacement as NSString).length - range.count
        if sel.location >= range.upperBound { sel.location += delta }
        else if sel.location > range.lowerBound { sel.location = range.lowerBound + (replacement as NSString).length; sel.length = 0 }
        let ns = NSRange(location: range.lowerBound, length: range.count)
        guard shouldChangeText(in: ns, replacementString: replacement) else { return }
        isApplyingExternal = true
        defer { isApplyingExternal = false }
        textStorage?.replaceCharacters(in: ns, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: min(sel.location, (string as NSString).length), length: 0))
    }

    override public func didChangeText() {
        super.didChangeText()
        flushStyles()
        if !isLoading { callbacks.textChanged?() }
        updateCompletion(textChanged: true)
    }

    // MARK: - Tables (D8)

    /// One table view per table showing as a table (not revealed), in order.
    private(set) var tableViews: [BitTableView] = []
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

    /// Puts a stock table view over each table's reserved space (its first
    /// line, made as tall as the table by the styler).
    /// A view laid over the space after the title (the properties grid, M4).
    /// Set `engine.titleAccessoryHeight` to its height to make the room.
    public var titleAccessory: NSView? {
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
        // Just above the second line: the title's paragraph spacing holds the grid.
        let second = engine.document.lines[1].start
        guard let location = cm.location(cm.documentRange.location, offsetBy: second),
              let fragment = tlm.textLayoutFragment(for: location) else { return }
        let origin = textContainerOrigin
        let width = textContainer?.size.width ?? bounds.width
        let spacing = (engine.theme.bodySize * 0.6).rounded()
        let frame = CGRect(x: origin.x, y: origin.y + fragment.layoutFragmentFrame.minY - gap - spacing / 2, width: width, height: gap)
        if accessory.frame != frame { accessory.frame = frame }
    }

    // MARK: - Collection views in the text (M4)

    private var embedPanes: [MacCollectionPane] = []
    private var embedHeights: [String: CGFloat] = [:]

    private func layoutEmbeds() {
        let blocks = engine.embeds
        while embedPanes.count > blocks.count { embedPanes.removeLast().removeFromSuperview() }
        guard !blocks.isEmpty, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        let origin = textContainerOrigin
        let width = textContainer?.size.width ?? bounds.width
        for (n, block) in blocks.enumerated() {
            let pane: MacCollectionPane
            if n < embedPanes.count, embedPanes[n].collectionId == block.collectionId {
                pane = embedPanes[n]
            } else {
                pane = MacCollectionPane(collectionId: block.collectionId, theme: engine.theme)
                pane.maxRows = 8
                if n < embedPanes.count { embedPanes[n].removeFromSuperview(); embedPanes[n] = pane } else { embedPanes.append(pane) }
                addSubview(pane)
            }
            pane.theme = engine.theme
            if pane.fixedViewId != (block.view ?? "table") { pane.fixedViewId = block.view ?? "table" }
            let key = "\(block.collectionId)|\(block.view ?? "")"
            pane.onOpen = { [weak self] id in self?.callbacks.openPage?(id) }
            pane.onHeightChange = { [weak self, weak pane] in
                guard let self, let pane else { return }
                let h = pane.fittingHeight(width: width) + 12
                if abs((self.embedHeights[key] ?? 0) - h) > 0.5 {
                    self.embedHeights[key] = h
                    self.engine.invalidateEmbeds()
                }
            }
            if embedHeights[key] == nil { pane.onHeightChange?() }
            pane.onChangeView = { [weak self] kind in self?.rewriteEmbed(at: n, view: kind.rawValue) }
            pane.onRemove = { [weak self] in self?.removeEmbed(at: n) }
            guard let location = cm.location(cm.documentRange.location, offsetBy: block.range.lowerBound),
                  let fragment = tlm.textLayoutFragment(for: location) else { continue }
            let f = fragment.layoutFragmentFrame
            let frame = CGRect(x: origin.x, y: origin.y + f.minY + 6, width: width, height: max(40, (embedHeights[key] ?? 120) - 12))
            if pane.frame != frame { pane.frame = frame }
        }
    }

    private func embedHeight(_ block: EditorEngine.EmbedBlock) -> CGFloat {
        embedHeights["\(block.collectionId)|\(block.view ?? "")"] ?? 120
    }

    /// The block's text, one undoable edit.
    private func replaceBlock(_ range: Range<Int>, with replacement: String) {
        let ns = NSRange(location: range.lowerBound, length: range.count)
        guard NSMaxRange(ns) <= (string as NSString).length, shouldChangeText(in: ns, replacementString: replacement) else { return }
        var sel = selectedRange()
        let delta = (replacement as NSString).length - ns.length
        if sel.location >= NSMaxRange(ns) { sel.location = max(0, sel.location + delta) }
        isApplyingExternal = true
        textStorage?.replaceCharacters(in: ns, with: replacement)
        didChangeText()
        setSelectedRange(NSRange(location: min(sel.location, (string as NSString).length), length: 0))
        isApplyingExternal = false
    }

    private func rewriteEmbed(at n: Int, view: String) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        replaceBlock(blocks[n].range, with: CollectionEmbed.markdown(collection: blocks[n].collectionId, view: view))
    }

    private func removeEmbed(at n: Int) {
        let blocks = engine.embeds
        guard n < blocks.count else { return }
        let r = blocks[n].range
        let length = (string as NSString).length
        replaceBlock(r.upperBound < length ? r.lowerBound..<(r.upperBound + 1) : max(0, r.lowerBound - 1)..<r.upperBound, with: "")
    }

    private func layoutTables() {
        layoutTitleAccessory()
        layoutEmbeds()
        let shown = engine.shownTables
        while tableViews.count > shown.count { tableViews.removeLast().removeFromSuperview() }
        guard !shown.isEmpty, let tlm = textLayoutManager, let cm = tlm.textContentManager else { return }
        let origin = textContainerOrigin
        let width = textContainer?.size.width ?? bounds.width
        for (n, block) in shown.enumerated() {
            let view: BitTableView
            if n < tableViews.count {
                view = tableViews[n]
                view.update(table: block.table, theme: engine.theme)
            } else {
                view = BitTableView(table: block.table, theme: engine.theme)
                addSubview(view)
                tableViews.append(view)
            }
            view.onChange = { [weak self] t in self?.replaceTable(at: n, with: t) }
            view.onDelete = { [weak self] in self?.deleteTable(at: n) }
            guard let location = cm.location(cm.documentRange.location, offsetBy: block.range.lowerBound),
                  let fragment = tlm.textLayoutFragment(for: location) else { continue }
            let f = fragment.layoutFragmentFrame
            let frame = CGRect(x: origin.x, y: origin.y + f.minY, width: width, height: engine.theme.tableHeight(rows: block.table.rows.count))
            if view.frame != frame { view.frame = frame }
            // Marks the checker left on the pipes while they showed would peek out as dots.
            setSpellingState(0, range: NSRange(location: block.range.lowerBound, length: block.range.count))
        }
    }

    /// A change made in a table view, written back as one undoable text edit
    /// of the table's lines. The caret and scroll position stay where they were.
    private func replaceTable(at n: Int, with table: PipeTable) {
        let shown = engine.shownTables
        guard n < shown.count else { return }
        let block = shown[n]
        let ns = NSRange(location: block.range.lowerBound, length: block.range.count)
        let replacement = table.markdown()
        guard (string as NSString).substring(with: ns) != replacement,
              shouldChangeText(in: ns, replacementString: replacement) else { return }
        var sel = selectedRange()
        let delta = (replacement as NSString).length - ns.length
        if sel.location >= NSMaxRange(ns) { sel.location += delta }
        isApplyingExternal = true
        textStorage?.replaceCharacters(in: ns, with: replacement)
        didChangeText()
        setSelectedRange(sel)
        isApplyingExternal = false
        undoManager?.setActionName("Edit Table")
    }

    /// Context menu ▸ Delete Table: the table's lines go (undoable).
    private func deleteTable(at n: Int) {
        let shown = engine.shownTables
        guard n < shown.count else { return }
        let r = shown[n].range
        let length = (string as NSString).length
        // Take the newline after it too (or the one before, at the end of the page).
        let range = r.upperBound < length ? r.lowerBound..<(r.upperBound + 1) : max(0, r.lowerBound - 1)..<r.upperBound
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
        if NSMaxRange(range) > fullLayout.laidOutOffset {
            // Not laid out that far yet (just opened): positions there are only
            // estimates. Finish the layout so they and the view's height are real.
            fullLayout.finishNow()
            if let tlm = textLayoutManager {
                let height = (tlm.usageBoundsForTextContainer.maxY + 2 * textContainerInset.height).rounded(.up)
                if height > frame.height { setFrameSize(NSSize(width: frame.width, height: height)) }
            }
        }
        guard let rect = rect(for: range) else { return super.scrollRangeToVisible(range) }
        // A little room around the caret, like the system does.
        scrollToVisible(rect.insetBy(dx: 0, dy: -24))
    }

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
        let origin = textContainerOrigin
        return result.map { CGRect(x: $0.minX + origin.x, y: $0.minY + origin.y, width: max($0.width, 1), height: max($0.height, 1)) }
    }

    // MARK: - Selection

    override public func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let old = selectedRange()
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // Don't reveal markers while dragging a selection: revealing reflows
        // the line under the mouse.
        guard !stillSelecting else { return }
        snapCaret(from: old)
        snapOutOfTable(from: old)
        adjustClickedCaret()
        flushStyles()
        updateCompletion(textChanged: false)
        // Keyboard, menu and find moves keep the caret on screen (clicks are already there;
        // a merge from elsewhere never moves the view).
        let isMouse = NSApp.currentEvent.map { e in
            [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(e.type)
                && ProcessInfo.processInfo.systemUptime - e.timestamp < 0.5   // not a stale event
        } ?? false
        // Not while composing Korean (each jamo moves the selection): the commit
        // right after runs this check, which keeps typing ~0.5 ms cheaper (M2-8).
        if !isMouse, !isApplyingExternal, !isLoading, !hasMarkedText(), selectedRange() != old {
            let sel = selectedRange()
            let caret = NSRange(location: sel.location + (sel.location > old.location ? sel.length : 0), length: 0)
            if let r = rect(for: caret), !visibleRect.contains(r) { scrollRangeToVisible(caret) }
        }
    }

    /// Arrow keys never seem stuck on zero-width characters (`|p:id`, a hanging `## `).
    private func snapCaret(from old: NSRange) {
        let sel = selectedRange()
        guard !isSnapping, !isLoading, sel.length == 0, old.length == 0, !hasMarkedText() else { return }
        guard let to = EditCommands.snapCaret(from: old.location, to: sel.location, document: engine.document,
                                              length: (string as NSString).length,
                                              hangingHeadings: engine.theme.hangsHeadingMarkers), to != sel.location else { return }
        isSnapping = true
        setSelectedRange(NSRange(location: to, length: 0))
        isSnapping = false
    }

    /// The caret never stops inside a table's hidden text (tables are edited in the table view).
    private func snapOutOfTable(from old: NSRange) {
        let sel = selectedRange()
        guard !isSnapping, !isLoading, sel.length == 0, !hasMarkedText(),
              let snap = engine.tableSnap(from: old.location, to: sel.location) else { return }
        isSnapping = true
        defer { isSnapping = false }
        switch snap {
        case .move(let to):
            setSelectedRange(NSRange(location: to, length: 0))
        case .appendLine:
            let end = (string as NSString).length
            apply(TextEdit(range: end..<end, replacement: "\n", selection: (end + 1)..<(end + 1)))
        }
    }

    /// A click right after a bold word or a link puts the caret after the hidden marker.
    private func adjustClickedCaret() {
        let sel = selectedRange()
        guard sel.length == 0, !isSnapping, !isLoading, !hasMarkedText(),
              let e = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp].contains(e.type),
              ProcessInfo.processInfo.systemUptime - e.timestamp < 0.5,
              let to = EditCommands.tapCaret(sel.location, document: engine.document), to != sel.location else { return }
        isSnapping = true
        setSelectedRange(NSRange(location: to, length: 0))
        isSnapping = false
    }

    private var isEditing: Bool { window?.firstResponder === self }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.flushStyles() } }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            closeCompletion()
            DispatchQueue.main.async { [weak self] in self?.flushStyles() }
        }
        return ok
    }

    private func flushStyles() {
        // Never style inside an editing transaction; didChangeText follows it.
        guard textStorage?.editedMask.isEmpty ?? true else { return }
        let sel = selectedRange()
        // Markers reveal only while editing (live preview), never in a read-only glance.
        engine.flush(selection: isEditing ? sel : nil)
        if sel.length == 0, !engine.isComposing() {
            let attributes = engine.typingAttributes(at: sel.location)
            typingAttributes = attributes
            matchEmptyCaret(attributes)
        }
    }

    /// With no text there is nothing to take the caret's size from, so TextKit
    /// falls back to the view's own font (12 pt). Give it the title's.
    private func matchEmptyCaret(_ attributes: [NSAttributedString.Key: Any]) {
        guard (textStorage?.length ?? 0) == 0, let font = attributes[.font] as? NSFont else { return }
        if self.font != font { self.font = font }
        if let p = attributes[.paragraphStyle] as? NSParagraphStyle, defaultParagraphStyle != p { defaultParagraphStyle = p }
    }

    // MARK: - Completion

    private func updateCompletion(textChanged: Bool) {
        guard let delegate = completionDelegate, !isLoading else { return }
        let sel = selectedRange()
        let trigger = sel.length == 0 && isEditing ? engine.completionTrigger(caret: sel.location) : nil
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

    public var isCompleting: Bool { completionActive }

    override public func doCommand(by selector: Selector) {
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
        super.doCommand(by: selector)
    }

    // MARK: - Commands (PLAN §16.2)

    private var selection: Range<Int> {
        let r = selectedRange()
        return r.location..<(r.location + r.length)
    }

    override public func insertNewline(_ sender: Any?) {
        if let edit = EditCommands.newline(text: string as NSString, document: engine.document, selection: selection) {
            apply(edit)
        } else {
            super.insertNewline(sender)
        }
    }

    override public func insertTab(_ sender: Any?) {
        if let edit = EditCommands.indent(text: string as NSString, document: engine.document, selection: selection, outdent: false) {
            apply(edit)
        } else {
            super.insertTab(sender)
        }
    }

    override public func insertBacktab(_ sender: Any?) {
        if let edit = EditCommands.indent(text: string as NSString, document: engine.document, selection: selection, outdent: true) {
            apply(edit)
        } else {
            super.insertBacktab(sender)
        }
    }

    override public func deleteBackward(_ sender: Any?) {
        // Backspace at the start of the line after a table would pull that line into it.
        if !hasMarkedText(), selectedRange().length == 0, engine.isTableEdge(selectedRange().location, deletingForward: false) { return }
        if !hasMarkedText(),
           let edit = EditCommands.deleteBackward(text: string as NSString, document: engine.document, selection: selection) {
            if !edit.isNoOp { apply(edit) }
        } else {
            super.deleteBackward(sender)
        }
    }

    override public func deleteForward(_ sender: Any?) {
        if !hasMarkedText(), selectedRange().length == 0, engine.isTableEdge(selectedRange().location, deletingForward: true) { return }
        super.deleteForward(sender)
    }

    /// ⌘B
    @objc public func formatBold(_ sender: Any?) {
        apply(EditCommands.wrap(text: string as NSString, selection: selection, marker: "**"))
    }

    /// ⌘I
    @objc public func formatItalic(_ sender: Any?) {
        apply(EditCommands.wrap(text: string as NSString, selection: selection, marker: "*"))
    }

    /// ⌘K: start a page link (`[[`), which opens link completion.
    @objc public func insertPageLink(_ sender: Any?) {
        apply(EditCommands.link(text: string as NSString, selection: selection))
    }

    /// ⇧⌘L: turn the line into a task (or back).
    @objc public func formatTask(_ sender: Any?) {
        if let edit = EditCommands.makeTask(text: string as NSString, document: engine.document, selection: selection) {
            apply(edit)
        }
    }

    /// Plain text only, with Windows line endings normalized (§16.2).
    override public func paste(_ sender: Any?) {
        if insertAttachments(from: NSPasteboard.general) { return }
        guard let s = NSPasteboard.general.string(forType: .string) else { return super.paste(sender) }
        // Line endings normalized, and Unicode NFC (decomposed Hangul from some apps).
        let clean = PageText.nfc(s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        insertText(clean, replacementRange: selectedRange())
    }

    // MARK: - Attachments (M3)

    /// Images and PDFs from a pasteboard (paste or drop): stored as blobs, one
    /// line each. False when there are none (then it's text).
    @discardableResult
    func insertAttachments(from pb: NSPasteboard, at caret: Int? = nil) -> Bool {
        guard let store = callbacks.storeAttachment else { return false }
        var items: [(Data, String, String?)] = []
        let urls = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        for url in urls {
            guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type.conforms(to: .pdf),
                  let data = try? Data(contentsOf: url) else { continue }
            items.append((data, type.preferredMIMEType ?? "application/octet-stream", url.lastPathComponent))
        }
        if items.isEmpty, pb.string(forType: .string) == nil {
            if let png = pb.data(forType: .png) {
                items.append((png, "image/png", nil))
            } else if let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
                // Photos arrive as TIFF: JPEG keeps them small; PNG keeps transparency.
                let data = rep.hasAlpha ? rep.representation(using: .png, properties: [:]) : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.88])
                if let data { items.append((data, rep.hasAlpha ? "image/png" : "image/jpeg", nil)) }
            } else if let pdf = pb.data(forType: .pdf) {
                items.append((pdf, "application/pdf", nil))
            }
        }
        guard !items.isEmpty else { return false }
        let at = caret ?? selectedRange().location
        Task { @MainActor in
            var lines: [String] = []
            for (data, mime, name) in items { if let md = await store(data, mime, name) { lines.append(md) } }
            guard !lines.isEmpty else { return }
            let c = min(at, (string as NSString).length)
            apply(AttachmentInsert.edit(lines: lines, text: string as NSString, document: engine.document, caret: c))
        }
        return true
    }

    /// Inserts attachment lines picked elsewhere (the /image open panel) at the caret.
    public func insertAttachmentLines(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        apply(AttachmentInsert.edit(lines: lines, text: string as NSString, document: engine.document,
                                    caret: min(selectedRange().location, (string as NSString).length)))
    }

    override public func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        let index = characterIndexForInsertion(at: point)
        if insertAttachments(from: sender.draggingPasteboard, at: index == NSNotFound ? nil : index) { return true }
        return super.performDragOperation(sender)
    }

    /// A click on an image or a file chip opens it (Quick Look). A recognizer
    /// that begins only over an attachment, not a `mouseDown` override (that
    /// would put all of NSTextView's 27 selection gestures in compatibility mode).
    private func installAttachmentClicks() {
        let click = NSClickGestureRecognizer(target: self, action: #selector(attachmentClicked(_:)))
        click.delegate = self
        addGestureRecognizer(click)
        attachmentClick = click
    }

    @objc private func attachmentClicked(_ g: NSClickGestureRecognizer) {
        if let src = attachment(at: g.location(in: self)) { callbacks.openAttachment?(src) }
    }

    private func attachment(at point: CGPoint) -> String? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager else { return nil }
        let origin = textContainerOrigin
        for b in engine.attachmentBlocks {
            guard textStorage?.attribute(.bitAttachments, at: b.range.lowerBound, effectiveRange: nil) != nil,
                  let loc = cm.location(cm.documentRange.location, offsetBy: b.range.lowerBound),
                  let f = tlm.textLayoutFragment(for: loc)?.layoutFragmentFrame else { continue }
            let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y - f.minY)
            guard local.y >= 0, local.y <= f.height else { continue }
            if let src = engine.attachment(atBlockStartingAt: b.range.lowerBound, point: local) { return src }
        }
        return nil
    }

    // MARK: - Cursors (PLAN §20.6)

    /// The cursor of whatever is laid over the text at this event, if it isn't
    /// the text: subviews (panes, tables, the properties grid) and siblings
    /// over the text view (a collection page's rows). nil = the text's own.
    private func overlayCursor(_ event: NSEvent) -> NSCursor? {
        guard let hit = OverlayCursor.hitView(in: window, at: event.locationInWindow), hit !== self else { return nil }
        // Something outside the editor's column (the window's other views) never asks the text.
        return OverlayCursor.cursor(for: hit, windowPoint: event.locationInWindow)
    }

    override public func mouseMoved(with event: NSEvent) {
        if let c = overlayCursor(event) { c.set(); return }
        super.mouseMoved(with: event)
        // An image or a file chip opens on click: the pointing hand, not the I-beam.
        if !engine.attachmentBlocks.isEmpty, attachment(at: convert(event.locationInWindow, from: nil)) != nil {
            NSCursor.pointingHand.set()
        }
    }

    override public func cursorUpdate(with event: NSEvent) {
        if let c = overlayCursor(event) { c.set(); return }
        super.cursorUpdate(with: event)
    }

    // MARK: - Links, dates, checkboxes

    override public func clicked(onLink link: Any, at charIndex: Int) {
        guard let url = link as? URL else { return super.clicked(onLink: link, at: charIndex) }
        let value = String(url.absoluteString.drop { $0 != ":" }.dropFirst())
        switch url.scheme {
        case "bit-page": callbacks.openPage?(value)
        case "bit-date": callbacks.openDate?(value)
        case "bit-task":
            let doc = engine.document
            guard !doc.lines.isEmpty,
                  let edit = EditCommands.toggleTask(text: string as NSString, document: doc,
                                                      line: doc.lineIndex(containing: charIndex)) else { return }
            let keep = selectedRange()
            apply(edit)
            setSelectedRange(keep)
        default:
            super.clicked(onLink: link, at: charIndex)
        }
    }

    // MARK: - Spelling

    /// No spelling marks on what markdown hides or never shows as prose: the
    /// `|p:id` of a link, other hidden markers, code and dates. Plus bit's
    /// own Korean checks (M3-1): 몇일 → 며칠, 할수있다 → 할 수 있다. They are
    /// added to the system's results for the same changed range, so they cost
    /// nothing while typing and look exactly like system spelling.
    public func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types checkingTypes: NSTextCheckingTypes,
                         options: [NSSpellChecker.OptionKey: Any] = [:], results: [NSTextCheckingResult],
                         orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        let doc = engine.document
        guard !doc.lines.isEmpty else { return results }
        var out = results.filter { result in
            guard result.resultType == .spelling || result.resultType == .grammar else { return true }
            return isProse(result.range)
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
                let ranges = ours.map(\.range)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    let length = (self.string as NSString).length
                    for r in ranges where NSMaxRange(r) <= length {
                        self.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: r)
                    }
                }
            }
        }
        return out
    }

    /// Whether a range is prose the user sees: not a hidden marker, code or a date.
    private func isProse(_ r: NSRange) -> Bool {
        let doc = engine.document
        guard r.location != NSNotFound, NSMaxRange(r) <= doc.utf16Count else { return true }
        let line = doc.lines[doc.lineIndex(containing: r.location)]
        switch line.style.block {
        case .code, .codeFence, .tableDelimiter, .tableAttributes, .image: return false
        default: break
        }
        // A table showing as a table view: its text is hidden.
        if textStorage?.attribute(.bitTable, at: r.location, effectiveRange: nil) != nil { return false }
        let rel = (r.location - line.start)..<(NSMaxRange(r) - line.start)
        if line.style.markers.contains(where: { $0.range.overlaps(rel) }) { return false }
        if line.style.runs.contains(where: { ($0.style.contains(.code) || $0.style.contains(.date) || $0.style.contains(.math)) && $0.range.overlaps(rel) }) { return false }
        switch line.style.block { case .math, .mathFence, .mathLine: return false; default: return true }
    }

    struct KoreanIssue { var range: NSRange; var text: String; var replacements: [String] }

    /// bit's Korean issues in the lines touching `range`, minus learned and ignored ones.
    func koreanIssues(in range: NSRange) -> [KoreanIssue] {
        let doc = engine.document
        let text = string as NSString
        let checker = NSSpellChecker.shared
        let ignored = Set(checker.ignoredWords(inSpellDocumentWithTag: spellCheckerDocumentTag) ?? [])
        var out: [KoreanIssue] = []
        for i in doc.lineIndices(touching: range.location..<NSMaxRange(range)) {
            let line = doc.lines[i]
            if case .code = line.style.block { continue }
            if case .codeFence = line.style.block { continue }
            let lineText = text.substring(with: NSRange(location: line.start, length: line.length))
            for issue in KoreanCheck.check(lineText, accepted: { ignored.contains($0) || checker.hasLearnedWord($0) }) {
                let r = NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count)
                guard isProse(r) else { continue }
                out.append(KoreanIssue(range: r, text: issue.text, replacements: issue.replacements))
            }
        }
        return out
    }

    /// Right-click on one of bit's Korean marks: its fixes first, then Ignore
    /// and Learn (the system's own items act on the system's idea of the word).
    override public func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        guard let menu, index != NSNotFound, index <= (string as NSString).length,
              let issue = koreanIssues(in: NSRange(location: index, length: 0))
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
            item.representedObject = KoreanFix(range: issue.range, original: issue.text, replacement: fix)
            item.attributedTitle = NSAttributedString(string: fix, attributes: [.font: NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)])
            return item
        }
        items.append(.separator())
        let ignore = NSMenuItem(title: "Ignore Spelling", action: #selector(ignoreKorean(_:)), keyEquivalent: "")
        let learn = NSMenuItem(title: "Learn Spelling", action: #selector(learnKorean(_:)), keyEquivalent: "")
        for item in [ignore, learn] {
            item.target = self
            item.representedObject = KoreanFix(range: issue.range, original: issue.text, replacement: issue.text)
        }
        items += [ignore, learn, .separator()]
        for (n, item) in items.enumerated() { menu.insertItem(item, at: n) }
        return menu
    }

    final class KoreanFix: NSObject {
        let range: NSRange, original: String, replacement: String
        init(range: NSRange, original: String, replacement: String) {
            self.range = range; self.original = original; self.replacement = replacement
        }
    }

    @objc private func applyKoreanFix(_ sender: NSMenuItem) {
        guard let fix = sender.representedObject as? KoreanFix, NSMaxRange(fix.range) <= (string as NSString).length,
              (string as NSString).substring(with: fix.range) == fix.original else { return }
        let after = fix.range.location + (fix.replacement as NSString).length
        apply(TextEdit(range: fix.range.location..<NSMaxRange(fix.range), replacement: fix.replacement, selection: after..<after))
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
        composing = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if !hasMarkedText() {
            composing = false
            flushStyles()
        }
        // Completion follows the composing syllable (`[[도` while typing 도쿄).
        updateCompletion(textChanged: true)
    }

    override public func unmarkText() {
        super.unmarkText()
        composing = false
        flushStyles()
    }

    override public func insertText(_ string: Any, replacementRange: NSRange) {
        super.insertText(string, replacementRange: replacementRange)
        if !hasMarkedText() {
            composing = false
            flushStyles()
        }
    }
}
#endif
