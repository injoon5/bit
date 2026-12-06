#if os(iOS)
import UIKit
import BitKit

/// The selection's look over a component (SPEC S10): the component tints itself, so the
/// system's page-wide slab over its line goes, and a handle beside it is one line high.
extension BitTextView {
    private final class LookRect: UITextSelectionRect {
        private let look: SelectionLook.Rect
        private let direction: NSWritingDirection

        init(_ look: SelectionLook.Rect, direction: NSWritingDirection) {
            self.look = look
            self.direction = direction
            super.init()
        }

        override var rect: CGRect { look.rect }
        override var writingDirection: NSWritingDirection { direction }
        override var containsStart: Bool { look.containsStart }
        override var containsEnd: Bool { look.containsEnd }
        override var isVertical: Bool { false }
    }

    /// Q-06: what the edit menu offers on a selected component: Cut, Copy and Delete, never
    /// the actions meant for words (AutoFill, Look Up, Translate, Share). Empty when the
    /// selection isn't one component.
    func unitEditActions() -> [UIMenuElement] {
        guard let unit = selectedUnit else { return [] }
        return [UIMenu(options: .displayInline, children: [
            UIAction(title: "Cut", image: UIImage(systemName: "scissors")) { [weak self] _ in self?.cut(nil) },
            UIAction(title: "Copy", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in self?.copy(nil) },
            UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                guard let self, self.selectedUnit == unit else { return }
                self.deselectImage()
                self.deleteUnit(unit, forward: false)
            },
        ])]
    }

    override public func selectionRects(for range: UITextRange) -> [UITextSelectionRect] {
        let start = offset(from: beginningOfDocument, to: range.start), end = offset(from: beginningOfDocument, to: range.end)
        guard end > start, !engine.selectionRules.leaves.isEmpty else { return super.selectionRects(for: range) }
        // While a handle is dragged, UIKit draws the range under the finger, which can end
        // inside a component; the selection it becomes takes the component whole. Draw that.
        let asked = start..<end
        let whole = engine.selectionRules.normalize(asked, previous: asked)
        let system = super.selectionRects(for: whole == asked ? range : textRange(whole) ?? range)
        guard !system.isEmpty, !whole.isEmpty else { return system }
        let before = system.map { SelectionLook.Rect(rect: $0.rect, containsStart: $0.containsStart, containsEnd: $0.containsEnd) }
        let after = selectionLook(before, for: whole)
        guard after != before else { return system }
        let direction = system.first?.writingDirection ?? .leftToRight
        // The system's own objects where a rectangle is unchanged.
        return after.map { look in
            system.first { $0.rect == look.rect && $0.containsStart == look.containsStart && $0.containsEnd == look.containsEnd }
                ?? LookRect(look, direction: direction)
        }
    }
}
#endif
