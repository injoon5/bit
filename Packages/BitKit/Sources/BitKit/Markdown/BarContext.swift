import Foundation

/// What the iPhone formatting bar's trailing group offers where the caret is (ideas 2D). The
/// leading buttons never change; only this group does, and only with the selection.
public enum BarContext: Sendable, Hashable {
    /// Plain text: Attach (or Indent where there's nothing to attach).
    case text
    /// A list item: Indent (touch and hold for Outdent).
    case list
    /// Words selected on one line: Expand Selection (touch and hold for Shrink).
    case selection
    /// Several lines selected: Indent, with Outdent and Make List / Tasks / Numbered on hold.
    case lines
    /// A table selected (iPhone tables are one unit): Add Row, Add Column.
    case table
    /// Inside code: a backtick key.
    case code
}

extension EditCommands {

    /// The bar's context for `selection`.
    public static func barContext(text: NSString, document doc: MarkdownDocument, rules: SelectionRules,
                                  selection: Range<Int>) -> BarContext {
        guard !doc.lines.isEmpty, selection.upperBound <= text.length else { return .text }
        if let leaf = rules.leaf(at: selection.lowerBound), leaf.kind == .table, leaf.range.overlaps(selection) || leaf.range == selection {
            return .table
        }
        let lines = touchedLines(doc, selection)
        if !selection.isEmpty, lines.count > 1 { return .lines }
        let context = TypingRules.context(text: text, document: doc, at: selection.lowerBound)
        if context == .code, selection.isEmpty || TypingRules.context(text: text, document: doc, at: selection.upperBound) == .code {
            return .code
        }
        if !selection.isEmpty { return .selection }
        switch doc.lines[doc.lineIndex(containing: selection.lowerBound)].style.block {
        case .bullet, .ordered, .task: return .list
        default: return .text
        }
    }

    /// Add Row / Add Column on the bar: the table the selection is in (or on) grows by an empty
    /// row at its end, or an empty column at its right; the table stays selected.
    public static func extendTable(text: NSString, document doc: MarkdownDocument, rules: SelectionRules,
                                   selection: Range<Int>, column: Bool) -> TextEdit? {
        guard let leaf = rules.leaf(at: selection.lowerBound), leaf.kind == .table else { return nil }
        let source = text.substring(with: NSRange(location: leaf.range.lowerBound, length: leaf.range.count))
        guard var table = PipeTable.parse(source.components(separatedBy: "\n")) else { return nil }
        if column { table.insertColumn(at: table.columnCount) } else { table.appendRow() }
        let replacement = table.markdown()
        let end = leaf.range.lowerBound + (replacement as NSString).length
        return TextEdit(range: leaf.range, replacement: replacement, selection: leaf.range.lowerBound..<end)
    }
}
