import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A component as one unit: what keys do while an image run, a formula, a rule, a table or an
/// embed is the selection, and what Backspace and Delete do next to one. The selection is an
/// ordinary range over the component's source, so Cut, Copy and drag need nothing here.
extension BitTextView {

    /// The component the selection is, when it is exactly one.
    var selectedUnit: SelectionRules.Leaf? {
        let sel = textSelection
        guard sel.length > 0 else { return nil }
        return engine.selectionRules.unit(sel.location..<NSMaxRange(sel))
    }

    /// Where a component is, in view coordinates: the room its lines take over the width of
    /// the text, and what it draws (and tints when selected) in that room.
    func unitFrame(_ leaf: SelectionRules.Leaf) -> (lines: CGRect, drawn: CGRect)? {
        let lines = engine.document.lines
        var union: CGRect?
        for i in leaf.lines where i < lines.count {
            guard let frame = fragmentFrame(at: lines[i].start) else { continue }
            union = union.map { $0.union(frame) } ?? frame
        }
        guard let union, !leaf.lines.isEmpty, leaf.lines.upperBound <= lines.count else { return nil }
        let origin = textOrigin
        let room = CGRect(x: origin.x, y: union.minY + origin.y, width: columnWidth, height: union.height)
        if leaf.kind == .attachments, let run = engine.attachmentRuns.first(where: { $0.range == leaf.range }),
           let (at, drawing) = drawnOrigin(of: run), !drawing.rects.isEmpty {
            return (room, drawing.rects.reduce(CGRect.null) { $0.union($1) }.offsetBy(dx: at.x, dy: at.y))
        }
        let last = lines[leaf.lines.upperBound - 1].start
        let style = last < engine.storage.length ? engine.storage.attribute(.paragraphStyle, at: last, effectiveRange: nil) as? NSParagraphStyle : nil
        return (room, CGRect(x: room.minX, y: room.minY, width: room.width, height: max(room.height - (style?.paragraphSpacing ?? 0), 1)))
    }

    /// The selection's rectangles with the components in it left to tint themselves (`SelectionLook`).
    func selectionLook(_ system: [SelectionLook.Rect], for selection: Range<Int>) -> [SelectionLook.Rect] {
        let units = engine.selectionRules.leaves.compactMap { leaf -> SelectionLook.Unit? in
            let place: SelectionLook.Unit.Place
            if leaf.range.lowerBound >= selection.lowerBound, leaf.range.upperBound <= selection.upperBound {
                place = .covered(startsSelection: leaf.range.lowerBound == selection.lowerBound, endsSelection: leaf.range.upperBound == selection.upperBound)
            } else if leaf.range.lowerBound == selection.upperBound {
                place = .afterSelection
            } else if leaf.range.upperBound == selection.lowerBound {
                place = .beforeSelection
            } else {
                return nil
            }
            guard let frame = unitFrame(leaf) else { return nil }
            return SelectionLook.Unit(lines: frame.lines, drawn: frame.drawn, place: place)
        }
        guard !units.isEmpty else { return system }
        return SelectionLook.rects(system, units: units, stem: ceil(theme.bodySize * theme.bodyLineHeight))
    }

    private func deleteName(_ leaf: SelectionRules.Leaf) -> String {
        switch leaf.kind {
        case .attachments:
            let sources = engine.attachmentRuns.first { $0.range == leaf.range }?.sources ?? []
            let images = sources.allSatisfy { Attachments.describe($0).kind == .image }
            return images ? (sources.count > 1 ? "Delete Images" : "Delete Image") : (sources.count > 1 ? "Delete Attachments" : "Delete Attachment")
        case .math: return "Delete Formula"
        case .rule: return "Delete Divider"
        case .embed: return "Delete Collection View"
        case .table: return "Delete Table"
        }
    }

    /// Where a component ends for the eye: an image's caption line belongs to it, so a
    /// paragraph started below goes under the caption and the caption goes with its image.
    private func endWithCaption(_ leaf: SelectionRules.Leaf) -> Int {
        guard leaf.kind == .attachments, let caption = engine.attachmentRuns.first(where: { $0.range == leaf.range })?.caption,
              caption < engine.document.lines.count else { return leaf.range.upperBound }
        return engine.document.lines[caption].end
    }

    /// Backspace or Delete on a selected component: it goes with its line, as one named undo
    /// step. Backspace leaves the caret at the end of the line above, Delete at the start of
    /// the line below.
    func deleteUnit(_ leaf: SelectionRules.Leaf, forward: Bool) {
        let r = leaf.range.lowerBound..<endWithCaption(leaf)
        let range = !forward && r.lowerBound > 0 ? (r.lowerBound - 1)..<r.upperBound : deletionRange(of: r)
        let name = deleteName(leaf)
        apply(TextEdit(range: range, replacement: "", selection: range.lowerBound..<range.lowerBound))
        undoManager?.setActionName(name)
    }

    /// Backspace at the start of the line after a component, or Delete at the end of the line
    /// before one: the component becomes the selection and no text joins it. An empty line
    /// goes away first. False when the caret isn't at such an edge.
    func deleteAtUnitEdge(forward: Bool) -> Bool {
        let sel = textSelection
        guard sel.length == 0 else { return false }
        let text = engine.storage.string as NSString
        let full = text.lineRange(for: NSRange(location: sel.location, length: 0))
        let hasNewline = full.length > 0 && text.character(at: NSMaxRange(full) - 1) == 10
        let end = NSMaxRange(full) - (hasNewline ? 1 : 0)
        let rules = engine.selectionRules
        let leaf = forward ? (sel.location == end ? rules.leafAfter(lineEndAt: end) : nil)
                           : (sel.location == full.location ? rules.leafBefore(lineStartAt: full.location) : nil)
        guard let leaf else { return false }
        guard end == full.location else {
            textSelection = NSRange(location: leaf.range.lowerBound, length: leaf.range.count)
            return true
        }
        // The empty line's own newline, or the one before it on the page's last line.
        let gone = hasNewline ? end..<(end + 1) : (full.location - 1)..<full.location
        let shift = forward ? -1 : 0
        apply(TextEdit(range: gone, replacement: "", selection: (leaf.range.lowerBound + shift)..<(leaf.range.upperBound + shift)))
        return true
    }

