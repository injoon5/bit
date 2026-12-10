#if os(iOS)
import UIKit
import BitKit

/// A caret drag from the formatting bar: the selection's fixed end while extending, the moving
/// end, the loupe and the tick per step.
struct BarDrag {
    var anchor: Int?
    var head: Int
    var loupe: UITextLoupeSession?
    let haptic: UISelectionFeedbackGenerator
}

/// What the iPhone's formatting bar asks of the text (ideas 2B–2D, 6.7): dragging the caret
/// along the bar, its context group, the table buttons, and keeping the caret clear of it.
extension BitTextView {

    // MARK: - The bar over the text (6.7)

    /// What of the text is on screen and not under the pinned bar, so the system's own
    /// caret-into-view scrolling (typing on the last line, a selection handle) stops above it.
    /// The keyboard the system accounts for itself.
    override public var unobscuredContentRect: CGRect {
        let base = super.unobscuredContentRect
        var visible = base.isNull ? bounds : convert(base, from: textInputView)
        // (A bar pinned this moment has no frame yet: its top would read as the screen's.)
        if let bar = pinnedBar, bar.window != nil, !bar.isHidden, bar.alpha > 0.01, bar.bounds.height > 0 {
            // A point of slack: UIKit leaves a caret it scrolled into view a fraction past the
            // edge, and on the next selection change would take that for hidden and scroll a
            // big step.
            let barTop = convert(bar.bounds, from: bar).minY + 1
            if barTop < visible.maxY { visible.size.height = max(0, barTop - visible.minY) }
        }
        return convert(visible, to: textInputView)
    }

    // MARK: - Context group (2D)

    /// What the bar's trailing group offers for the selection.
    public var barContext: BarContext {
        EditCommands.barContext(text: engine.storage.string as NSString, document: engine.document,
                                rules: engine.selectionRules, selection: selectionRange)
    }

    /// Add Row / Add Column on a selected table, as one undo step; the table stays selected.
    public func extendTable(column: Bool) {
        guard !hasComposition, runCommand({ text, doc, sel in
            EditCommands.extendTable(text: text, document: doc, rules: engine.selectionRules, selection: sel, column: column)
        }) else { return }
        undoManager?.setActionName(column ? "Add Column" : "Add Row")
    }

    // MARK: - Dragging the caret along the bar (2B)

    /// A drag on the bar began: composing text is committed first, reveals hold (as for the
    /// space bar's trackpad) and the loupe shows at the caret. `extending`: the drag moves the
    /// selection's end and the other end stays.
    public func beginBarDrag(extending: Bool) {
        if markedTextRange != nil { unmarkText() }
        let sel = selectedRange
        beginBarFloatingCursor()
        let haptic = UISelectionFeedbackGenerator(view: self)
        haptic.prepare()
        barDrag = BarDrag(anchor: extending ? sel.location : nil, head: extending ? NSMaxRange(sel) : sel.location,
                          loupe: nil, haptic: haptic)
        if let caret = barCaretRect() {
            barDrag?.loupe = UITextLoupeSession.begin(at: CGPoint(x: caret.midX, y: caret.midY), fromSelectionWidgetView: nil, in: self)
        }
    }

    /// One step of the drag: a character, or a word when the finger moves fast. False at the
    /// text's end (nothing moved).
    @discardableResult
    public func barStep(forward: Bool, word: Bool) -> Bool {
        guard var drag = barDrag, !hasComposition else { return false }
        let ns = engine.storage.string as NSString
        let sel = selectedRange
        // A selection the drag didn't make collapses to its end first.
        if drag.anchor == nil, sel.length > 0 {
            drag.head = forward ? NSMaxRange(sel) : sel.location
            barSelect(NSRange(location: drag.head, length: 0))
            barDrag = drag
            barStepped()
            return true
        }
        var target = drag.head
        // The rules may put the caret back where it was (hidden syntax): step on until it moves.
        for _ in 0..<8 {
            guard let next = nextStop(from: target, forward: forward, word: word, in: ns), next != target else { return false }
            target = next
            let range = drag.anchor.map { NSRange(location: min($0, target), length: abs(target - $0)) }
                ?? NSRange(location: target, length: 0)
            barSelect(range)
            let landed = drag.anchor == nil ? selectedRange.location
                : (target >= (drag.anchor ?? 0) ? NSMaxRange(selectedRange) : selectedRange.location)
            if forward ? landed > drag.head : landed < drag.head {
                drag.head = landed
                barDrag = drag
                barStepped()
                return true
            }
        }
        return false
    }

