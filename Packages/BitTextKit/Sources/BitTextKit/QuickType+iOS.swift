#if os(iOS)
import UIKit
import ObjectiveC
import BitKit

/// bit's own rows in the keyboard's QuickType bar, through private UIKit that WebKit
/// has used since iOS 10: `UITextSuggestion` (`+textSuggestionWithInputText:`) handed
/// to the input delegate's `setSuggestions:`; a tap comes back as
/// `-insertTextSuggestion:` on the text input. Every private call is checked first
/// and fails silently (the formatting bar's strip still shows the rows). Never while
/// text is being composed (Korean IME).
@MainActor
public enum QuickType {
    private static let setSuggestions = NSSelectorFromString("setSuggestions:")
    private static let make = NSSelectorFromString("textSuggestionWithInputText:")
    static let insertSuggestion = NSSelectorFromString("insertTextSuggestion:")

    /// Puts `titles` in the QuickType bar of `input`'s keyboard; nil gives the bar back to
    /// the keyboard's own predictions. False when the private API isn't there.
    @discardableResult
    public static func set(_ titles: [String]?, on input: UIResponder & UITextInput) -> Bool {
        guard input.markedTextRange == nil, let delegate = input.inputDelegate as? NSObject,
              delegate.responds(to: setSuggestions) else { return false }
        var suggestions: [NSObject]?
        if let titles {
            suggestions = titles.compactMap(suggestion)
            guard suggestions?.count == titles.count else { return false }
        }
        delegate.perform(setSuggestions, with: suggestions)
        return true
    }

    private static func suggestion(_ text: String) -> NSObject? {
        guard let cls = NSClassFromString("UITextSuggestion") as AnyObject?, cls.responds(to: make),
              let made = cls.perform(make, with: text)?.takeUnretainedValue() as? NSObject else { return nil }
        if made.responds(to: NSSelectorFromString("setDisplayText:")) { made.setValue(text, forKey: "displayText") }
        return made
    }

    /// The text a tapped suggestion carries.
    static func text(of suggestion: AnyObject) -> String? {
        guard let s = suggestion as? NSObject, s.responds(to: NSSelectorFromString("inputText")) else { return nil }
        return s.value(forKey: "inputText") as? String
    }

    /// UIKit's own `-insertTextSuggestion:` of `cls` (autofill, the keyboard's predictions), for a
    /// suggestion that isn't one of bit's.
    static func callSuper(_ object: AnyObject, _ suggestion: AnyObject, of cls: AnyClass) {
        guard cls.instancesRespond(to: insertSuggestion), let imp = class_getMethodImplementation(cls, insertSuggestion) else { return }
        typealias Insert = @convention(c) (AnyObject, Selector, AnyObject) -> Void
        unsafeBitCast(imp, to: Insert.self)(object, insertSuggestion, suggestion)
    }
}

extension BitTextView {
    /// Mirrors completion's first rows in the QuickType bar (nil: the keyboard's own again).
    /// A tap on one calls `onQuickTypePick` with its index.
    public func setQuickType(_ titles: [String]?) {
        quickTypeTitles = titles ?? []
        QuickType.set(titles, on: self)
    }

    @objc(insertTextSuggestion:)
    func bitInsertTextSuggestion(_ suggestion: AnyObject) {
        // The `=` result's row.
        if markedTextRange == nil, let text = QuickType.text(of: suggestion), text == mathGhost.shown?.result, acceptMathGhost() { return }
        if markedTextRange == nil, let text = QuickType.text(of: suggestion), let i = quickTypeTitles.firstIndex(of: text),
           let pick = onQuickTypePick {
            pick(i)
            return
        }
        QuickType.callSuper(self, suggestion, of: UITextView.self)
    }
}
#endif

#if os(iOS)
/// A property value's text field: as you type, the values the property already has
/// elsewhere (`values`) that fit what's typed show in the QuickType bar; a tap puts one in.
public final class ValueTextField: UITextField {
    /// The values in use for this field's property (read once per edit).
    public var values: (() -> [String])?
    private var cached: [String]?
    private var shown: [String] = []

    public override init(frame: CGRect) {
        super.init(frame: frame)
        addAction(UIAction { [weak self] _ in self?.cached = nil }, for: .editingDidBegin)
        addAction(UIAction { [weak self] _ in self?.suggest() }, for: .editingChanged)
        addAction(UIAction { [weak self] _ in self?.shown = [] }, for: .editingDidEnd)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func suggest() {
        guard let values, markedTextRange == nil else { return }
        if cached == nil { cached = values() }
        let matches = ValueCompletion.matches(text ?? "", in: cached ?? [], limit: 3)
        // Set again on every change (the keyboard puts its own predictions back as you type).
        guard !matches.isEmpty || !shown.isEmpty else { return }
        shown = matches
        QuickType.set(matches.isEmpty ? nil : matches, on: self)
    }

    @objc(insertTextSuggestion:)
    func bitInsertTextSuggestion(_ suggestion: AnyObject) {
        if markedTextRange == nil, let value = QuickType.text(of: suggestion), shown.contains(value) {
            text = value
            shown = []
            QuickType.set(nil, on: self)
            sendActions(for: .editingChanged)
            return
        }
        QuickType.callSuper(self, suggestion, of: UITextField.self)
    }
}
#endif
