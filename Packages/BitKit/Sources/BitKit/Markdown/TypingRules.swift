import Foundation

/// What the editors do as a key is typed, shared by the Mac and the iPhone: pairs and wraps,
/// smart punctuation, list numbering, and what kind of text the caret is in. Each rule is a
/// pure function of (text, parse, selection) returning a `TextEdit` the view applies.
public enum TypingRules {

    // MARK: - Where the caret is

    /// The kind of text at an insertion point. Only prose gets typing help (smart punctuation,
    /// text replacement, capitalisation); the rest is written for a machine.
    public enum Context: Sendable, Equatable {
        case prose
        /// A fenced code block, or a code span (an opening backtick with no closer yet counts).
        case code
        /// Display or inline math.
        case math
        /// A URL, a link's destination, a page link's source or an HTML tag.
        case address
    }

    /// The context of text typed at `offset`.
    public static func context(text: NSString, document doc: MarkdownDocument, at offset: Int) -> Context {
        guard !doc.lines.isEmpty, offset >= 0, offset <= text.length else { return .prose }
        let line = doc.lines[doc.lineIndex(containing: offset)]
        switch line.style.block {
        case .code, .codeFence: return .code
        case .math, .mathFence, .mathLine: return .math
        default: break
        }
        let at = offset - line.start
        let style = line.style
        // A code span's run covers its backticks: inside them is code, its outer edges are not.
        if style.runs.contains(where: { $0.style.contains(.code) && $0.range.lowerBound < at && at < $0.range.upperBound }) { return .code }
        // A formula's run is its LaTeX: both inner edges are in it.
        if style.runs.contains(where: { $0.style.contains(.math) && $0.range.lowerBound <= at && at <= $0.range.upperBound }) { return .math }
        let units = text.utf16Units(in: line.start..<line.end)
        if openCodeSpan(units, from: style.contentStart, to: at) { return .code }
        // A web link's text is prose, whatever its address.
        if style.runs.contains(where: { $0.style.contains(.url) && $0.range.lowerBound <= at && at <= $0.range.upperBound }) { return .prose }
        // A page link's source, a link's hidden destination (`|p:id`, `](https://…)`).
        if style.markers.contains(where: { m in
            (m.kind == .linkTarget || m.kind == .inline && m.range.count > 2 && units[m.range.lowerBound] == A.rbracket)
                && m.range.lowerBound < at && at <= m.range.upperBound
        }) { return .address }
        if pageLinkSource(units, around: at) != nil { return .address }
        if isAddressToken(units, at: at) || isInTag(units, at: at) { return .address }
        return .prose
    }

    /// A backtick run before `to` (from `from`) that no run of the same length closes before `to`.
    static func openCodeSpan(_ line: [UInt16], from: Int, to: Int) -> Bool {
        var i = max(0, from)
        let end = min(to, line.count)
        while i < end {
            if line[i] == A.backslash { i += 2; continue }
            guard line[i] == A.backtick else { i += 1; continue }
            var n = 0
            while i + n < end, line[i + n] == A.backtick { n += 1 }
            var j = i + n
            var closed = false
            while j < end {
                guard line[j] == A.backtick else { j += 1; continue }
                var m = 0
                while j + m < end, line[j + m] == A.backtick { m += 1 }
                if m == n { closed = true; break }
                j += m
            }
            guard closed else { return true }
            i = j + n
        }
        return false
    }

    /// `[[` … `]]` around `at` on the line (the brackets themselves excluded): from after `[[`
    /// to before `]]`, or to `at` when the link isn't closed yet.
    static func pageLinkSource(_ line: [UInt16], around at: Int) -> Range<Int>? {
        var i = min(at, line.count) - 2
        var open: Int?
        while i >= 0 {
            if line[i] == A.rbracket, line[i + 1] == A.rbracket { return nil }
            if line[i] == A.lbracket, line[i + 1] == A.lbracket { open = i + 2; break }
            i -= 1
        }
        guard let open else { return nil }
        var j = at
        while j + 1 < line.count {
            if line[j] == A.rbracket, line[j + 1] == A.rbracket { return open..<j }
            if line[j] == A.lbracket, line[j + 1] == A.lbracket { break }
            j += 1
        }
        return open..<at
    }

