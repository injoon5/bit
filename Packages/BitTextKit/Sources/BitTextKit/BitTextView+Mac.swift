#if os(macOS)
import AppKit
import BitKit

/// The Mac editor: a stock `NSTextView` on TextKit 2 with live preview.
///
/// Guardrails:
/// - TextKit 1 fallback is a debug assertion (`willSwitchToNSLayoutManagerNotification`).
/// - No restyling while marked text (Korean IME) is active; see `EditorEngine.flush`.
/// - AI is off: Writing Tools, inline predictions, grammar checking.
public final class BitTextView: NSTextView {

    public let engine: EditorEngine
    private let layoutDelegate = BitTextLayoutDelegate()
    private var composing = false
    private var fallbackObserver: NSObjectProtocol?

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
        configure()
        installFallbackGuard()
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
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        insertionPointColor = .controlAccentColor
        textContainerInset = NSSize(width: 24, height: 36)
        // Selection paints a background only. The default also recolors the
        // selected text, which made hidden (clear) markers show up as soon as
        // a selection covered them.
        selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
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
        super.setFrameSize(newSize)
        updateColumnInsets()
    }

    public func updateColumnInsets() {
        let theme = engine.theme
        // The container is exactly the column. The inset leaves room on the
        // left for heading markers, which hang outside it.
        let column = theme.width.columnWidth
        let side = max(16 + theme.hangMargin, ((bounds.width - column) / 2).rounded())
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: textContainerInset.height)
        }
    }

    // MARK: - Text and selection

    public func load(_ text: String) {
        engine.load(text)
        setSelectedRange(NSRange(location: 0, length: 0))
        undoManager?.removeAllActions()
    }

    override public func didChangeText() {
        super.didChangeText()
        flushStyles()
    }

    override public func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        // Don't reveal markers while dragging a selection: revealing reflows
        // the line under the mouse.
        guard !stillSelecting else { return }
        flushStyles()
    }

    private var isEditing: Bool { window?.firstResponder === self }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.flushStyles() } }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { DispatchQueue.main.async { [weak self] in self?.flushStyles() } }
        return ok
    }

    private func flushStyles() {
        // Never style inside an editing transaction; didChangeText follows it.
        guard textStorage?.editedMask.isEmpty ?? true else { return }
        let sel = selectedRange()
        // Markers reveal only while editing (live preview), never in a read-only glance.
        engine.flush(selection: isEditing ? sel : nil)
        if sel.length == 0, !engine.isComposing() {
            typingAttributes = engine.typingAttributes(at: sel.location)
        }
    }

    // MARK: - Marked text (IME)

    override public func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        composing = true
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if !hasMarkedText() {
            composing = false
            flushStyles()
        }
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
