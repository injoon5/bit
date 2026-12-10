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

/// What the caret is completing: `[[query`, `@query`, `/query`, `#query` or `:query`.
public enum CompletionTrigger: Sendable, Equatable {
    /// `range` covers `[[query` (from the brackets to the caret).
    case link(range: Range<Int>, query: String)
    /// `range` covers `@query`.
    case date(range: Range<Int>, query: String)
    /// `range` covers `/query` (slash commands).
    case slash(range: Range<Int>, query: String)
    /// `range` covers `#query` (the vault's tags).
    case tag(range: Range<Int>, query: String)
    /// `range` covers `:query` (emoji shortcodes, Mac only).
    case emoji(range: Range<Int>, query: String)

    public var range: Range<Int> {
        switch self { case .link(let r, _), .date(let r, _), .slash(let r, _), .tag(let r, _), .emoji(let r, _): r }
    }

    public var query: String {
        switch self { case .link(_, let q), .date(_, let q), .slash(_, let q), .tag(_, let q), .emoji(_, let q): q }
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

    /// Return. Inside an inline span the line break never cuts the span in two halves that
    /// show their marks as text: at an inner edge the break goes outside the span (`**abc|**`
    /// keeps `**abc**` and the new line starts plain, as a markdown line can't carry bold
    /// into an empty line), and in the middle the span closes before the break and opens
    /// again after it (`**ab**` / `**c**`). Nil: the platform's own Return.
    public static func newline(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        // A page link, a fence or a formula kept whole (`TypingRules.newline`).
        if let keep = TypingRules.newline(text: text, document: doc, selection: selection) {
            if let edit = keep.edit { return edit }
            let at = keep.at..<keep.at
            return lineBreak(text: text, document: doc, selection: at)
                ?? TextEdit(range: at, replacement: "\n", selection: (keep.at + 1)..<(keep.at + 1))
        }
        guard selection.isEmpty, !doc.lines.isEmpty, let cut = spanCut(text: text, document: doc, caret: selection.lowerBound) else {
            return lineBreak(text: text, document: doc, selection: selection)
        }
        let at = cut.caret..<cut.caret
        let edit = lineBreak(text: text, document: doc, selection: at)
            ?? TextEdit(range: at, replacement: "\n", selection: (cut.caret + 1)..<(cut.caret + 1))
        guard !cut.close.isEmpty, edit.range.lowerBound == cut.caret, edit.selection.isEmpty else { return edit }
        // The break's own text (newline and list prefix) ends at the caret; marks go around it.
        let replacement = edit.replacement as NSString
        let inserted = min(max(0, edit.selection.lowerBound - edit.range.lowerBound), replacement.length)
        let head = replacement.substring(to: inserted), tail = replacement.substring(from: inserted)
        let caret = edit.selection.lowerBound + (cut.close as NSString).length + (cut.open as NSString).length
        return TextEdit(range: edit.range, replacement: cut.close + head + cut.open + tail, selection: caret..<caret)
    }

    /// Where Return breaks a line inside inline spans: the caret moved out across the marks
    /// of a span it stands at an inner edge of, and the marks to close before the break and
    /// open after it for the spans it is in the middle of. Nil when no span is involved.
    static func spanCut(text: NSString, document doc: MarkdownDocument, caret: Int) -> (caret: Int, close: String, open: String)? {
        let rules = SelectionRules(document: doc, text: text)
        let index = doc.lineIndex(containing: caret)
        let spans = rules.spans(ofLine: index).filter { $0.kind == .revealing && $0.close != nil }
        guard !spans.isEmpty else { return nil }
        var p = caret
        var moved = true
        while moved {
            moved = false
            for s in spans {
                if p == s.content.upperBound, p != s.outer.upperBound {
                    p = s.outer.upperBound
                    moved = true
                } else if p == s.content.lowerBound, p != s.outer.lowerBound {
                    p = s.outer.lowerBound
                    moved = true
                }
            }
        }
        // Outermost first.
        let inside = spans.filter { $0.content.lowerBound < p && p < $0.content.upperBound }.sorted { $0.outer.count > $1.outer.count }
        guard p != caret || !inside.isEmpty else { return nil }
        func marks(_ r: Range<Int>?) -> String { r.map { text.substring(with: NSRange(location: $0.lowerBound, length: $0.count)) } ?? "" }
        return (p, inside.reversed().map { marks($0.close) }.joined(), inside.map { marks($0.open) }.joined())
    }

    private static func lineBreak(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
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
    /// Text typed over a selection that is a whole span with its marks (`**bold**`, which a
    /// selection of all its content grows to): the marks stay around what is typed, as Notes
    /// keeps bold, and the caret ends inside the span. Nested spans that fill each other
    /// (`***both***`) all stay. With `typed` empty (the first keystroke of a composition) the
    /// span is emptied and the caret waits inside it. Nil when the selection isn't such a span.
    public static func typeOverSpan(text: NSString, rules: SelectionRules, selection: Range<Int>, typed: String) -> TextEdit? {
        let doc = rules.document
        guard !selection.isEmpty, !doc.lines.isEmpty, selection.upperBound <= text.length else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        guard doc.lineIndex(containing: selection.upperBound) == index else { return nil }
        let spans = rules.spans(ofLine: index).filter { $0.kind == .revealing && $0.close != nil }
        var chain: [SelectionRules.Span] = []
        var r = selection
        while let s = spans.first(where: { $0.outer == r }) {
            chain.append(s)
            r = s.content
        }
        guard !chain.isEmpty else { return nil }
        func marks(_ r: Range<Int>?) -> String { r.map { text.substring(with: NSRange(location: $0.lowerBound, length: $0.count)) } ?? "" }
        let open = chain.map { marks($0.open) }.joined()
        let close = chain.reversed().map { marks($0.close) }.joined()
        let caret = selection.lowerBound + (open as NSString).length + (typed as NSString).length
        return TextEdit(range: selection, replacement: open + typed + close, selection: caret..<caret)
    }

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

    /// Bold (`**`), italic (`*`) or code (`` ` ``) on the selection, worked out from the parsed
    /// spans. When every selected character already has the style it comes off, else it goes on;
    /// spans are merged or split so the markers always pair up. A selection that covers a span's
    /// markers counts as inside it; one that cuts a link, a date, math or another span grows to
    /// take all of it. Each selected line is wrapped on its own, after its block marker (table
    /// rows per cell). A caret in a word wraps the word, a caret in a span unwraps the span,
    /// any other caret gets an empty pair to type into.
    public static func wrap(text: NSString, document doc: MarkdownDocument, selection: Range<Int>, marker: String) -> TextEdit {
        let pair = { () -> TextEdit in
            // An empty pair with the caret inside (a selection of spaces stays inside it).
            let inner = text.substring(with: NSRange(location: selection.lowerBound, length: selection.count))
            let caret = selection.lowerBound + (marker as NSString).length
            return TextEdit(range: selection, replacement: marker + inner + marker, selection: caret..<caret)
        }
        guard !doc.lines.isEmpty else { return pair() }
        let indices = doc.lineIndices(touching: selection)
        var lines = indices.map { WrapLine(doc.lines[$0], text: text, marker: marker) }
        var caret: (line: Int, at: Int)? = nil
        if selection.isEmpty {
            // A caret: the span it is in, else the word it is in, else an empty pair.
            let w = lines[0], rel = selection.lowerBound - w.line.start
            if let span = w.spans.first(where: { $0.open.lowerBound < rel && rel < $0.close.upperBound }) {
                lines[0].select(span.open.lowerBound..<span.close.upperBound)
            } else if rel > w.line.style.contentStart, rel < w.units.count,
                      LineParser.isAlnum(w.units[rel - 1]), LineParser.isAlnum(w.units[rel]) {
                var a = rel, b = rel
                while a > w.line.style.contentStart, LineParser.isAlnum(w.units[a - 1]) { a -= 1 }
                while b < w.units.count, LineParser.isAlnum(w.units[b]) { b += 1 }
                lines[0].select(a..<b)
            } else {
                return pair()
            }
            caret = (0, rel)
        } else {
            for k in lines.indices {
                let s = lines[k].line.start
                lines[k].select(max(selection.lowerBound - s, 0)..<min(selection.upperBound - s, lines[k].units.count))
            }
        }
        let chosen = lines.flatMap { w in w.kept.indices.filter { w.selected[$0] && !w.isBlank($0) }.map { w.styled[$0] } }
        guard !chosen.isEmpty else {
            // Only spaces (or only markers) selected: a span the selection touches comes off, else a pair.
            let rel = selection.lowerBound - lines[0].line.start
            if let span = lines[0].spans.first(where: { $0.open.lowerBound <= rel && rel < $0.close.upperBound }) {
                lines[0].select(span.open.lowerBound..<span.close.upperBound)
                caret = (0, rel)
                return wrapEdit(lines, text: text, on: false, caret: caret, marker: marker)
            }
            return pair()
        }
        return wrapEdit(lines, text: text, on: !chosen.allSatisfy { $0 }, caret: caret, marker: marker)
    }

    /// Writes the lines back with the selected characters styled (`on`) or not, as one edit.
    private static func wrapEdit(_ lines: [WrapLine], text: NSString, on: Bool, caret: (line: Int, at: Int)?, marker: String) -> TextEdit {
        let first = lines[0].line.start, last = lines[lines.count - 1].line.end
        var out: [UInt16] = []
        var selLo: Int? = nil, selHi = 0, caretAt = first
        for (k, w) in lines.enumerated() {
            if k > 0 { out.append(0x0A) }
            let base = first + out.count
            let (units, position) = w.rewritten(on: on, marker: marker)
            out += units
            for i in w.kept.indices where w.selected[i] && !w.isBlank(i) {
                if selLo == nil { selLo = base + position[i] }
                selHi = base + position[i] + 1
            }
            if let caret, caret.line == k {
                // The caret stays before the character it was before.
                let i = w.kept.firstIndex { $0 >= caret.at }
                caretAt = base + (i.map { position[$0] } ?? units.count)
            }
        }
        // Replace only what changed, so undo and attributes keep the rest.
        let old = text.utf16Units(in: first..<last)
        var p = 0
        while p < old.count, p < out.count, old[p] == out[p] { p += 1 }
        while p > 0, UTF16.isLeadSurrogate(old[p - 1]) { p -= 1 }
        var s = 0
        while s < old.count - p, s < out.count - p, old[old.count - 1 - s] == out[out.count - 1 - s] { s += 1 }
        while s > 0, UTF16.isTrailSurrogate(old[old.count - s]) { s -= 1 }
        let replacement = String(decoding: out[p..<(out.count - s)], as: UTF16.self)
        let selection = caret != nil ? caretAt..<caretAt : (selLo ?? first)..<max(selHi, selLo ?? first)
        return TextEdit(range: (first + p)..<(last - s), replacement: replacement, selection: selection)
    }

    /// One line for `wrap`: its characters with the target spans' markers taken out, which of
    /// them carry the style, and which are selected.
    private struct WrapLine {
        typealias Span = (open: Range<Int>, close: Range<Int>)
        let line: MarkdownDocument.Line
        let units: [UInt16]
        /// The spans of the style being toggled (`**`/`__`, `*`/`_` or backticks).
        let spans: [Span]
        /// Every other inline span, and the part a selection may sit in without taking all of
        /// it (`nil`: none, the span is one piece). A selection never cuts one.
        let others: [(span: Range<Int>, content: Range<Int>?)]
        /// Line offsets of the characters left once the spans' markers are out.
        let kept: [Int]
        var styled: [Bool]
        var selected: [Bool]
        /// Characters that never take the style: the block marker, a table row's pipes, code.
        let fixed: [Bool]

        init(_ line: MarkdownDocument.Line, text: NSString, marker: String) {
            self.line = line
            let units = text.utf16Units(in: line.start..<line.end)
            self.units = units
            let chars: Set<UInt16> = marker == "`" ? [A.backtick] : [A.star, A.underscore]
            func isTarget(_ r: Range<Int>) -> Bool {
                guard r.lowerBound < units.count, chars.contains(units[r.lowerBound]),
                      r.allSatisfy({ units[$0] == units[r.lowerBound] }) else { return false }
                return marker == "`" || r.count == (marker as NSString).length
            }
            let inline = line.style.markers.filter { $0.kind == .inline }
            var spans: [Span] = []
            var others: [(span: Range<Int>, content: Range<Int>?)] = []
            for (k, m) in inline.enumerated() {
                guard let span = m.revealRange, m.range.lowerBound == span.lowerBound else { continue }
                let close = inline[(k + 1)...].first { $0.revealRange == span && $0.range.upperBound == span.upperBound }
                if let close, isTarget(m.range), isTarget(close.range) { spans.append((m.range, close.range)); continue }
                // Code, math, a page link or a date is one piece; emphasis, highlight and a web
                // link's text can take a style inside.
                let atomic = [A.backtick, A.dollar, A.bang, A.at].contains(units[m.range.lowerBound]) || m.range.count == 2 && units[m.range.lowerBound] == A.lbracket
                others.append((span, atomic ? nil : close.map { m.range.upperBound..<$0.range.lowerBound }))
            }
            self.spans = spans
            self.others = others
            var isMarker = [Bool](repeating: false, count: units.count)
            var inSpan = [Bool](repeating: false, count: units.count)
            for s in spans {
                for i in s.open where i < units.count { isMarker[i] = true }
                for i in s.close where i < units.count { isMarker[i] = true }
                for i in s.open.upperBound..<s.close.lowerBound where i < units.count { inSpan[i] = true }
            }
            let prose = line.style.block.isProse
            let isRow = line.style.block == .tableRow
            kept = units.indices.filter { !isMarker[$0] }
            styled = kept.map { inSpan[$0] }
            selected = kept.map { _ in false }
            fixed = kept.map { i in !prose || i < line.style.contentStart || (isRow && units[i] == A.pipe) }
            // The marks of another span (the `*` around `**bold**` in `***both***`) are not
            // content: they never decide whether the selection already has the style.
            var otherMark = [Bool](repeating: false, count: units.count)
            for o in others {
                guard let c = o.content else { continue }
                for i in o.span where !c.contains(i) && i < units.count { otherMark[i] = true }
            }
            self.otherMark = kept.map { otherMark[$0] }
        }

        /// Kept characters that are another span's marks.
        let otherMark: [Bool]

        func isBlank(_ k: Int) -> Bool { fixed[k] || otherMark[k] || LineParser.isWhitespace(units[kept[k]]) }

        /// Selects `range` (line offsets), grown so it never cuts another span.
        mutating func select(_ range: Range<Int>) {
            var r = range
            guard !r.isEmpty else { return }
            var grew = true
            while grew {
                grew = false
                for o in others where o.span.overlaps(r) && !(o.span.lowerBound >= r.lowerBound && o.span.upperBound <= r.upperBound) {
                    if let c = o.content, r.lowerBound >= c.lowerBound, r.upperBound <= c.upperBound { continue }
                    r = min(r.lowerBound, o.span.lowerBound)..<max(r.upperBound, o.span.upperBound)
                    grew = true
                }
            }
            for k in kept.indices where r.contains(kept[k]) { selected[k] = true }
        }

        /// The line with the selected characters styled or not, and where each kept character went.
        func rewritten(on: Bool, marker: String) -> (units: [UInt16], position: [Int]) {
            var styled = self.styled
            for k in kept.indices where selected[k] { styled[k] = on && !fixed[k] }
            for k in kept.indices where fixed[k] { styled[k] = false }
            // Markers already written for an unchanged span stay as they were (`__`).
            var original: [Range<Int>: ([UInt16], [UInt16])] = [:]
            for s in spans {
                if let a = kept.firstIndex(where: { $0 >= s.open.upperBound }), let b = kept.lastIndex(where: { $0 < s.close.lowerBound }), a <= b {
                    original[a..<(b + 1)] = (Array(units[s.open]), Array(units[s.close]))
                }
            }
            let mark = Array(marker.utf16)
            var out: [UInt16] = [], position = [Int](repeating: 0, count: kept.count)
            func put(_ k: Int) { position[k] = out.count; out.append(units[kept[k]]) }
            var k = 0
            while k < kept.count {
                guard styled[k] else { put(k); k += 1; continue }
                var e = k
                while e < kept.count, styled[e] { e += 1 }
                // Spaces at a styled stretch's ends stay outside its markers (`** bold**` doesn't parse).
                var a = k, b = e
                while a < b, LineParser.isWhitespace(units[kept[a]]) { a += 1 }
                while b > a, LineParser.isWhitespace(units[kept[b - 1]]) { b -= 1 }
                for i in k..<a { put(i) }
                if a < b {
                    let (open, close) = original[a..<b] ?? (mark, mark)
                    out += open
                    for i in a..<b { put(i) }
                    out += close
                }
                for i in b..<e { put(i) }
                k = e
            }
            return (out, position)
        }
    }

    /// ⌘K: start a page link. The selection becomes the completion query. Link to Section
    /// starts with `[[#`, which lists the page's headings.
    public static func link(text: NSString, selection: Range<Int>, section: Bool = false) -> TextEdit {
        let inner = text.substring(with: NSRange(location: selection.lowerBound, length: selection.count))
            .replacingOccurrences(of: "\n", with: " ")
        let replacement = (section ? "[[#" : "[[") + inner
        let caret = selection.lowerBound + (replacement as NSString).length
        return TextEdit(range: selection, replacement: replacement, selection: caret..<caret)
    }

    /// Link to ‹Title›: the selected text, on one line of prose and outside code, links and
    /// dates, as the page `named` finds for it (its title or an alias). The link keeps the
    /// words as written; spaces at the selection's ends stay outside it.
    public static func linkSelection(text: NSString, document doc: MarkdownDocument, selection: Range<Int>,
                                     named: (String) -> (id: String, title: String)?) -> (title: String, edit: TextEdit)? {
        guard !selection.isEmpty, selection.upperBound <= text.length, !doc.lines.isEmpty else { return nil }
        let raw = text.substring(with: NSRange(location: selection.lowerBound, length: selection.count))
        let words = raw.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, !raw.contains("\n") else { return nil }
        let line = doc.lines[doc.lineIndex(containing: selection.lowerBound)]
        guard line.style.block.isProse, !line.style.isTitle, selection.upperBound <= line.end else { return nil }
        let lo = selection.lowerBound - line.start, hi = selection.upperBound - line.start
        if line.style.runs.contains(where: { !$0.style.intersection(InlineStyle.notProse.union(.url)).isEmpty && $0.range.lowerBound < hi && lo < $0.range.upperBound }) {
            return nil
        }
        guard let page = named(words) else { return nil }
        let lead = (raw.prefix { $0 == " " } as Substring).utf16.count
        let trail = (raw.reversed().prefix { $0 == " " }).count
        let range = (selection.lowerBound + lead)..<(selection.upperBound - trail)
        let link = PageLink.markdown(id: page.id, title: words)
        let caret = range.lowerBound + (link as NSString).length
        return (page.title, TextEdit(range: range, replacement: link, selection: caret..<caret))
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

    /// `[[query`, `/query`, `#tag`, `:emoji` (only with `emoji`) or `@query` right before the caret, or `nil`.
    public static func completionTrigger(text: NSString, document doc: MarkdownDocument, caret: Int, emoji: Bool = false) -> CompletionTrigger? {
        guard !doc.lines.isEmpty, caret <= text.length else { return nil }
        let line = doc.lines[doc.lineIndex(containing: caret)]
        switch line.style.block {
        case .code, .codeFence: return nil
        default: break
        }
        let rel = caret - line.start
        guard rel > 0 else { return nil }
        let units = Array(text.substring(with: NSRange(location: line.start, length: rel)).utf16)
        // Inside a code span or an existing link: no completion. A link without a page (`[[que|]]`,
        // typed with its closer) is still being typed.
        if line.style.runs.contains(where: { $0.style.contains(.code) && $0.range.lowerBound < rel && rel < $0.range.upperBound }) { return nil }
        if line.style.runs.contains(where: { $0.style.contains(.link) && $0.payload != nil && $0.range.lowerBound <= rel && rel <= $0.range.upperBound }) { return nil }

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
        if let tag = tagTrigger(units: units, line: line, caret: caret) { return tag }
        if emoji, let e = emojiTrigger(units: units, line: line, caret: caret) { return e }

        // `@` at a word start, then up to 24 date-ish characters with at most
        // three spaces (`@day after tomorrow`, `@다음 주 금요일`, `@dec 3, 2027`).
        var j = units.count - 1
        var spaces = 0
        while j >= 0, units.count - j <= 25 {
            let c = units[j]
            if c == A.at {
                let prevOK = j == 0 || !LineParser.isAlnum(units[j - 1])
                let query = String(decoding: units[(j + 1)...], as: UTF16.self)
                guard prevOK, !query.hasPrefix(" "), !query.hasSuffix("  ") else { return nil }
                // A complete ISO date is already a chip.
                if query.utf16.count == 10, line.style.runs.contains(where: { $0.style.contains(.date) && $0.range.upperBound == rel }) { return nil }
                return .date(range: (line.start + j)..<caret, query: query)
            }
            if c == A.space { spaces += 1; if spaces > 3 { return nil } }
            else if !(LineParser.isAlnum(c) || c == A.dash || c == A.slash || c == 0x2B || c == 0x2C) { return nil }   // + ,
            j -= 1
        }
        return nil
    }

    /// Prose a `#tag` or `:emoji` may be typed in: not a heading (or the title), code, math,
    /// a URL or a link's target.
    private static func isPlainProse(units: [UInt16], line: MarkdownDocument.Line, at j: Int) -> Bool {
        guard line.style.block.isProse, !line.style.isTitle else { return false }
        if case .heading = line.style.block { return false }
        let rel = units.count
        if line.style.runs.contains(where: { !$0.style.intersection([.code, .math, .url, .date]).isEmpty && $0.range.lowerBound < rel && j < $0.range.upperBound }) {
            return false
        }
        // A code span still open before it (`` `a #b``).
        var ticks = 0
        var k = line.style.contentStart
        while k < j {
            if units[k] == A.backslash { k += 2; continue }
            if units[k] == A.backtick { ticks += 1 }
            k += 1
        }
        if ticks % 2 == 1 { return false }
        // `[text](#anchor`: a link's target being typed.
        if j >= 2, units[j - 1] == A.lparen, units[j - 2] == A.rbracket { return false }
        return !TypingRules.isAddressToken(units, at: j)
    }

    /// `#tag`: a `#` at a word start, then a letter and tag characters (`a/b` nests).
    static func tagTrigger(units: [UInt16], line: MarkdownDocument.Line, caret: Int) -> CompletionTrigger? {
        var j = units.count - 1
        while j >= 0, units.count - j <= 41, LineParser.isTagChar(units[j]) { j -= 1 }
        guard j >= 0, units[j] == A.hash, j + 1 < units.count, LineParser.isLetter(units[j + 1]) else { return nil }
        let prevOK = j == 0 || LineParser.isWhitespace(units[j - 1]) || units[j - 1] == A.lparen
        guard prevOK, isPlainProse(units: units, line: line, at: j) else { return nil }
        return .tag(range: (line.start + j)..<caret, query: String(decoding: units[(j + 1)...], as: UTF16.self))
    }

    /// `:sm`: a `:` after a space (or at the line's start), then two letters and shortcode
    /// characters. "Note:", "10:30" and "http://" never start one.
    static func emojiTrigger(units: [UInt16], line: MarkdownDocument.Line, caret: Int) -> CompletionTrigger? {
        func isASCIILetter(_ c: UInt16) -> Bool { c < 0x80 && LineParser.isLetter(c) }
        func isShortcode(_ c: UInt16) -> Bool { isASCIILetter(c) || (c >= 0x30 && c <= 0x39) || c == A.underscore || c == A.dash || c == 0x2B }
        var j = units.count - 1
        while j >= 0, units.count - j <= 31, isShortcode(units[j]) { j -= 1 }
        guard j >= 0, units[j] == 0x3A, units.count - j >= 3, isASCIILetter(units[j + 1]), isASCIILetter(units[j + 2]) else { return nil }
        let prevOK = j == 0 || j == line.style.contentStart || LineParser.isWhitespace(units[j - 1])
        guard prevOK, isPlainProse(units: units, line: line, at: j) else { return nil }
        return .emoji(range: (line.start + j)..<caret, query: String(decoding: units[(j + 1)...], as: UTF16.self))
    }
}