    /// The word around `at` (between spaces) is a URL or an address: `https://…`, `www.…`, `mailto:…`.
    static func isAddressToken(_ line: [UInt16], at: Int) -> Bool {
        var a = min(at, line.count), b = a
        while a > 0, !LineParser.isWhitespace(line[a - 1]) { a -= 1 }
        while b < line.count, !LineParser.isWhitespace(line[b]) { b += 1 }
        guard b - a >= 4 else { return false }
        let token = String(decoding: line[a..<b], as: UTF16.self).lowercased()
        return ["://", "www.", "mailto:", "blob:", "file:", "data:"].contains(where: token.contains)
    }

    /// Inside `<tag …` (an HTML tag being written, closed or not): its attributes take straight quotes.
    static func isInTag(_ line: [UInt16], at: Int) -> Bool {
        var i = min(at, line.count) - 1
        while i >= 0, line[i] != A.gt {
            if line[i] == 0x3C {
                guard i + 1 < line.count else { return false }
                let c = line[i + 1]
                return c == A.slash || c == A.bang || (c | 0x20 >= 0x61 && c | 0x20 <= 0x7A)
            }
            i -= 1
        }
        return false
    }

    // MARK: - Pairs and wraps

    /// A key typed over a selection or at the caret, before it goes in. With a selection on one
    /// line of prose: `*` `_` `` ` `` wrap it in that mark, `=` and `~` in `==` and `~~` (typed again
    /// with the same text selected, they come off), `[` and `(` in brackets. The text stays selected,
    /// so a second `*` makes it bold and a second `[` a page link. At the caret: the second `[` of
    /// `[[` brings its `]]`, `$$` alone on a line brings its closing `$$`, and the closer of either
    /// typed in front of itself is stepped over. A lone `*` or `_` is never paired. Nil: type it as usual.
    /// A returned edit with no range and no text only moves the caret (`isCaretMove`).
    public static func typed(_ typed: String, text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        let u = Array(typed.utf16)
        guard u.count == 1, !doc.lines.isEmpty, selection.upperBound <= text.length else { return nil }
        let c = u[0]
        if !selection.isEmpty { return wrap(c, text: text, document: doc, selection: selection) }
        let caret = selection.lowerBound
        let line = doc.lines[doc.lineIndex(containing: caret)]
        let units = text.utf16Units(in: line.start..<line.end)
        let at = caret - line.start
        let before = at > 0 ? units[at - 1] : 0, after = at < units.count ? units[at] : 0
        switch c {
        case A.rbracket:
            // `]` in front of the closing `]]` of the page link being typed.
            guard after == A.rbracket, at + 1 < units.count && units[at + 1] == A.rbracket || before == A.rbracket,
                  !isCodeOrMath(line.style.block), pageLinkOpen(units, before: at) else { return nil }
            return TextEdit(range: caret..<caret, replacement: "", selection: (caret + 1)..<(caret + 1))
        case A.lbracket:
            guard before == A.lbracket, at < 2 || units[at - 2] != A.lbracket, after == 0 || LineParser.isWhitespace(after) || closesPhrase(after),
                  line.style.block.isProse, context(text: text, document: doc, at: caret - 1) == .prose else { return nil }
            return TextEdit(range: caret..<caret, replacement: "[]]", selection: (caret + 1)..<(caret + 1))
        case A.dollar:
            let lead = units.prefix { $0 == A.space || $0 == A.tab }.count
            let trimmed = Array(units[lead...].reversed().drop { $0 == A.space || $0 == A.tab }.reversed())
            // `$$|$$`, `$$x|$$`: the closing marks are stepped over.
            if after == A.dollar, !line.style.block.isCode, trimmed.count >= 4, trimmed.prefix(2) == [A.dollar, A.dollar], trimmed.suffix(2) == [A.dollar, A.dollar] {
                let close = lead + trimmed.count - 2
                if at == close || at == close + 1 { return TextEdit(range: caret..<caret, replacement: "", selection: (caret + 1)..<(caret + 1)) }
            }
            // The second `$` of `$$` alone on a line (not the one closing a block).
            guard before == A.dollar, trimmed == [A.dollar], at == lead + 1,
                  line.style.block == .paragraph || line.style.block == .blank else { return nil }
            return TextEdit(range: caret..<caret, replacement: "$$$", selection: (caret + 1)..<(caret + 1))
        default:
            return nil
        }
    }

