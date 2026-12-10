import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Selecting and moving by structure (ideas 5.1–5.3, 5.5, 5.8, 5.11, 5.12), the same on the
/// Mac and the iPhone. The pure rules are `EditCommands` (StructureCommands.swift) and
/// `Folding`; this applies them, and the menus, keys and the iPhone's bar call these.
extension BitTextView {

    // MARK: - Expand and shrink a selection

    /// Expand Selection: word → styled span → line → list item → block → section → page.
    /// False when the selection is already the whole page (or text is being composed).
    @discardableResult
    public func expandSelection() -> Bool {
        guard !hasComposition, !engine.document.lines.isEmpty else { return false }
        let sel = selectionRange
        let origin = engine.expansion.flatMap { $0.last == sel ? $0.origin : nil }
        guard let next = EditCommands.expandSelection(text: engine.storage.string as NSString, document: engine.document,
                                                      rules: engine.selectionRules, selection: sel, origin: origin) else { return false }
        selectByCommand(next)
        engine.expansion = (origin ?? sel, selectionRange)
        return true
    }

    /// Shrink Selection: back down the steps Expand Selection took, to where it began.
    @discardableResult
    public func shrinkSelection() -> Bool {
        guard !hasComposition, !engine.document.lines.isEmpty else { return false }
        let sel = selectionRange
        let origin = engine.expansion.flatMap { $0.last == sel ? $0.origin : nil }
        guard let next = EditCommands.shrinkSelection(text: engine.storage.string as NSString, document: engine.document,
                                                      rules: engine.selectionRules, selection: sel, origin: origin) else { return false }
        selectByCommand(next)
        engine.expansion = origin.map { ($0, selectionRange) }
        return true
    }

    /// Select Line (⌘L): the caret's line, marker and all; again, the next line too.
    public func selectLine() {
        guard !hasComposition, let r = EditCommands.selectLine(document: engine.document, rules: engine.selectionRules,
                                                                selection: selectionRange) else { return }
        selectByCommand(r)
    }

    /// Select Paragraph: the block the caret is in (a whole list, quote, code block or run of text).
    public func selectParagraph() {
        guard !hasComposition, let r = EditCommands.selectParagraph(document: engine.document, rules: engine.selectionRules,
                                                                     selection: selectionRange) else { return }
        selectByCommand(r)
    }

    /// A selection a command chose: shown, kept on screen, the caret solid.
    func selectByCommand(_ r: Range<Int>) {
        textSelection = NSRange(location: r.lowerBound, length: r.count)
        let sel = textSelection
        scrollRangeToVisible(NSRange(location: sel.location, length: 0))
        resetCaretBlink()
    }

    // MARK: - Move a line or a block

    /// Move Line Up / Down (⌥⌘↑ / ⌥⌘↓, the iPhone bar's swipe): the lines the selection touches
    /// pass the line or block beyond them, as one undo step. False when nothing moved.
    @discardableResult
    public func moveLines(up: Bool) -> Bool {
        guard !hasComposition, isEditable else { return false }
        let moved = runCommand { EditCommands.moveLines(text: $0, document: $1, selection: $2, up: up) }
        guard moved else { return false }
        undoManager?.setActionName(up ? "Move Line Up" : "Move Line Down")
        resetCaretBlink()
        return true
    }

    // MARK: - Make List / Tasks / Numbered / Table

    /// Make List, Make Tasks, Make Numbered (the edit and context menus, on several lines).
    public func makeList(_ kind: EditCommands.ListKind) {
        guard !hasComposition, runCommand({ EditCommands.makeList(kind, text: $0, document: $1, selection: $2) }) else { return }
        let name = switch kind { case .bullets: "Make List"; case .tasks: "Make Tasks"; case .numbered: "Make Numbered List" }
        undoManager?.setActionName(name)
    }

    /// Make Table: the selected lines become a table (tabs or commas split the cells).
    public func makeTable() {
        guard !hasComposition, runCommand({ EditCommands.makeTable(text: $0, document: $1, selection: $2) }) else { return }
        undoManager?.setActionName("Make Table")
    }

    /// Whether the selection runs over more than one line (Make List and Make Table show then).
    public var selectsSeveralLines: Bool {
        let sel = selectionRange
        guard !sel.isEmpty, !engine.document.lines.isEmpty else { return false }
        let doc = engine.document
        var b = doc.lineIndex(containing: sel.upperBound)
        if b > 0, sel.upperBound == doc.lines[b].start { b -= 1 }
        return b > doc.lineIndex(containing: sel.lowerBound)
    }

    /// Link to Section: `[[#`, whose completion lists the page's headings (a title before the
    /// `#` lists another page's).
    public func startSectionLink() {
        runCommand { text, _, selection in EditCommands.link(text: text, selection: selection, section: true) }
    }

