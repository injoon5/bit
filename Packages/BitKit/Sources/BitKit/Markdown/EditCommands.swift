import Foundation

/// A text change computed by `EditCommands`: replace `range` (UTF-16, in the
/// text before the edit) with `replacement`, then select `selection`.
public struct TextEdit: Sendable, Equatable {
    public var range: Range<Int>
    public var replacement: String
    public var selection: Range<Int>

    public init(range: Range<Int>, replacement: String, selection: Range<Int>) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }

    /// An edit that changes nothing but consumes the key (e.g. backspace at the title's start).
    public static func none(at caret: Int) -> TextEdit { TextEdit(range: caret..<caret, replacement: "", selection: caret..<caret) }
    public var isNoOp: Bool { range.isEmpty && replacement.isEmpty }
}

/// What the caret is completing: `[[query` or `@query`.
public enum CompletionTrigger: Sendable, Equatable {
    /// `range` covers `[[query` (from the brackets to the caret).
    case link(range: Range<Int>, query: String)
    /// `range` covers `@query`.
    case date(range: Range<Int>, query: String)
    /// `range` covers `/query` (slash commands).
    case slash(range: Range<Int>, query: String)

    public var range: Range<Int> {
        switch self { case .link(let r, _), .date(let r, _), .slash(let r, _): r }
    }
}

/// Editor commands as pure functions of (text, parse, selection), shared by
/// the Mac and iPhone editors. The views apply the returned `TextEdit` through
/// their undo-aware replace path.
public enum EditCommands {

    // MARK: - Helpers

    static func lineText(_ text: NSString, _ line: MarkdownDocument.Line) -> String {
        text.substring(with: NSRange(location: line.start, length: line.length))
    }

    /// Indent columns and the marker prefix length (after the indent) of a list line.
    static func listInfo(_ style: LineStyle, _ s: String) -> (indent: Int, leading: Int, unit: Int)? {
        let leading = s.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
        switch style.block {
        case .bullet(let indent), .task(let indent, _): return (indent, leading, 2)
        case .ordered(let indent, _): return (indent, leading, max(2, style.contentStart - leading))
        default: return nil
        }
    }

    // MARK: - Return

    /// Return in a list, task or quote line continues it; Return on an empty
    /// item ends the list (outdenting first if it is nested). `nil` = default.
    /// New Task (Tasks' + on iPhone, File ▸ New Task on the Mac): an empty
    /// task line at the end of the text (on a line of its own), the caret after its box.
    public static func taskAtEnd(text: NSString) -> TextEdit {
        let n = text.length
        let insert = (n == 0 || text.hasSuffix("\n") ? "" : "\n") + "- [ ] "
        let end = n + (insert as NSString).length
        return TextEdit(range: n..<n, replacement: insert, selection: end..<end)
    }