    /// Whether an edit made by `typed` only moves the caret (a closer stepped over).
    public static func isCaretMove(_ edit: TextEdit) -> Bool { edit.range.isEmpty && edit.replacement.isEmpty }

    private static func isCodeOrMath(_ block: BlockKind) -> Bool {
        switch block {
        case .code, .codeFence, .math, .mathFence, .mathLine: true
        default: false
        }
    }

    /// Characters a pair may open in front of: the end of a phrase.
    private static func closesPhrase(_ c: UInt16) -> Bool {
        [A.rparen, A.rbracket, A.rbrace, A.dot, 0x2C, 0x3B, A.colon, A.bang, 0x3F].contains(c)
    }

    /// A `[[` before `at` on the line with no `]]` after it.
    static func pageLinkOpen(_ line: [UInt16], before at: Int) -> Bool {
        var i = min(at, line.count) - 2
        while i >= 0 {
            if line[i] == A.rbracket, line[i + 1] == A.rbracket { return false }
            if line[i] == A.lbracket, line[i + 1] == A.lbracket { return true }
            i -= 1
        }
        return false
    }

    /// The marks typing `c` puts around a selection.
    private static func wrapMarks(_ c: UInt16) -> (open: String, close: String)? {
        switch c {
        case A.star: ("*", "*")
        case A.underscore: ("_", "_")
        case A.backtick: ("`", "`")
        case A.equals: ("==", "==")
        case A.tilde: ("~~", "~~")
        case A.lbracket: ("[", "]")
        case A.lparen: ("(", ")")
        default: nil
        }
    }

    private static func wrap(_ c: UInt16, text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard let (open, close) = wrapMarks(c) else { return nil }
        let index = doc.lineIndex(containing: selection.lowerBound)
        let line = doc.lines[index]
        guard selection.upperBound <= line.end, line.style.block.isProse else { return nil }
        // Never the block marker (a triple-clicked `- item`), never spaces at the ends (`** bold**` doesn't parse).
        var lo = max(selection.lowerBound, line.start + min(line.style.contentStart, line.length)), hi = selection.upperBound
        while lo < hi, LineParser.isWhitespace(text.character(at: lo)) { lo += 1 }
        while hi > lo, LineParser.isWhitespace(text.character(at: hi - 1)) { hi -= 1 }
        guard lo < hi, context(text: text, document: doc, at: lo) != .code, context(text: text, document: doc, at: lo) != .math else { return nil }
        let inner = text.substring(with: NSRange(location: lo, length: hi - lo))
        let n = (open as NSString).length
        // `==` and `~~` typed again over the same text: they come off.
        if open.count == 2, lo >= n, hi + n <= text.length,
           text.substring(with: NSRange(location: lo - n, length: n)) == open, text.substring(with: NSRange(location: hi, length: n)) == close {
            return TextEdit(range: (lo - n)..<(hi + n), replacement: inner, selection: (lo - n)..<(hi - n))
        }
        return TextEdit(range: lo..<hi, replacement: open + inner + close, selection: (lo + n)..<(hi + n))
    }