    // MARK: - Smart Home

    /// ⌘← where the platform would go to `lineStart` (the start of the caret's line as shown):
    /// the start of the line's text first, then the line's own start. Nil when the platform's
    /// own move is right (a wrapped line's later rows, a range).
    func smartHomeTarget(from caret: Int, platformTarget: Int) -> Int? {
        guard !engine.document.lines.isEmpty else { return nil }
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: caret)]
        let rules = engine.selectionRules
        // Only from the line's first row: a wrapped row's start is its own.
        guard platformTarget <= rules.contentStart(ofLineAt: line.start), platformTarget >= line.start else { return nil }
        return EditCommands.smartHome(text: engine.storage.string as NSString, document: doc, rules: rules, caret: caret)
    }

    // MARK: - Folding

    /// Folds or unfolds the heading at line `i`.
    public func toggleFold(line i: Int) {
        let doc = engine.document
        guard i < doc.lines.count else { return }
        var starts = engine.folds.headings
        let s = doc.lines[i].start
        if starts.contains(s) { starts.remove(s) } else { starts.insert(s) }
        setFolds(starts)
    }

    /// Fold (⌥⌘←) or Unfold (⌥⌘→) the caret's section; with `all`, every heading.
    public func fold(_ fold: Bool, all: Bool) {
        let doc = engine.document
        guard !doc.lines.isEmpty, !hasComposition else { return }
        if all {
            setFolds(fold ? Set(Folding.headings(doc, engine.storage.string as NSString).map { doc.lines[$0.line].start }) : [])
            return
        }
        let line = doc.lineIndex(containing: textSelection.location)
        var starts = engine.folds.headings
        if fold {
            guard let h = Folding.heading(doc, containing: line), Folding.sectionLines(doc, heading: h) != nil else { return }
            // Already folded: the heading above folds next, as pressing again in an outline does.
            if starts.contains(doc.lines[h].start), let outer = EditCommands.enclosingHeadings(doc, line: h).dropFirst().first(where: {
                Folding.sectionLines(doc, heading: $0) != nil && !starts.contains(doc.lines[$0].start)
            }) {
                starts.insert(doc.lines[outer].start)
            } else {
                starts.insert(doc.lines[h].start)
            }
        } else {
            let heading = Folding.heading(doc, containing: line)
            guard let h = heading, starts.contains(doc.lines[h].start) else { return }
            starts.remove(doc.lines[h].start)
        }
        setFolds(starts)
    }

    /// Whether any heading is folded, and whether the caret's section can fold or unfold (menus).
    public var hasFolds: Bool { !engine.folds.headings.isEmpty }

    public var canFoldAtCaret: Bool {
        let doc = engine.document
        guard !doc.lines.isEmpty, let h = Folding.heading(doc, containing: doc.lineIndex(containing: textSelection.location)) else { return false }
        return Folding.sectionLines(doc, heading: h) != nil
    }

    public var canUnfoldAtCaret: Bool {
        let doc = engine.document
        guard !doc.lines.isEmpty, let h = Folding.heading(doc, containing: doc.lineIndex(containing: textSelection.location)) else { return false }
        return engine.folds.headings.contains(doc.lines[h].start)
    }

    /// Folds exactly the headings starting at `starts`; a caret the folds would hide moves to
    /// the end of the heading that hides it.
    func setFolds(_ starts: Set<Int>) {
        let doc = engine.document
        guard let changed = engine.folds.set(starts, doc) else { return }
        let sel = textSelection
        let line = doc.lineIndex(containing: sel.location)
        if let h = engine.folds.foldedHeading(hiding: line) {
            textSelection = NSRange(location: doc.lines[h].end, length: 0)
        }
        foldsChanged(changed)
        engine.saveFolds()
        updateFoldMarks()
        resetCaretBlink()
    }

    /// The folds changed what lies in `range`: those lines are laid out again (or left out), the
    /// height is measured again, and what lies over the text moves.
    func foldsChanged(_ range: Range<Int>) {
        updateFoldMarks()
        guard let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let a = cm.location(cm.documentRange.location, offsetBy: range.lowerBound),
              let b = cm.location(cm.documentRange.location, offsetBy: min(range.upperBound, engine.storage.length)),
              let r = NSTextRange(location: a, end: b) else { return }
        tlm.invalidateLayout(for: r)
        let controller = tlm.textViewportLayoutController
        controller.delegate?.textViewportLayoutControllerReceivedSetNeedsLayout?(controller)
        #if os(macOS)
        needsLayout = true
        needsDisplay = true
        #else
        linesMayHaveMoved = true
        setNeedsLayout()
        #endif
        controller.layoutViewport()
        if automaticFullLayout, !isLoading { fullLayout.start(tlm) }
        setNeedsOverlayLayout()
    }

    /// A selection that lands in a folded section unfolds it (typing, Find and the caret
    /// going there). A range that covers a fold whole keeps it.
    func unfoldForSelection(_ r: Range<Int>) {
        let folds = engine.folds
        guard !folds.headings.isEmpty, !isLoading else { return }
        let doc = engine.document
        var starts = folds.headings
        for end in Set([r.lowerBound, r.upperBound]) {
            let i = doc.lineIndex(containing: min(end, doc.utf16Count))
            // A range's end at a hidden line's start belongs to the line before.
            if !r.isEmpty, end == r.upperBound, end == doc.lines[i].start, i > 0, !folds.hides(lineStart: doc.lines[i - 1].start) { continue }
            for s in folds.sections where s.lines.contains(i) { starts.remove(doc.lines[s.heading].start) }
        }
        guard starts != folds.headings, let changed = folds.set(starts, doc) else { return }
        foldsChanged(changed)
        engine.saveFolds()
        #if os(macOS)
        if !r.isEmpty { showFindIndicatorSoon(NSRange(location: r.lowerBound, length: r.count)) }
        #endif
    }

    /// The chevron shows beside a folded heading, and beside the heading under the pointer (Mac)
    /// or the caret's (iPhone, while editing).
    func updateFoldMarks() {
        let doc = engine.document
        var marks = FoldMarks(folded: engine.folds.headings, shown: nil)
        #if os(macOS)
        marks.shown = engine.foldHover
        #else
        if isEditingText, !doc.lines.isEmpty {
            let i = doc.lineIndex(containing: textSelection.location)
            if case .heading = doc.lines[i].style.block, Folding.sectionLines(doc, heading: i) != nil { marks.shown = doc.lines[i].start }
        }
        #endif
        let old = engine.layoutDelegate.folds
        guard marks != old else { return }
        engine.layoutDelegate.folds = marks
        var starts = old.folded.symmetricDifference(marks.folded)
        if old.shown != marks.shown { for s in [old.shown, marks.shown].compactMap({ $0 }) { starts.insert(s) } }
        for s in starts where s < engine.storage.length { _ = redrawFragments(in: s..<(s + 1)) }
    }

    /// The heading line whose chevron is at `point` (view coordinates): in the margin before a
    /// heading that can fold, the height of its line. Nil elsewhere.
    func foldChevronLine(at point: CGPoint) -> Int? {
        let doc = engine.document
        guard point.x < textOrigin.x + 2, point.x > textOrigin.x - EditorMetrics.foldReach, let i = foldableHeading(atY: point.y) else { return nil }
        #if os(iOS)
        // The iPhone's chevron shows only on a folded heading or the caret's.
        let marks = engine.layoutDelegate.folds
        guard marks.folded.contains(doc.lines[i].start) || marks.shown == doc.lines[i].start else { return nil }
        #endif
        return i
    }

    /// The heading line at `y` (view coordinates) that can fold, or nil.
    func foldableHeading(atY y: CGFloat) -> Int? {
        let doc = engine.document
        let local = CGPoint(x: 1, y: y - textOrigin.y)
        guard !doc.lines.isEmpty, let tlm = textLayoutManager, let cm = tlm.textContentManager,
              let fragment = tlm.textLayoutFragment(for: local),
              fragment.layoutFragmentFrame.minY <= local.y, local.y < fragment.layoutFragmentFrame.maxY else { return nil }
        let offset = cm.offset(from: cm.documentRange.location, to: fragment.rangeInElement.location)
        let i = doc.lineIndex(containing: offset)
        guard case .heading = doc.lines[i].style.block, !doc.lines[i].style.isTitle, Folding.sectionLines(doc, heading: i) != nil else { return nil }
        return i
    }

    #if os(macOS)
    /// The pointer over a heading that can fold (its line, or the margin before it): its chevron shows.
    func updateFoldHover(at p: CGPoint) {
        var hover: Int?
        if p.x > textOrigin.x - EditorMetrics.foldReach, let i = foldableHeading(atY: p.y) { hover = engine.document.lines[i].start }
        guard hover != engine.foldHover else { return }
        engine.foldHover = hover
        updateFoldMarks()
    }
    #endif

    // MARK: - The caret after a jump

    /// The caret shows solid after a command moved it (a line moved, a selection grew, a fold),
    /// instead of blinking off right then.
    func resetCaretBlink() {
        #if os(macOS)
        updateInsertionPointStateAndRestartTimer(true)
        #else
        func cursor(in view: UIView) -> UITextCursorView? {
            for sub in view.subviews {
                if let c = sub as? UITextCursorView { return c }
                if let c = cursor(in: sub) { return c }
            }
            return nil
        }
        cursor(in: self)?.resetBlinkAnimation()
        #endif
    }
}