    public static func newline(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        let line = doc.lines[index]
        guard doc.lineIndex(containing: selection.upperBound) == index else { return nil }
        let style = line.style
        let s = lineText(text, line)
        let caretRel = selection.lowerBound - line.start
        guard caretRel >= style.contentStart || style.contentStart == line.length else { return nil }

        // At the start of a heading's text: the new line opens above, so the heading keeps
        // its marks and its text. (The title is line one: it has no line above.)
        if case .heading = style.block, index > 0, selection.isEmpty, caretRel == style.contentStart, style.contentStart < line.length {
            let caret = selection.lowerBound + 1
            return TextEdit(range: line.start..<line.start, replacement: "\n", selection: caret..<caret)
        }
        // Code keeps the indentation before the caret.
        if case .code = style.block {
            let indentation = String(s.prefix { $0 == " " || $0 == "\t" }.prefix(caretRel))
            guard !indentation.isEmpty else { return nil }
            let caret = selection.lowerBound + 1 + indentation.utf16.count
            return TextEdit(range: selection, replacement: "\n" + indentation, selection: caret..<caret)
        }

        let prefix: String
        var renumber: (end: Int, text: String)?
        switch style.block {
        case .bullet, .task, .ordered, .quote: break
        default: return nil
        }
        let content = String(s.utf16.dropFirst(style.contentStart)).map { String($0) } ?? ""
        let isEmptyItem = content.trimmingCharacters(in: .whitespaces).isEmpty
        if isEmptyItem && selection.isEmpty {
            if let info = listInfo(style, s), info.indent > 0 {
                return indent(text: text, document: doc, selection: selection, outdent: true)
            }
            return TextEdit(range: line.start..<line.end, replacement: "", selection: line.start..<line.start)
        }
        let leadingWS = String(s.prefix { $0 == " " || $0 == "\t" })
        let units = Array(s.utf16)
        switch style.block {
        case .bullet:
            prefix = leadingWS + String(decoding: [units[leadingWS.utf16.count]], as: UTF16.self) + " "
        case .task:
            prefix = leadingWS + String(decoding: [units[leadingWS.utf16.count]], as: UTF16.self) + " [ ] "
        case .ordered(let indent, let number):
            let delimiterIndex = style.contentStart - 2
            let delimiter = String(decoding: [units[delimiterIndex]], as: UTF16.self)
            prefix = leadingWS + "\(number + 1)" + delimiter + " "
            renumber = renumbered(text: text, document: doc, after: index, indent: indent, from: number + 2)
        case .quote:
            prefix = String(decoding: units[0..<style.contentStart], as: UTF16.self)
        default:
            return nil
        }
        let insert = "\n" + prefix
        let caret = selection.lowerBound + (insert as NSString).length
        guard let renumber else { return TextEdit(range: selection, replacement: insert, selection: caret..<caret) }
        let rest = text.substring(with: NSRange(location: selection.upperBound, length: line.end - selection.upperBound))
        return TextEdit(range: selection.lowerBound..<renumber.end, replacement: insert + rest + renumber.text, selection: caret..<caret)
    }

    /// The ordered items after line `index` at its level (`indent`), counted on from `next`:
    /// where the last of them ends, and the lines from the end of line `index` up to there
    /// with the new numbers. Deeper items between them stay as they are; anything else ends
    /// the list. Nil when no number changes.
    private static func renumbered(text: NSString, document doc: MarkdownDocument, after index: Int, indent: Int, from next: Int) -> (end: Int, text: String)? {
        var number = next
        var out = "", pending = ""
        var end: Int?
        var changed = false
        var i = index + 1
        while i < doc.lines.count {
            let line = doc.lines[i]
            let s = lineText(text, line)
            if case .ordered(indent, let old) = line.style.block {
                let units = Array(s.utf16)
                let leading = units.prefix { $0 == 0x20 || $0 == 0x09 }.count
                var digits = leading
                while digits < units.count, (0x30...0x39).contains(units[digits]) { digits += 1 }
                out += pending + "\n" + String(decoding: units[..<leading], as: UTF16.self) + "\(number)" + String(decoding: units[digits...], as: UTF16.self)
                pending = ""
                end = line.end
                changed = changed || old != number
                number += 1
            } else if let info = listInfo(line.style, s), info.indent > indent {
                pending += "\n" + s
            } else {
                break
            }
            i += 1
        }
        guard let end, changed else { return nil }
        return (end, out)
    }

    // MARK: - Tab / ⇧Tab

