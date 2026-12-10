#if os(macOS)
import AppKit
#else
import UIKit
#endif
import BitKit

/// The typing rules both editors run (`TypingRules`): pairs and wraps before a key goes in,
/// smart punctuation after it, list numbering after a change of lines, and undo steps that
/// close when typing pauses.
extension BitTextView {

    // MARK: - Pairs and wraps

    /// A key's text before it goes in: a wrap, a pair, or a closer stepped over. True when it
    /// was handled (the key's own insert must not run).
    func applyTypingRule(_ typed: String?) -> Bool {
        guard let typed, !isLoading, !hasComposition,
              let edit = TypingRules.typed(typed, text: engine.storage.string as NSString, document: engine.document,
                                           selection: selectionRange) else { return false }
        if TypingRules.isCaretMove(edit) {
            textSelection = NSRange(location: edit.selection.lowerBound, length: edit.selection.count)
            return true
        }
        apply(edit)
        return true
    }

    // MARK: - Smart punctuation

    /// After a key went in: its typographic form (`"` → “, `...` → …), as an undo step of its
    /// own, so one undo gives back what was typed.
    func applySmartPunctuation(_ typed: String?, options: TypingRules.Punctuation) {
        guard let typed, typed.utf16.count == 1, !options.isEmpty, !isLoading, !hasComposition, textSelection.length == 0,
              let edit = TypingRules.smartPunctuation(text: engine.storage.string as NSString, document: engine.document,
                                                      caret: textSelection.location, options: options) else { return }
        closeUndoStep()
        apply(edit)
        // The next key types after it, as a step of its own.
        breakTypingCoalescing()
    }

    /// Ends the undo step being built: what is typed or changed next is undone on its own.
    func closeUndoStep() {
        breakTypingCoalescing()
        guard let undo = undoManager, undo.groupsByEvent, undo.groupingLevel == 1 else { return }
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
    }

    /// The text's typing undo stops growing: the next key starts a new step. UIKit has no such
    /// call (neither UITextView nor its UITextInputController answers `breakUndoCoalescing` on
    /// iOS 27.3); it ends a typing step at word breaks by itself.
    func breakTypingCoalescing() {
        #if os(macOS)
        breakUndoCoalescing()
        #endif
    }

    #if os(macOS)
    // MARK: - Undo steps by pause

    /// Typing after a pause of about a second starts a new undo step, so Undo takes back a
    /// phrase, not a paragraph (Runestone's TimedUndoManager). The Mac only: see `breakTypingCoalescing`.
    func noteTypingPause() {
        let now = ProcessInfo.processInfo.systemUptime
        if lastTypingTime > 0, now - lastTypingTime > Self.undoPause { breakTypingCoalescing() }
        lastTypingTime = now
    }

    static var undoPause: TimeInterval { 1.0 }
    #endif

    // MARK: - List numbering

    /// After a change: an edit that added or removed lines (or an indent) renumbers the ordered
    /// lists it touched, in the same undo step. Never while undoing, composing, loading or taking
    /// a change from elsewhere.
    func renumberAfterEdit() {
        let edit = engine.takePendingEdit()
        let force = renumbersNextEdit
        renumbersNextEdit = false
        guard let edit, edit.lineDelta != 0 || force, !isRenumbering, !isLoading, !isApplyingExternal, !hasComposition,
              undoManager?.isUndoing != true, undoManager?.isRedoing != true else { return }
        let doc = engine.document
        guard !doc.lines.isEmpty, edit.range.upperBound <= engine.storage.length,
              let fix = TypingRules.renumber(text: engine.storage.string as NSString, document: doc,
                                             lines: doc.lineIndices(touching: edit.range), previousStart: edit.previousStart,
                                             selection: selectionRange) else { return }
        isRenumbering = true
        defer { isRenumbering = false }
        apply(fix)
    }

    // MARK: - Remembered choices

    /// Edit ▸ Substitutions and Spelling (on the Mac): what the person turned on or off, for every
    /// editor and across launches. Text Replacement, smart quotes and smart dashes are on by
    /// default (prose only: never in code, math or addresses); smart copy/paste stays off. The
    /// iPhone has no menu for them and follows the same defaults.
    enum TextPreferences {
        static let changed = Notification.Name("BitTextPreferencesChanged")
        static let quotes = "BitSmartQuotes", dashes = "BitSmartDashes", replacement = "BitTextReplacement"
        static let smartInsert = "BitSmartCopyPaste", spelling = "BitSpellingWhileTyping"

        static func value(_ key: String) -> Bool {
            if UserDefaults.standard.object(forKey: key) == nil { return key != smartInsert }
            return UserDefaults.standard.bool(forKey: key)
        }

        static func set(_ key: String, _ on: Bool) {
            UserDefaults.standard.set(on, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }
}
