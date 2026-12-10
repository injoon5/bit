import Foundation
import CoreText
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The `=` result shown after the caret (3.10, `QuickMath`): a small view over the text, at
/// the line's baseline, in the secondary colour. Never in the text, so nothing lays out again.
/// Mac: Tab, or → at the line's end, puts it in; iPhone: a tap on it, or its QuickType row.
/// Typing anything else or moving away dismisses it; two dismissals of the same line mute it
/// while the app runs.
@MainActor
final class MathGhost: NSObject {
    /// What shows, and the caret it shows at.
    private(set) var shown: QuickMath.Suggestion?
    private(set) var caret = 0
    /// Dismissals by line (`Suggestion.key`).
    private var ignores: [String: Int] = [:]
    let label = GhostLabel()

    #if os(iOS)
    /// iPhone: a tap on the result puts it in. The label takes the touch itself, ahead of the
    /// text's own taps (which would move the caret or show its menu).
    private let tap = UITapGestureRecognizer()
    private let tapDelegate = TapFirst()
    var onTap: (() -> Void)?

    override init() {
        super.init()
        tap.addTarget(self, action: #selector(tapped))
        tap.delegate = tapDelegate
        label.addGestureRecognizer(tap)
        label.isUserInteractionEnabled = true
    }

    @objc private func tapped() { onTap?() }

    private final class TapFirst: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
    #endif

    /// Mutes after this many dismissals.
    static let muteAfter = 2

    func isMuted(_ s: QuickMath.Suggestion) -> Bool { ignores[s.key, default: 0] >= Self.muteAfter }

    /// Shows `s` at `caret` (nil hides). A different line's result, or none, after one counts as
    /// a dismissal of that one, unless `quietly` (accepted, composing, loading).
    func set(_ s: QuickMath.Suggestion?, caret: Int, quietly: Bool) {
        if let old = shown, !quietly, old.key != s?.key { ignores[old.key, default: 0] += 1 }
        shown = s
        self.caret = caret
        if s == nil { label.isHidden = true }
    }

    func forget() {
        shown = nil
        label.isHidden = true
    }
}

/// Draws one line of text with its baseline at `baseline` (in its own coordinates).
final class GhostLabel: PlatformView {
    var text = NSAttributedString()
    var baseline: CGFloat = 0

    #if os(macOS)
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    #else
    /// A finger's room around the short result.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !isHidden && bounds.insetBy(dx: -12, dy: -10).contains(point)
    }
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        #if os(iOS)
        isOpaque = false
        backgroundColor = .clear
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        #if os(macOS)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let color = NSColor.bitSecondary.cgColor
        #else
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let color = UIColor.bitSecondary.resolvedColor(with: traitCollection).cgColor
        #endif
        let font = text.length > 0 ? text.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont : nil
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text.string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font ?? PlatformFont.systemFont(ofSize: 17),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]))
        context.saveGState()
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: 0, y: baseline)
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

extension BitTextView {
    /// After any text or selection change: the `=` result for where the caret is now.
    func updateMathGhost() {
        let ghost = mathGhost
        guard !isLoading else { return ghost.forget() }
        // Never while composing (Korean IME): hidden, and not counted against it.
        if hasComposition {
            if ghost.shown != nil { setGhostQuickType(nil) }
            ghost.set(nil, caret: 0, quietly: true)
            return
        }
        let sel = textSelection
        var next: QuickMath.Suggestion?
        if isEditingText, isEditable, sel.length == 0, !completionActive {
            next = QuickMath.suggestion(text: engine.storage.string as NSString, document: engine.document, caret: sel.location)
            if let n = next, ghost.isMuted(n) { next = nil }
        }
        let was = ghost.shown
        ghost.set(next, caret: sel.location, quietly: false)
        guard let next, let frame = ghostFrame(next, caret: sel.location) else {
            if next != nil { ghost.set(nil, caret: sel.location, quietly: true) }   // it wouldn't fit: not a dismissal
            if was != nil { setGhostQuickType(nil) }
            return
        }
        let label = ghost.label
        if label.superview !== self { addSubview(label) }
        #if os(iOS)
        ghost.onTap = { [weak self] in self?.acceptMathGhost() }
        #endif
        label.frame = frame.rect
        label.baseline = frame.baseline
        label.text = NSAttributedString(string: next.insertion, attributes: [.font: frame.font])
        label.isHidden = false
        label.setNeedsDisplay(label.bounds)
        if was != next { setGhostQuickType(next.result) }
    }

    /// Puts the shown result in at the caret, as one undo step. False when none shows.
    @discardableResult
    func acceptMathGhost() -> Bool {
        let ghost = mathGhost
        guard let s = ghost.shown, !hasComposition, textSelection == NSRange(location: ghost.caret, length: 0),
              ghost.caret <= engine.storage.length else { return false }
        let at = ghost.caret
        ghost.set(nil, caret: at, quietly: true)
        setGhostQuickType(nil)
        let end = at + (s.insertion as NSString).length
        apply(TextEdit(range: at..<at, replacement: s.insertion, selection: end..<end))
        return true
    }

    /// Where the result draws: right after the caret on its line, baseline to baseline, in the
    /// line's font. Nil when it would run past the column (it would wrap) or there's no layout.
    private func ghostFrame(_ s: QuickMath.Suggestion, caret: Int) -> (rect: CGRect, baseline: CGFloat, font: PlatformFont)? {
        let storage = engine.storage
        guard caret > 0, caret <= storage.length,
              let font = storage.attribute(.font, at: caret - 1, effectiveRange: nil) as? PlatformFont,
              let caretRect = rect(for: NSRange(location: caret, length: 0)),
              let baseline = baselineY(before: caret) else { return nil }
        let width = ceil(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(NSAttributedString(string: s.insertion, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font])), nil, nil, nil))
        let x = caretRect.minX
        guard x + width <= textOrigin.x + columnWidth else { return nil }
        let ascent = ceil(font.ascender), descent = ceil(-font.descender)
        return (CGRect(x: x, y: baseline - ascent, width: width + 2, height: ascent + descent), ascent, font)
    }

    /// The baseline (view coordinates) of the line holding the character before `caret`.
    private func baselineY(before caret: Int) -> CGFloat? {
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let location = cm.location(cm.documentRange.location, offsetBy: caret - 1),
              let fragment = tlm.textLayoutFragment(for: location) else { return nil }
        let index = cm.offset(from: fragment.rangeInElement.location, to: location)
        guard let line = fragment.textLineFragments.last(where: { $0.characterRange.location <= index }) else { return nil }
        let frame = fragment.layoutFragmentFrame
        return frame.minY + line.typographicBounds.minY + line.glyphOrigin.y + textOrigin.y
    }

    /// Whether the point (view coordinates) is on the shown result, with some room around it.
    func isOnMathGhost(_ point: CGPoint) -> Bool {
        let label = mathGhost.label
        return mathGhost.shown != nil && !label.isHidden && label.frame.insetBy(dx: -12, dy: -8).contains(point)
    }

    #if os(iOS)
    /// iPhone: the result as the QuickType bar's one row (nil gives the bar back).
    private func setGhostQuickType(_ result: String?) {
        guard !completionActive else { return }
        setQuickType(result.map { [$0] })
    }
    #else
    private func setGhostQuickType(_ result: String?) {}
    #endif
}