    /// Sets the selection where UIKit leaves the scroll position alone: it would bring a
    /// selection's end into view on its own (in steps of most of a line, each step), and the
    /// drag scrolls only when the moving end leaves the screen (`barStepped`).
    private func barSelect(_ range: NSRange) {
        let offset = contentOffset
        selectedRange = range
        if contentOffset != offset { setContentOffset(offset, animated: false) }
    }

    /// The drag ended: the loupe goes, reveals catch up, the caret blinks again.
    public func endBarDrag() {
        guard let drag = barDrag else { return }
        drag.loupe?.invalidate()
        barDrag = nil
        endBarFloatingCursor()
        resetCaretBlink()
    }

    /// Move Line on the bar's vertical swipe, with a tick where it lands.
    @discardableResult
    public func barMoveLines(up: Bool) -> Bool {
        if markedTextRange != nil { unmarkText() }
        guard moveLines(up: up) else { return false }
        if let caret = barCaretRect() { UISelectionFeedbackGenerator(view: self).selectionChanged(at: CGPoint(x: caret.midX, y: caret.midY)) }
        return true
    }

    private func nextStop(from offset: Int, forward: Bool, word: Bool, in ns: NSString) -> Int? {
        if forward ? offset >= ns.length : offset <= 0 { return nil }
        if word, let from = position(from: beginningOfDocument, offset: offset),
           let to = tokenizer.position(from: from, toBoundary: .word, inDirection: .storage(forward ? .forward : .backward)) {
            let o = self.offset(from: beginningOfDocument, to: to)
            if o != offset { return o }
        }
        return forward ? NSMaxRange(ns.rangeOfComposedCharacterSequence(at: offset))
            : ns.rangeOfComposedCharacterSequence(at: offset - 1).location
    }

    /// After a step: the moving end in view, the loupe on it, one tick.
    private func barStepped() {
        guard let drag = barDrag, var caret = barCaretRect() else { return }
        // Scrolled only when the moving end leaves what's in view (never a nudge per step).
        if !isScrollEnabled || !inView(caret) {
            scrollRangeToVisible(NSRange(location: drag.head, length: 0))
            caret = barCaretRect() ?? caret
        }
        let point = CGPoint(x: caret.midX, y: caret.midY)
        drag.loupe?.move(to: point, withCaretRect: caret, trackingCaret: true)
        drag.haptic.selectionChanged(at: point)
    }

    /// Whether `rect` (view coordinates) is on screen, clear of the bars above and the pinned
    /// bar below. A point of slack: UIKit leaves a caret it scrolled into view a fraction past
    /// the edge, and taking that for hidden would scroll a big step.
    func inView(_ rect: CGRect) -> Bool {
        var visible = convert(unobscuredContentRect, from: textInputView)
        let top = adjustedContentInset.top
        visible.origin.y += top
        visible.size.height -= top
        return visible.insetBy(dx: 0, dy: -1).contains(rect)
    }

    /// After a command: the selection brought into view only when it isn't (UITextView's own
    /// call moves a caret that already shows, when it sits on the edge).
    func revealSelection() {
        let sel = selectedRange
        if isScrollEnabled, let a = position(from: beginningOfDocument, offset: sel.location),
           let b = position(from: beginningOfDocument, offset: NSMaxRange(sel)) {
            let start = caretRect(for: a), end = caretRect(for: b)
            if !start.isNull, !end.isNull, inView(start), inView(end) { return }
        }
        scrollRangeToVisible(sel)
    }

    /// The moving end's caret rect (the caret's own while not extending).
    private func barCaretRect() -> CGRect? {
        let offset = barDrag?.head ?? selectedRange.location
        guard let p = position(from: beginningOfDocument, offset: offset) else { return nil }
        let r = caretRect(for: p)
        return r.isNull || r.isInfinite ? nil : r
    }
}
#endif