    /// Forward delete. False when the platform's own delete should run.
    func handleDeleteForward() -> Bool {
        guard !hasComposition else { return false }
        if let unit = selectedUnit {
            deleteUnit(unit, forward: true)
            return true
        }
        if deleteAtUnitEdge(forward: true) || deleteAtCodeEdge(forward: true) || deleteInline(forward: true) { return true }
        return runCommand { EditCommands.deleteForward(text: $0, document: $1, selection: $2) }
    }

    /// Backspace or Delete next to inline syntax: a page link or a date is selected first, a
    /// hidden mark is never cut in half, and a span left empty loses its marks. False when
    /// the platform's own delete does the right thing.
    func deleteInline(forward: Bool) -> Bool {
        guard let deletion = EditCommands.inlineDelete(text: engine.storage.string as NSString, rules: engine.selectionRules,
                                                       selection: selectionRange, forward: forward) else { return false }
        switch deletion {
        case .select(let range): textSelection = NSRange(location: range.lowerBound, length: range.count)
        case .edit(let edit): apply(edit)
        }
        return true
    }

    /// Backspace or Delete where it would join text to a code block's fence: the caret moves
    /// across the fence and nothing is deleted, or (Backspace at the start of the code) the
    /// fences go. False away from a code block's edges.
    func deleteAtCodeEdge(forward: Bool) -> Bool {
        let sel = textSelection
        guard sel.length == 0, let edge = engine.selectionRules.codeEdge(at: sel.location, forward: forward) else { return false }
        switch edge {
        case .stay: break
        case .move(let to): textSelection = NSRange(location: to, length: 0)
        case .unwrap(let block):
            apply(EditCommands.unwrapCode(text: engine.storage.string as NSString, document: engine.document, block: block))
            undoManager?.setActionName("Remove Code Block")
        }
        return true
    }

    /// A new, empty paragraph under a selected component, with the caret in it.
    func breakBelowUnit(_ leaf: SelectionRules.Leaf) {
        let at = endWithCaption(leaf)
        apply(TextEdit(range: at..<at, replacement: "\n", selection: (at + 1)..<(at + 1)))
    }

    /// Text typed (or the first keystroke of a composition) while a component is the selection
    /// starts a paragraph below it: a stray key never replaces a table. Return opens the
    /// component instead. True when the key was used up.
    func typeOnUnit(_ text: String?) -> Bool {
        guard !isLoading, !hasComposition, let unit = selectedUnit else { return false }
        if text == "\n" || text == "\r" {
            openUnit(unit)
            return true
        }
        #if os(macOS)
        // Space on an image or a file: Quick Look, as in Finder.
        if text == " ", unit.kind == .attachments {
            openUnit(unit)
            return true
        }
        #endif
        breakBelowUnit(unit)
        return false
    }

    /// Text typed over a selection that is a whole span with its marks keeps the marks, as
    /// Notes keeps bold (`EditCommands.typeOverSpan`). `text` nil: the first keystroke of a
    /// composition, which goes on inside the emptied span. True when it edited the text.
    func typeOverSpan(_ text: String?) -> Bool {
        guard !isLoading, !hasComposition, text != "\n", text != "\r", text != "\t",
              let edit = EditCommands.typeOverSpan(text: engine.storage.string as NSString, rules: engine.selectionRules,
                                                   selection: selectionRange, typed: text ?? "") else { return false }
        apply(edit)
        return true
    }

    /// Return on a selected component: Quick Look for an image or a file, the LaTeX for a
    /// formula, the first cell for a table, a paragraph below for a rule.
    func openUnit(_ leaf: SelectionRules.Leaf) {
        switch leaf.kind {
        case .attachments:
            if let source = engine.attachmentRuns.first(where: { $0.range == leaf.range })?.sources.first {
                callbacks.openAttachment?(source)
            }
        case .math:
            // The end of the formula's last line, inside the closing `$$`.
            let text = engine.storage.string as NSString
            let source = text.substring(with: NSRange(location: leaf.range.lowerBound, length: leaf.range.count))
            let tail = source.hasSuffix("\n$$") ? 3 : source.hasSuffix("$$") ? 2 : 0
            openSource(at: leaf.range.upperBound - tail)
        case .rule:
            breakBelowUnit(leaf)
        case .table, .embed:
            if !focusUnitView(leaf) { breakBelowUnit(leaf) }
        }
    }

    /// Puts the caret inside a component's source, which then shows as text until the caret leaves.
    func openSource(at caret: Int) {
        isOpeningSource = true
        engine.sourceOpen = true
        textSelection = NSRange(location: caret, length: 0)
        isOpeningSource = false
        flushStyles()
    }

    /// Esc while a component's source is open: the component is selected again. False when no source is open.
    func closeOpenSource() -> Bool {
        let sel = textSelection
        guard engine.sourceOpen, sel.length == 0, !hasComposition, let leaf = engine.selectionRules.leaf(at: sel.location) else { return false }
        engine.sourceOpen = false
        textSelection = NSRange(location: leaf.range.lowerBound, length: leaf.range.count)
        return true
    }
}
