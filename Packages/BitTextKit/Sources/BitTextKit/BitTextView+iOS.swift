#if os(iOS)
import UIKit
import BitKit

/// The iPhone editor: a stock `UITextView` on TextKit 2 with live preview.
///
/// UIKit has no TextKit 1 fallback notification, so the guard is an override of
/// `layoutManager` (accessing it is what triggers the fallback) plus a check that
/// `textLayoutManager` is still there after every edit.
public final class BitTextView: UITextView {

    public let engine: EditorEngine
    private let layoutDelegate = BitTextLayoutDelegate()
    private let proxy = DelegateProxy()
    private var composing = false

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
        proxy.owner = self
        delegate = proxy
        configure()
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

    // MARK: - Text and selection

    public func load(_ text: String) {
        engine.load(text)
        selectedRange = NSRange(location: 0, length: 0)
        undoManager?.removeAllActions()
    }

    fileprivate func flushStyles() {
        assertTextKit2()
        let sel = selectedRange
        // Markers reveal only while editing.
        engine.flush(selection: isFirstResponder ? sel : nil)
        if sel.length == 0, !engine.isComposing() {
            typingAttributes = engine.typingAttributes(at: sel.location)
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

    /// Internal delegate so the view styles itself; M1 adds a forwarding delegate for the app.
    private final class DelegateProxy: NSObject, UITextViewDelegate {
        weak var owner: BitTextView?
        func textViewDidChange(_ textView: UITextView) { owner?.flushStyles() }
        func textViewDidChangeSelection(_ textView: UITextView) { owner?.flushStyles() }
        func textViewDidBeginEditing(_ textView: UITextView) { owner?.flushStyles() }
        func textViewDidEndEditing(_ textView: UITextView) { owner?.flushStyles() }
    }
}
#endif