    /// Backspace between the halves of an empty pair (`[[|]]`, `$$|$$`): both go.
    public static func deletePair(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard selection.isEmpty, !doc.lines.isEmpty else { return nil }
        let caret = selection.lowerBound
        guard caret >= 2, caret + 2 <= text.length else { return nil }
        let pair = text.substring(with: NSRange(location: caret - 2, length: 4))
        let line = doc.lines[doc.lineIndex(containing: caret)]
        switch pair {
        case "[[]]":
            guard !isCodeOrMath(line.style.block) else { return nil }
        case "$$$$":
            let s = text.substring(with: NSRange(location: line.start, length: line.length)).trimmingCharacters(in: .whitespaces)
            guard s == "$$$$" else { return nil }
        default:
            return nil
        }
        return TextEdit(range: (caret - 2)..<(caret + 2), replacement: "", selection: (caret - 2)..<(caret - 2))
    }

    /// Where a picked page link goes: the `[[query` before the caret and, when the link was
    /// typed with its closer (`[[que|]]`), the rest of it up to and including `]]`.
    public static func linkReplacementRange(text: NSString, trigger: Range<Int>) -> Range<Int> {
        var j = trigger.upperBound
        while j + 1 < text.length {
            let a = text.character(at: j), b = text.character(at: j + 1)
            if a == A.rbracket, b == A.rbracket { return trigger.lowerBound..<(j + 2) }
            if a == A.newline || a == A.lbracket && b == A.lbracket { break }
            j += 1
        }
        return trigger
    }

    // MARK: - Return

    /// Return that keeps a structure whole. Inside a page link's `[[…]]` the line breaks after
    /// its `]]`. At the end of a code or math block's opening fence with no closing one, the
    /// block closes below the new line. Between the halves of `$$|$$` the formula becomes a
    /// block. Nil: the other Return rules.
    public static func newline(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> (at: Int, edit: TextEdit?)? {
        guard selection.isEmpty, !doc.lines.isEmpty else { return nil }
        let caret = selection.lowerBound
        let index = doc.lineIndex(containing: caret)
        let line = doc.lines[index]
        let units = text.utf16Units(in: line.start..<line.end)
        let at = caret - line.start
        let rules = SelectionRules(document: doc, text: text)
        switch line.style.block {
        case .codeFence:
            guard at == units.count, let block = rules.codeBlocks.first(where: { $0.open == index }), block.close == nil else { return nil }
            let lead = units.prefix { $0 == A.space }.count
            let mark = units[lead]
            let fence = String(decoding: units[lead..<(units.prefix { $0 == A.space || $0 == mark }.count)], as: UTF16.self)
                .trimmingCharacters(in: .whitespaces)
            return (caret, TextEdit(range: caret..<caret, replacement: "\n\n" + fence, selection: (caret + 1)..<(caret + 1)))
        case .mathFence:
            guard at == units.count, case .normal = line.startState else { return nil }
            var j = index + 1
            while j < doc.lines.count, case .math = doc.lines[j].style.block { j += 1 }
            guard j == doc.lines.count || doc.lines[j].style.block != .mathFence else { return nil }
            return (caret, TextEdit(range: caret..<caret, replacement: "\n\n$$", selection: (caret + 1)..<(caret + 1)))
        case .code, .math, .mathLine:
            return nil
        default:
            break
        }
        let s = String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespaces)
        if s == "$$$$", at == units.prefix(while: { $0 == A.space || $0 == A.tab }).count + 2 {
            return (caret, TextEdit(range: caret..<caret, replacement: "\n\n", selection: (caret + 1)..<(caret + 1)))
        }
        // In a page link's source: the break goes after the link.
        if let source = pageLinkSource(units, around: at), source.upperBound + 2 <= units.count,
           units[source.upperBound] == A.rbracket, units[source.upperBound + 1] == A.rbracket, source.upperBound >= at {
            return (line.start + source.upperBound + 2, nil)
        }
        return nil
    }