    /// Tab / ⇧Tab on list lines: one nesting level (CommonMark-correct: the
    /// parent item's content column). `nil` when no selected line is a list item.
    public static func indent(text: NSString, document doc: MarkdownDocument, selection: Range<Int>, outdent: Bool) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let lines = doc.lineIndices(touching: selection)
        var newLines: [String] = []
        var caretShift = 0
        var anyList = false
        for i in lines {
            let line = doc.lines[i]
            let s = lineText(text, line)
            guard let info = listInfo(line.style, s) else { newLines.append(s); continue }
            anyList = true
            let body = String(s.utf16.dropFirst(info.leading)).map { String($0) } ?? ""
            var target = info.indent
            if outdent {
                // Back to the nearest less-indented list item's column.
                target = 0
                var k = i - 1
                while k >= 0 {
                    let pl = doc.lines[k]
                    if let pi = listInfo(pl.style, lineText(text, pl)), pi.indent < info.indent { target = pi.indent; break }
                    if case .blank = pl.style.block { break }
                    k -= 1
                }
            } else {
                // Under the previous sibling: its indent + its marker width.
                var k = i - 1
                while k >= 0 {
                    let pl = doc.lines[k]
                    let ps = lineText(text, pl)
                    if let pi = listInfo(pl.style, ps) {
                        if pi.indent <= info.indent {
                            if pi.indent == info.indent { target = pi.indent + pi.unit }
                            break
                        }
                    } else { break }
                    k -= 1
                }
            }
            if i == lines.lowerBound { caretShift = target - info.leading }
            newLines.append(String(repeating: " ", count: target) + body)
        }
        guard anyList else { return nil }
        let first = doc.lines[lines.lowerBound]
        let last = doc.lines[lines.upperBound]
        let replacement = newLines.joined(separator: "\n")
        let range = first.start..<last.end
        // Nothing to go under, or already at the edge: the key is used up and nothing changes.
        if replacement == text.substring(with: NSRange(location: range.lowerBound, length: range.count)) {
            return .none(at: selection.lowerBound)
        }
        if lines.count == 1 && selection.isEmpty {
            let caret = max(first.start, selection.lowerBound + caretShift)
            return TextEdit(range: range, replacement: replacement, selection: caret..<caret)
        }
        return TextEdit(range: range, replacement: replacement,
                        selection: first.start..<(first.start + (replacement as NSString).length))
    }

    // MARK: - Backspace

    /// Backspace right after a block marker removes the whole marker (a list
    /// item becomes a paragraph; a nested one outdents first). At the title's
    /// start it does nothing. `nil` = default.
    public static func deleteBackward(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard selection.isEmpty, !doc.lines.isEmpty else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        let line = doc.lines[index]
        let style = line.style
        let rel = selection.lowerBound - line.start
        guard style.contentStart > 0, rel == style.contentStart else { return nil }
        if style.isTitle { return .none(at: selection.lowerBound) }
        switch style.block {
        case .bullet, .task, .ordered:
            let s = lineText(text, line)
            if let info = listInfo(style, s), info.indent > 0 {
                return indent(text: text, document: doc, selection: selection, outdent: true)
            }
            return TextEdit(range: line.start..<(line.start + style.contentStart), replacement: "",
                            selection: line.start..<line.start)
        case .quote, .heading:
            return TextEdit(range: line.start..<(line.start + style.contentStart), replacement: "",
                            selection: line.start..<line.start)
        default:
            return nil
        }
    }

    /// Forward delete at the end of a line with text, before a line that starts with a block
    /// marker: the next line's text joins this one without its marker (`- a` + `- b` gives
    /// `- ab`, not `- a- b`). `nil` = default.
    public static func deleteForward(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard selection.isEmpty, !doc.lines.isEmpty else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        let line = doc.lines[index]
        guard selection.lowerBound == line.end, line.hasNewline, index + 1 < doc.lines.count,
              line.length > line.style.contentStart else { return nil }
        let next = doc.lines[index + 1]
        switch (line.style.block, next.style.block) {
        case (.paragraph, _), (.heading, _), (.bullet, _), (.ordered, _), (.task, _), (.quote, _):
            break
        default:
            return nil
        }
        switch next.style.block {
        case .bullet, .task, .ordered, .quote, .heading:
            let marker = min(next.style.contentStart, next.length)
            guard marker > 0 else { return nil }
            return TextEdit(range: line.end..<(next.start + marker), replacement: "", selection: line.end..<line.end)
        default:
            return nil
        }
    }

    /// What Backspace or forward Delete does next to inline syntax, where deleting one
    /// character of source would break it.
    public enum InlineDeletion: Equatable, Sendable {
        /// A page link or a date next to the caret becomes the selection; the next press deletes it.
        case select(Range<Int>)
        case edit(TextEdit)
    }

    /// Marks are atomic. Next to a page link or a date: it is selected. At the inner edge of
    /// an open span (Backspace right after its opening mark, Delete right before its closing
    /// one): the marks go and the text stays. Across a hidden mark (Backspace right after
    /// bold text): the character beyond the mark goes, not half of the mark. And when a
    /// span's last character goes, its marks go with it. `nil` = default.
    public static func inlineDelete(text: NSString, rules: SelectionRules, selection: Range<Int>, forward: Bool) -> InlineDeletion? {
        let doc = rules.document
        guard selection.isEmpty, !doc.lines.isEmpty, selection.lowerBound <= text.length else { return nil }
        var p = selection.lowerBound
        let index = doc.lineIndex(containing: p)
        let line = doc.lines[index]
        let spans = rules.spans(ofLine: index)
        func pill(at p: Int) -> SelectionRules.Span? {
            spans.first { $0.kind == .pill && (forward ? $0.outer.lowerBound == p : $0.outer.upperBound == p) }
        }
        if let pill = pill(at: p) { return .select(pill.outer) }
        let open = spans.filter { $0.kind == .revealing && $0.close != nil && (forward ? $0.content.upperBound == p : $0.content.lowerBound == p) }
        if let s = open.min(by: { $0.outer.count < $1.outer.count }) {
            let content = text.substring(with: NSRange(location: s.content.lowerBound, length: s.content.count))
            let caret = s.outer.lowerBound + (forward ? s.content.count : 0)
            return .edit(TextEdit(range: s.outer, replacement: content, selection: caret..<caret))
        }
        // Across the marks between the caret and the nearest character of content.
        var crossed = false
        while let s = spans.first(where: { $0.kind != .pill && $0.close != nil && (forward ? $0.outer.lowerBound == p : $0.outer.upperBound == p) }) {
            p = forward ? s.content.lowerBound : s.content.upperBound
            crossed = true
        }
        if crossed, let pill = pill(at: p) { return .select(pill.outer) }
        guard forward ? p < line.end : p > line.start else { return nil }
        let character = text.rangeOfComposedCharacterSequence(at: forward ? p : p - 1)
        var r = character.location..<NSMaxRange(character)
        // All of a span's content: its marks go with it.
        var grew = false
        var changed = true
        while changed {
            changed = false
            for s in spans where s.kind != .pill && s.close != nil && r.lowerBound <= s.content.lowerBound && r.upperBound >= s.content.upperBound
                && !(r.lowerBound <= s.outer.lowerBound && r.upperBound >= s.outer.upperBound) {
                r = min(r.lowerBound, s.outer.lowerBound)..<max(r.upperBound, s.outer.upperBound)
                changed = true
                grew = true
            }
        }
        guard crossed || grew else { return nil }
        // A caret that was outside the span stays outside it: after the closing mark for
        // Backspace, before the opening one for Delete.
        let caret = grew || forward ? (grew ? r.lowerBound : selection.lowerBound) : selection.lowerBound - r.count
        return .edit(TextEdit(range: r, replacement: "", selection: caret..<caret))
    }

    /// Removes a code block's fences: its lines become text. The caret goes to where the code began.
    public static func unwrapCode(text: NSString, document doc: MarkdownDocument, block: SelectionRules.CodeBlock) -> TextEdit {
        let open = doc.lines[block.open]
        guard let c = block.close else {
            return TextEdit(range: open.start..<open.fullEnd, replacement: "", selection: open.start..<open.start)
        }
        let close = doc.lines[c]
        // The code without its last newline (the closing fence's own newline, if any, ends it).
        let codeStart = open.fullEnd
        let codeEnd = max(codeStart, close.start - 1)
        let code = c > block.open + 1 ? text.substring(with: NSRange(location: codeStart, length: codeEnd - codeStart)) : ""
        return TextEdit(range: open.start..<close.end, replacement: code, selection: open.start..<open.start)
    }

    // MARK: - Tasks

    /// Checks or unchecks a task. Checking a repeating task (`@2026-12-01
    /// every week`, 5-4) writes its next date instead and leaves it unchecked.
    public static func toggleTask(text: NSString, document doc: MarkdownDocument, line index: Int,
                                  today: String = DailyNotes.today()) -> TextEdit? {
        guard index < doc.lines.count else { return nil }
        let line = doc.lines[index]
        guard case .task(_, let checked) = line.style.block,
              let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }) else { return nil }
        let box = line.start + marker.range.lowerBound + 3
        if !checked, let (run, rule, _) = repeatingDate(line.style, units: text.utf16Units(in: line.start..<line.end)), let iso = run.payload {
            let next = rule.next(after: iso, today: today)
            let r = (line.start + run.range.lowerBound)..<(line.start + run.range.upperBound)
            return TextEdit(range: r, replacement: next, selection: box..<box)
        }
        return TextEdit(range: box..<(box + 1), replacement: checked ? " " : "x", selection: box..<box)
    }

    /// The first date run on a line that a repeat rule follows, the rule,
    /// and the rule's length in UTF-16 units from where the date run ends.
    public static func repeatingDate(_ style: LineStyle, units: [UInt16]) -> (run: StyleRun, rule: Recurrence, length: Int)? {
        for run in style.runs where run.style.contains(.date) {
            guard run.range.upperBound <= units.count else { continue }
            let after = String(decoding: units[run.range.upperBound...], as: UTF16.self)
            if let (rule, length) = Recurrence.parse(after: after) { return (run, rule, length) }
        }
        return nil
    }

    /// The same, on a stored body (for the "Due today" mirror). Returns the new body.
    public static func toggleTask(in body: String, line: Int, today: String = DailyNotes.today()) -> String? {
        let ns = body as NSString
        let doc = MarkdownDocument(text: ns)
        guard let edit = toggleTask(text: ns, document: doc, line: line, today: today) else { return nil }
        return ns.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement)
    }

    // MARK: - ⌘B / ⌘I / ⌘K

    /// Wraps the selection in `marker` (`**`, `*`), or unwraps it if it is
    /// already wrapped. An empty selection inserts a pair with the caret inside.
    public static func wrap(text: NSString, selection: Range<Int>, marker: String) -> TextEdit {
        let m = (marker as NSString).length
        let sel = NSRange(location: selection.lowerBound, length: selection.count)
        // The selection holds the marks (a range over a whole span takes them): unwrap inside it.
        let whole = text.substring(with: sel)
        if sel.length > 2 * m, whole.hasPrefix(marker), whole.hasSuffix(marker) {
            let stars = whole.prefix { $0 == "*" }.count
            let wrapped = marker.first == "*" ? (m == 2 ? stars >= 2 : stars % 2 == 1) : true
            if wrapped {
                let core = String(whole.dropFirst(marker.count).dropLast(marker.count))
                return TextEdit(range: selection, replacement: core,
                                selection: selection.lowerBound..<(selection.lowerBound + (core as NSString).length))
            }
        }
        if sel.location >= m, NSMaxRange(sel) + m <= text.length,
           text.substring(with: NSRange(location: sel.location - m, length: m)) == marker,
           text.substring(with: NSRange(location: NSMaxRange(sel), length: m)) == marker,
           // `*` inside `**`: don't unwrap half of a bold marker.
           !(m == 1 && sel.location >= 2 && text.substring(with: NSRange(location: sel.location - 2, length: 1)) == marker
             && (NSMaxRange(sel) + 1 >= text.length || text.substring(with: NSRange(location: NSMaxRange(sel) + 1, length: 1)) != marker)) {
            let inner = text.substring(with: sel)
            let start = sel.location - m
            return TextEdit(range: start..<(NSMaxRange(sel) + m), replacement: inner,
                            selection: start..<(start + sel.length))
        }
        let inner = text.substring(with: sel)
        // Keep surrounding spaces outside the markers (`** bold**` doesn't parse).
        let lead = inner.prefix { $0 == " " }
        let trail = inner.reversed().prefix { $0 == " " }
        let core = inner.trimmingCharacters(in: .whitespaces)
        if core.isEmpty {
            let caret = selection.lowerBound + m
            return TextEdit(range: selection, replacement: marker + inner + marker, selection: caret..<caret)
        }
        let replacement = String(lead) + marker + core + marker + String(trail)
        let start = selection.lowerBound + (String(lead) as NSString).length + m
        return TextEdit(range: selection, replacement: replacement, selection: start..<(start + (core as NSString).length))
    }

    /// ⌘K: start a page link. The selection becomes the completion query.
    public static func link(text: NSString, selection: Range<Int>) -> TextEdit {
        let inner = text.substring(with: NSRange(location: selection.lowerBound, length: selection.count))
            .replacingOccurrences(of: "\n", with: " ")
        let replacement = "[[" + inner
        let caret = selection.lowerBound + (replacement as NSString).length
        return TextEdit(range: selection, replacement: replacement, selection: caret..<caret)
    }

    /// Inserts a task marker at the start of the caret's line (or turns a bullet into a task).
    public static func makeTask(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let line = doc.lines[doc.lineIndex(containing: selection.lowerBound)]
        if line.style.isTitle { return nil }
        let s = lineText(text, line)
        let leading = s.utf16.prefix { $0 == 0x20 || $0 == 0x09 }.count
        switch line.style.block {
        case .task:
            // Already a task: back to a paragraph.
            let range = line.start..<(line.start + line.style.contentStart)
            let caret = max(line.start, selection.lowerBound - range.count)
            return TextEdit(range: range, replacement: "", selection: caret..<caret)
        case .bullet:
            let at = line.start + leading + 2
            return TextEdit(range: at..<at, replacement: "[ ] ", selection: (selection.lowerBound + 4)..<(selection.lowerBound + 4))
        default:
            let range = line.start..<(line.start + line.style.contentStart)
            let replacement = String(repeating: " ", count: leading) + "- [ ] "
            let delta = (replacement as NSString).length - range.count
            let caret = max(line.start + (replacement as NSString).length, selection.lowerBound + delta)
            return TextEdit(range: range, replacement: replacement, selection: caret..<caret)
        }
    }

    /// The keyboard bar's `#`: a paragraph becomes `## `, `##` becomes `###`,
    /// `###` (or deeper) goes back to a paragraph. The title line is left alone.
    public static func cycleHeading(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let line = doc.lines[doc.lineIndex(containing: selection.lowerBound)]
        if line.style.isTitle { return nil }
        let s = lineText(text, line)
        let hashes = s.utf16.prefix { $0 == 0x23 }.count
        let hasMarker = hashes > 0 && s.utf16.count > hashes && Array(s.utf16)[hashes] == 0x20
        let old = hasMarker ? hashes + 1 : 0
        let replacement = !hasMarker ? "## " : (hashes == 2 ? "### " : "")
        let delta = (replacement as NSString).length - old
        let caret = max(line.start + (replacement as NSString).length, selection.lowerBound + delta)
        return TextEdit(range: line.start..<(line.start + old), replacement: replacement, selection: caret..<caret)
    }

    // MARK: - Completion

    /// `[[query` or `@query` right before the caret, or `nil`.
    public static func completionTrigger(text: NSString, document doc: MarkdownDocument, caret: Int) -> CompletionTrigger? {
        guard !doc.lines.isEmpty, caret <= text.length else { return nil }
        let line = doc.lines[doc.lineIndex(containing: caret)]
        switch line.style.block {
        case .code, .codeFence: return nil
        default: break
        }
        let rel = caret - line.start
        guard rel > 0 else { return nil }
        let units = Array(text.substring(with: NSRange(location: line.start, length: rel)).utf16)
        // Inside a code span or an existing link: no completion.
        if line.style.runs.contains(where: { $0.style.contains(.code) && $0.range.lowerBound < rel && rel < $0.range.upperBound }) { return nil }
        if line.style.runs.contains(where: { $0.style.contains(.link) && $0.range.lowerBound <= rel && rel <= $0.range.upperBound }) { return nil }

        // `[[` with no `]]` or `|` after it.
        var i = units.count - 2
        while i >= 0 {
            if units[i] == A.rbracket && units[i + 1] == A.rbracket { break }
            if units[i] == A.lbracket && units[i + 1] == A.lbracket {
                let query = String(decoding: units[(i + 2)...], as: UTF16.self)
                if query.contains("|") || query.utf16.count > 80 { break }
                return .link(range: (line.start + i)..<caret, query: query)
            }
            i -= 1
        }

        if let slash = slashTrigger(units: units, line: line, caret: caret) { return slash }

        // `@` at a word start, then up to 16 date-ish characters with at most one space.
        var j = units.count - 1
        var spaces = 0
        while j >= 0, units.count - j <= 17 {
            let c = units[j]
            if c == A.at {
                let prevOK = j == 0 || !LineParser.isAlnum(units[j - 1])
                let query = String(decoding: units[(j + 1)...], as: UTF16.self)
                guard prevOK, !query.hasPrefix(" "), !query.hasSuffix("  ") else { return nil }
                // A complete ISO date is already a chip.
                if query.utf16.count == 10, line.style.runs.contains(where: { $0.style.contains(.date) && $0.range.upperBound == rel }) { return nil }
                return .date(range: (line.start + j)..<caret, query: query)
            }
            if c == A.space { spaces += 1; if spaces > 1 { return nil } }
            else if !(LineParser.isAlnum(c) || c == A.dash || c == A.slash) { return nil }
            j -= 1
        }
        return nil
    }
}
