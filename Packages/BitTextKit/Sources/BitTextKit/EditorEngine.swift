import Foundation
import QuartzCore
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The live-preview brain shared by both text views.
///
/// - Every character edit updates the incremental `MarkdownDocument`
///   immediately (parsing is pure, so it is safe even during IME composition).
/// - Styling is applied in `flush()`, which the view calls after an edit or a
///   selection change. `flush()` does nothing while the view has marked text
///   (Korean composition); the dirty range is kept and styled after commit.
public final class EditorEngine: NSObject {

    public let storage: NSTextStorage
    public let styler: MarkdownStyler
    public private(set) var document: MarkdownDocument

    /// Asked before every restyle. The view answers whether IME composition is active.
    public var isComposing: () -> Bool = { false }

    /// Counters for the M0 measurements.
    public struct Stats: Sendable {
        public var restyles = 0
        public var restyledLines = 0
        public var restylesWhileComposing = 0
        public var deferredWhileComposing = 0
        public var lastFullStyleMs: Double = 0
        public var lastParseMs: Double = 0
    }
    public private(set) var stats = Stats()

    private var dirty: Range<Int>? = nil
    private var styledSelection: Range<Int>? = nil
    private var isApplyingStyle = false

    public init(storage: NSTextStorage, theme: EditorTheme) {
        self.storage = storage
        self.styler = MarkdownStyler(theme: theme)
        self.document = MarkdownDocument(text: storage.string as NSString)
        super.init()
        storage.delegate = self
    }

    public var theme: EditorTheme {
        get { styler.theme }
        set { styler.theme = newValue; restyleAll(selection: styledSelection) }
    }

    /// Replaces the whole text and styles it.
    public func load(_ text: String) {
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        storage.endEditing()
        restyleAll(selection: nil)
    }

    public func restyleAll(selection: Range<Int>?) {
        let t0 = CACurrentMediaTime()
        dirty = nil
        styledSelection = selection
        restyle(lines: 0..<document.lines.count, selection: selection)
        stats.lastFullStyleMs = (CACurrentMediaTime() - t0) * 1000
    }

    // MARK: - Called by the text view

    /// Applies pending styles and marker reveals. Call after text and selection changes.
    /// Pass `nil` when the view is not editing: then every marker stays hidden.
    public func flush(selection: NSRange?) {
        guard !isComposing() else {
            stats.deferredWhileComposing += 1
            return
        }
        // Markers reveal around a caret only. A range selection keeps the page
        // rendered; revealing every marker in it turned the page into raw markdown.
        let sel = selection.flatMap { $0.length == 0 ? $0.location..<$0.location : nil }
        var lines = IndexSet()
        if let dirty {
            let r = document.lineIndices(touching: clamp(dirty))
            lines.insert(integersIn: r.lowerBound...r.upperBound)
        }
        if sel != styledSelection {
            // Markers can only change state on lines the old or new selection touches.
            for s in [styledSelection, sel].compactMap({ $0 }) {
                let r = document.lineIndices(touching: clamp(s))
                lines.insert(integersIn: r.lowerBound...r.upperBound)
            }
        }
        dirty = nil
        styledSelection = sel
        guard !lines.isEmpty else { return }
        for range in lines.rangeView {
            restyle(lines: range, selection: sel)
        }
    }

    /// Attributes for text typed at `caret` (also used for marked text).
    public func typingAttributes(at caret: Int) -> [NSAttributedString.Key: Any] {
        styler.typingAttributes(in: document, caret: min(caret, storage.length), storage: storage)
    }

    // MARK: - Internals

    private func clamp(_ r: Range<Int>) -> Range<Int> {
        let n = storage.length
        return min(r.lowerBound, n)..<min(r.upperBound, n)
    }

    private func restyle(lines: Range<Int>, selection: Range<Int>?) {
        guard !lines.isEmpty else { return }
        if isComposing() { stats.restylesWhileComposing += 1 }   // must stay 0
        isApplyingStyle = true
        storage.beginEditing()
        for i in lines where i < document.lines.count {
            styler.apply(line: document.lines[i], to: storage, selection: selection)
        }
        storage.endEditing()
        isApplyingStyle = false
        stats.restyles += 1
        stats.restyledLines += lines.count
    }

    fileprivate func storageDidEdit(editedRange: NSRange, delta: Int) {
        let t0 = CACurrentMediaTime()
        let newRange = editedRange.location..<(editedRange.location + editedRange.length)
        let oldRange = newRange.lowerBound..<(newRange.upperBound - delta)
        let changed = document.applyEdit(replacing: oldRange, newLength: editedRange.length,
                                         in: storage.string as NSString)
        stats.lastParseMs = (CACurrentMediaTime() - t0) * 1000

        // Keep the dirty range in new-text coordinates.
        var d = newRange
        if let old = dirty {
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.upperBound) }
            d = min(shift(old.lowerBound), d.lowerBound)..<max(shift(old.upperBound), d.upperBound)
        }
        if !changed.isEmpty {
            let lastLine = document.lines[min(changed.upperBound, document.lines.count) - 1]
            d = min(d.lowerBound, document.lines[changed.lowerBound].start)..<max(d.upperBound, lastLine.end)
        }
        dirty = d
        if let s = styledSelection {
            // The styled selection is in old coordinates; shift it so flush() compares like with like.
            let shift: (Int) -> Int = { $0 >= oldRange.upperBound ? $0 + delta : min($0, newRange.lowerBound) }
            styledSelection = shift(s.lowerBound)..<max(shift(s.lowerBound), shift(s.upperBound))
        }
    }
}

extension EditorEngine: NSTextStorageDelegate {
    nonisolated public func textStorage(_ textStorage: NSTextStorage,
                                        didProcessEditing editedMask: TextStorageEditActions,
                                        range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            storageDidEdit(editedRange: editedRange, delta: delta)
        }
    }
}
