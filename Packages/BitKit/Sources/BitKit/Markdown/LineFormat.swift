import Foundation

extension EditCommands {

    /// What Format ▸ Heading, Bulleted List … make of a line (the Mac's
    /// Format menu; the slash commands write the same markers).
    public enum LineFormat: Sendable, CaseIterable {
        case body, heading, subheading, bullet, numbered, task, quote

        /// The format a parsed line has now (nil: one these commands leave alone).
        static func of(_ style: LineStyle) -> LineFormat? {
            if style.isTitle { return nil }
            switch style.block {
            case .blank, .paragraph: return .body
            case .heading(let level): return level <= 2 ? .heading : .subheading
            case .bullet: return .bullet
            case .ordered: return .numbered
            case .task: return .task
            case .quote: return .quote
            default: return nil
            }
        }
    }

    /// The format of the caret's line (Format menu check marks).
    public static func lineFormat(document doc: MarkdownDocument, at offset: Int) -> LineFormat? {
        guard !doc.lines.isEmpty else { return nil }
        return LineFormat.of(doc.lines[doc.lineIndex(containing: offset)].style)
    }

    /// Gives every line the selection touches `format`, or takes it back to
    /// body text when they all have it already (the menu item toggles).
    /// The title, code, math, tables and attachment lines are left as they are.
    /// A list keeps its indent; numbers count up from 1; a checked task stays checked.
    public static func setLineFormat(_ format: LineFormat, text: NSString, document doc: MarkdownDocument,
                                     selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let first = doc.lineIndex(containing: selection.lowerBound)
        // A selection that ends at the start of a line doesn't take that line.
        let lastOffset = selection.isEmpty ? selection.lowerBound : max(selection.lowerBound, selection.upperBound - 1)
        let last = max(first, doc.lineIndex(containing: lastOffset))
        let lines = Array(doc.lines[first...last])
        let formats = lines.map { LineFormat.of($0.style) }
        guard formats.contains(where: { $0 != nil }) else { return nil }
        let target: LineFormat = formats.allSatisfy({ $0 == nil || $0 == format }) && format != .body ? .body : format

        var out: [String] = []
        var number = 1
        var caretShift = 0
        for (line, current) in zip(lines, formats) {
            let s = lineText(text, line)
            guard current != nil else { out.append(s); continue }
            let units = Array(s.utf16)
            let content = String(decoding: units[min(line.style.contentStart, units.count)...], as: UTF16.self)
            let indent = line.style.block.listIndent.map { _ in String(s.prefix { $0 == " " || $0 == "\t" }) } ?? ""
            let prefix: String
            switch target {
            case .body: prefix = ""
            case .heading: prefix = "## "
            case .subheading: prefix = "### "
            case .bullet: prefix = indent + "- "
            case .numbered: prefix = indent + "\(number). "; number += 1
            case .task:
                if case .task(_, let checked) = line.style.block { prefix = indent + (checked ? "- [x] " : "- [ ] ") }
                else { prefix = indent + "- [ ] " }
            case .quote: prefix = "> "
            }
            let new = prefix + content
            if line.start <= selection.lowerBound, selection.lowerBound <= line.end {
                caretShift = (prefix as NSString).length - line.style.contentStart
            }
            out.append(new)
        }
        let range = lines[0].start..<lines[lines.count - 1].end
        let replacement = out.joined(separator: "\n")
        guard text.substring(with: NSRange(location: range.lowerBound, length: range.count)) != replacement else { return nil }
        if selection.isEmpty {
            let lineStart = lines[0].start
            let caret = max(lineStart, min(selection.lowerBound + caretShift, range.lowerBound + (replacement as NSString).length))
            return TextEdit(range: range, replacement: replacement, selection: caret..<caret)
        }
        return TextEdit(range: range, replacement: replacement, selection: range.lowerBound..<(range.lowerBound + (replacement as NSString).length))
    }

    // MARK: - Reschedule (Tasks)

    /// A task line's date set to `iso` (Tasks ▸ Reschedule): its first date is
    /// replaced (a repeat rule after it stays), or ` @iso` goes at the end of
    /// the line. Returns the new body, nil when line `index` isn't a task.
    public static func setTaskDate(in body: String, line index: Int, to iso: String) -> String? {
        let ns = body as NSString
        let doc = MarkdownDocument(text: ns)
        guard index < doc.lines.count, case .task = doc.lines[index].style.block else { return nil }
        let line = doc.lines[index]
        let edit: NSRange
        let replacement: String
        if let run = line.style.runs.first(where: { $0.style.contains(.date) && $0.payload.map(LineParser.isISODate) == true }) {
            edit = NSRange(location: line.start + run.range.lowerBound, length: run.range.count)
            replacement = iso
        } else {
            let s = lineText(ns, line)
            let trailing = s.utf16.reversed().prefix { $0 == 0x20 || $0 == 0x09 }.count
            let trimmed = s.utf16.count - trailing
            edit = NSRange(location: line.start + trimmed, length: s.utf16.count - trimmed)
            replacement = " @" + iso
        }
        return ns.replacingCharacters(in: edit, with: replacement)
    }

    /// A task line's dates taken off (Tasks ▸ Reschedule ▸ Remove Date, a drop on No Date):
    /// each `@date` goes with its `@` and the space before it (after it, when the date
    /// leads the text), so no later date becomes its due date. Returns the new body; nil
    /// when line `index` isn't a task, has no date, or repeats (the rule needs its date).
    public static func clearTaskDate(in body: String, line index: Int) -> String? {
        guard var out = clearFirstTaskDate(in: body, line: index) else { return nil }
        for _ in 0..<32 {
            guard let next = clearFirstTaskDate(in: out, line: index) else { break }
            out = next
        }
        return out
    }

    private static func clearFirstTaskDate(in body: String, line index: Int) -> String? {
        let ns = body as NSString
        let doc = MarkdownDocument(text: ns)
        guard index < doc.lines.count, case .task = doc.lines[index].style.block else { return nil }
        let line = doc.lines[index]
        let units = ns.utf16Units(in: line.start..<line.end)
        guard EditCommands.repeatingDate(line.style, units: units) == nil,
              let run = line.style.runs.first(where: { $0.style.contains(.date) && $0.payload.map(LineParser.isISODate) == true }),
              run.range.lowerBound > 0, units[run.range.lowerBound - 1] == 0x40 else { return nil }
        func isBlank(_ u: UInt16) -> Bool { u == 0x20 || u == 0x09 }
        var lower = run.range.lowerBound - 1, upper = run.range.upperBound
        var before = lower
        while before > line.style.contentStart, isBlank(units[before - 1]) { before -= 1 }
        if before < lower {
            lower = before
            // Last on the line: the blanks after it go too.
            if units[upper...].allSatisfy(isBlank) { upper = units.count }
        } else {
            while upper < units.count, isBlank(units[upper]) { upper += 1 }
        }
        return ns.replacingCharacters(in: NSRange(location: line.start + lower, length: upper - lower), with: "")
    }
}
