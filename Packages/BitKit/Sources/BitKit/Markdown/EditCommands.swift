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

/// What the caret is completing (PLAN §8 completion): `[[query` or `@query`.
public enum CompletionTrigger: Sendable, Equatable {
    /// `range` covers `[[query` (from the brackets to the caret).
    case link(range: Range<Int>, query: String)
    /// `range` covers `@query`.
    case date(range: Range<Int>, query: String)
    /// `range` covers `/query` (slash commands, M3).
    case slash(range: Range<Int>, query: String)

    public var range: Range<Int> {
        switch self { case .link(let r, _), .date(let r, _), .slash(let r, _): r }
    }
    public var query: String {
        switch self { case .link(_, let q), .date(_, let q), .slash(_, let q): q }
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
    public static func newline(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        let line = doc.lines[index]
        guard doc.lineIndex(containing: selection.upperBound) == index else { return nil }
        let style = line.style
        let s = lineText(text, line)
        let caretRel = selection.lowerBound - line.start
        guard caretRel >= style.contentStart || style.contentStart == line.length else { return nil }

        let prefix: String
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
            // End the list: the line becomes empty.
            return TextEdit(range: line.start..<line.end, replacement: "", selection: line.start..<line.start)
        }
        let leadingWS = String(s.prefix { $0 == " " || $0 == "\t" })
        let units = Array(s.utf16)
        switch style.block {
        case .bullet:
            prefix = leadingWS + String(decoding: [units[leadingWS.utf16.count]], as: UTF16.self) + " "
        case .task:
            prefix = leadingWS + String(decoding: [units[leadingWS.utf16.count]], as: UTF16.self) + " [ ] "
        case .ordered(_, let number):
            let delimiterIndex = style.contentStart - 2
            let delimiter = String(decoding: [units[delimiterIndex]], as: UTF16.self)
            prefix = leadingWS + "\(number + 1)" + delimiter + " "
        case .quote:
            prefix = String(decoding: units[0..<style.contentStart], as: UTF16.self)
        default:
            return nil
        }
        let insert = "\n" + prefix
        let caret = selection.lowerBound + (insert as NSString).length
        return TextEdit(range: selection, replacement: insert, selection: caret..<caret)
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

    // MARK: - Tasks

    /// Flips `[ ]` ↔ `[x]` on a task line (absolute offset of the box character).
    /// Checks or unchecks a task. Checking a repeating task (`@2026-12-01
    /// every week`, 5-4) writes its next date instead and leaves it unchecked.
    public static func toggleTask(text: NSString, document doc: MarkdownDocument, line index: Int,
                                  today: String = DailyNotes.today()) -> TextEdit? {
        guard index < doc.lines.count else { return nil }
        let line = doc.lines[index]
        guard case .task(_, let checked) = line.style.block,
              let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }) else { return nil }
        let box = line.start + marker.range.lowerBound + 3
        if !checked, let (run, rule) = repeatingDate(line.style, units: text.utf16Units(in: line.start..<line.end)), let iso = run.payload {
            let next = rule.next(after: iso, today: today)
            let r = (line.start + run.range.lowerBound)..<(line.start + run.range.upperBound)
            return TextEdit(range: r, replacement: next, selection: box..<box)
        }
        return TextEdit(range: box..<(box + 1), replacement: checked ? " " : "x", selection: box..<box)
    }

    /// The first date run on a line that a repeat rule follows (5-4), and the rule.
    /// The rule's range starts where the date run ends.
    public static func repeatingDate(_ style: LineStyle, units: [UInt16]) -> (StyleRun, Recurrence)? {
        for run in style.runs where run.style.contains(.date) {
            guard run.range.upperBound <= units.count else { continue }
            let after = String(decoding: units[run.range.upperBound...], as: UTF16.self)
            if let (rule, _) = Recurrence.parse(after: after) { return (run, rule) }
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

    /// The task line at `offset` whose drawn checkbox covers it, if any.
    public static func taskLine(at offset: Int, document doc: MarkdownDocument) -> Int? {
        guard !doc.lines.isEmpty else { return nil }
        let i = doc.lineIndex(containing: offset)
        let line = doc.lines[i]
        guard case .task = line.style.block,
              let marker = line.style.markers.first(where: { if case .task = $0.kind { return true }; return false }) else { return nil }
        let r = (line.start + marker.range.lowerBound)..<(line.start + marker.range.upperBound)
        return r.contains(offset) ? i : nil
    }

    // MARK: - ⌘B / ⌘I / ⌘K

    /// Wraps the selection in `marker` (`**`, `*`), or unwraps it if it is
    /// already wrapped. An empty selection inserts a pair with the caret inside.
    public static func wrap(text: NSString, selection: Range<Int>, marker: String) -> TextEdit {
        let m = (marker as NSString).length
        let sel = NSRange(location: selection.lowerBound, length: selection.count)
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

    // MARK: - Caret over hidden markers

    /// Where a caret should really go after moving from `old` to `new`, so it
    /// never seems stuck on characters that have no width: the always-hidden
    /// `|p:id` of a link, and (when headings hang in the margin) the collapsed
    /// `## `. Returns `nil` when `new` is fine.
    public static func snapCaret(from old: Int, to new: Int, document doc: MarkdownDocument, length: Int,
                                 hangingHeadings: Bool) -> Int? {
        guard !doc.lines.isEmpty, new <= length else { return nil }
        let line = doc.lines[doc.lineIndex(containing: new)]
        for marker in line.style.markers {
            let s = line.start + marker.range.lowerBound
            let e = line.start + marker.range.upperBound
            switch marker.kind {
            case .linkTarget:
                // s…e all draw at the same spot: one key press crosses all of it.
                guard (s...e).contains(new) else { continue }
                if (s...e).contains(old), old != new { return new > old ? min(e + 1, length) : max(s - 1, 0) }
                if new > s && new < e { return new > old ? e : s }
                return nil
            case .heading where hangingHeadings:
                // The caret rests at the content start, never inside the marker.
                guard (s..<e).contains(new) else { continue }
                if old == e, new < e, s > 0 { return s - 1 }
                return e
            default:
                continue
            }
        }
        return nil
    }

    /// Where a caret placed by a tap or click should go. A tap right after a
    /// bold word lands *before* its hidden closing `**` (the two spots look the
    /// same); the user means after it, outside the formatting. Likewise a tap
    /// after a link's title lands before its hidden `|p:id]]`: move past `]]`.
    public static func tapCaret(_ caret: Int, document doc: MarkdownDocument) -> Int? {
        guard !doc.lines.isEmpty else { return nil }
        let line = doc.lines[doc.lineIndex(containing: caret)]
        let rel = caret - line.start
        let markers = line.style.markers
        for (k, m) in markers.enumerated() where m.range.lowerBound == rel {
            switch m.kind {
            case .linkTarget:
                // `|p:id` then the closing `]]`.
                if k + 1 < markers.count, markers[k + 1].range.lowerBound == m.range.upperBound {
                    return line.start + markers[k + 1].range.upperBound
                }
                return line.start + m.range.upperBound
            case .inline:
                // A closing marker: it ends its span.
                if let span = m.revealRange, span.upperBound == m.range.upperBound, span.lowerBound < m.range.lowerBound {
                    return line.start + m.range.upperBound
                }
            default:
                continue
            }
        }
        return nil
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