    // MARK: - Smart punctuation

    /// Which substitutions are on.
    public struct Punctuation: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        /// `"` and `'` become “ ” and ‘ ’.
        public static let quotes = Punctuation(rawValue: 1)
        /// `--` between words becomes —.
        public static let dashes = Punctuation(rawValue: 2)
        /// `...` becomes ….
        public static let ellipsis = Punctuation(rawValue: 4)
    }

    /// Smart punctuation for the character just typed, which ends at `caret`: the edit that puts
    /// the typographic form in place of what was typed, or nil. Prose only: never in code, math,
    /// a URL, a link's source or an HTML tag, and never in a block's marker.
    public static func smartPunctuation(text: NSString, document doc: MarkdownDocument, caret: Int, options: Punctuation) -> TextEdit? {
        guard !options.isEmpty, !doc.lines.isEmpty, caret >= 1, caret <= text.length else { return nil }
        let line = doc.lines[doc.lineIndex(containing: caret - 1)]
        guard line.style.block.isProse, line.style.block != .tableRow, caret <= line.end,
              caret - 1 >= line.start + min(line.style.contentStart, line.length),
              context(text: text, document: doc, at: caret - 1) == .prose else { return nil }
        let units = text.utf16Units(in: line.start..<caret)
        let at = units.count - 1
        let c = units[at]
        let prev: UInt16 = at > 0 ? units[at - 1] : 0
        if prev == A.backslash { return nil }
        switch c {
        case 0x22 where options.contains(.quotes), 0x27 where options.contains(.quotes):    // " '
            let opens = at == 0 || LineParser.isWhitespace(prev) || [A.lparen, A.lbracket, A.lbrace, 0x3C, 0x201C, 0x2018, 0x2014, 0x2013, A.dash, A.slash].contains(prev)
            let curly = c == 0x22 ? (opens ? "\u{201C}" : "\u{201D}") : (opens ? "\u{2018}" : "\u{2019}")
            return TextEdit(range: (caret - 1)..<caret, replacement: curly, selection: caret..<caret)
        case A.dot where options.contains(.ellipsis):
            guard at >= 2, units[at - 1] == A.dot, units[at - 2] == A.dot, at < 3 || units[at - 3] != A.dot else { return nil }
            return TextEdit(range: (caret - 3)..<caret, replacement: "\u{2026}", selection: (caret - 2)..<(caret - 2))
        default:
            // `--` between words, once the next character is typed: `a--b`, `a -- b`.
            guard options.contains(.dashes), c != A.dash, at >= 3, units[at - 1] == A.dash, units[at - 2] == A.dash,
                  at - 2 > line.style.contentStart, LineParser.isAlnum(units[at - 3]) || LineParser.isWhitespace(units[at - 3]) else { return nil }
            return TextEdit(range: (caret - 3)..<(caret - 1), replacement: "\u{2014}", selection: (caret - 1)..<(caret - 1))
        }
    }

    // MARK: - Capitalisation

    /// Whether the word at `offset` must not be capitalised automatically: the first word after a
    /// list, task or quote marker, or a word in code, math or an address.
    public static func keepsCase(text: NSString, document doc: MarkdownDocument, at offset: Int) -> Bool {
        guard !doc.lines.isEmpty, offset >= 0, offset <= text.length else { return false }
        if context(text: text, document: doc, at: offset) != .prose { return true }
        let line = doc.lines[doc.lineIndex(containing: offset)]
        switch line.style.block {
        case .bullet, .ordered, .task, .quote:
            let start = line.start + min(line.style.contentStart, line.length)
            guard offset >= start else { return true }
            // Only spaces between the marker and the word.
            let between = text.substring(with: NSRange(location: start, length: offset - start))
            return between.allSatisfy { $0 == " " || $0 == "\t" }
        default:
            return false
        }
    }

    // MARK: - Ordered lists

    /// The ordered lists that touch `lines` numbered on from their first item, so no number
    /// repeats or skips. A list is the items at one indent, with deeper items between them; a
    /// blank line or any other line ends it. A list's first number stays, except when the edit
    /// made that item first: then it is `previousStart` (the number the list started at before
    /// the edit, at that indent), or 1 for a list just nested under another item.
    /// `selection` comes back moved with the digits. Nil when every number is already right.
    public static func renumber(text: NSString, document doc: MarkdownDocument, lines edited: ClosedRange<Int>,
                                previousStart: (indent: Int, number: Int)? = nil, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let count = doc.lines.count
        let lo = max(0, edited.lowerBound - 1), hi = min(count - 1, edited.upperBound + 1)
        guard lo <= hi else { return nil }
        func ordered(_ i: Int) -> (indent: Int, number: Int)? {
            if case .ordered(let indent, let number) = doc.lines[i].style.block { return (indent, number) }
            return nil
        }
        var heads = Set<Int>()
        for i in lo...hi {
            guard let (indent, _) = ordered(i) else { continue }
            var head = i, k = i - 1
            while k >= 0 {
                if let o = ordered(k), o.indent == indent { head = k } else if let d = doc.lines[k].style.block.listIndent, d > indent {} else { break }
                k -= 1
            }
            heads.insert(head)
        }
        // Digits to rewrite: (where they are, the new number).
        var changes: [(range: Range<Int>, number: String)] = []
        for head in heads.sorted() {
            guard let (indent, first) = ordered(head) else { continue }
            var number = first
            if edited.contains(head) {
                if let previousStart, previousStart.indent == indent {
                    number = previousStart.number
                } else if indent > 0, head > 0, let above = doc.lines[head - 1].style.block.listIndent, above < indent {
                    number = 1
                }
            }
            var i = head
            while i < count {
                if let o = ordered(i), o.indent == indent {
                    if o.number != number {
                        let line = doc.lines[i]
                        let units = text.utf16Units(in: line.start..<line.end)
                        let a = units.prefix { $0 == A.space || $0 == A.tab }.count
                        var b = a
                        while b < units.count, LineParser.isDigit(units[b]) { b += 1 }
                        changes.append(((line.start + a)..<(line.start + b), String(number)))
                    }
                    number += 1
                } else if let d = doc.lines[i].style.block.listIndent, d > indent {
                } else {
                    break
                }
                i += 1
            }
        }
        guard !changes.isEmpty else { return nil }
        changes.sort { $0.range.lowerBound < $1.range.lowerBound }
        let start = changes[0].range.lowerBound, end = changes[changes.count - 1].range.upperBound
        var out = "", p = start
        for c in changes {
            out += text.substring(with: NSRange(location: p, length: c.range.lowerBound - p)) + c.number
            p = c.range.upperBound
        }
        func moved(_ x: Int) -> Int {
            var y = x
            for c in changes where c.range.lowerBound < x {
                y += x >= c.range.upperBound ? (c.number as NSString).length - c.range.count : c.range.lowerBound - x
            }
            return y
        }
        let a = moved(selection.lowerBound)
        return TextEdit(range: start..<end, replacement: out, selection: a..<max(a, moved(selection.upperBound)))
    }

    /// Before an edit at `offset`: the indent and first number of the ordered list there, for
    /// `renumber`'s `previousStart`. Nil when the line isn't an ordered item.
    public static func listStart(document doc: MarkdownDocument, at offset: Int) -> (indent: Int, number: Int)? {
        guard !doc.lines.isEmpty else { return nil }
        var i = doc.lineIndex(containing: offset)
        guard case .ordered(let indent, var number) = doc.lines[i].style.block else { return nil }
        i -= 1
        while i >= 0 {
            if case .ordered(indent, let n) = doc.lines[i].style.block { number = n } else if let d = doc.lines[i].style.block.listIndent, d > indent {} else { break }
            i -= 1
        }
        return (indent, number)
    }
}
