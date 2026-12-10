import Foundation

/// Commands on a page's structure: expand and shrink a selection, move a line or a block,
/// select a line or a paragraph, Smart Home, and turn lines into a list or a table. Each is a
/// pure function of the text, its parse and the selection, like the rest of `EditCommands`.
extension EditCommands {

    // MARK: - Units

    /// The lines of the block that moves and selects as one around line `i`: a code block
    /// (its fences included), a table, display math, an embed or a run of images. Nil for any other line.
    static func blockUnit(_ doc: MarkdownDocument, _ rules: SelectionRules, line i: Int) -> Range<Int>? {
        if let leaf = rules.leaf(at: doc.lines[i].start) { return leaf.lines }
        for block in rules.codeBlocks {
            let last = block.close ?? lastCodeLine(doc, from: block.open)
            if block.open <= i && i <= last { return block.open..<(last + 1) }
        }
        return nil
    }

    private static func lastCodeLine(_ doc: MarkdownDocument, from open: Int) -> Int {
        var j = open + 1
        while j < doc.lines.count, case .code = doc.lines[j].style.block { j += 1 }
        return j - 1
    }

    /// A list item at line `i` with the deeper lines under it (its nested items).
    static func itemLines(_ doc: MarkdownDocument, line i: Int) -> Range<Int> {
        guard let indent = doc.lines[i].style.block.listIndent else { return i..<(i + 1) }
        var j = i + 1
        while j < doc.lines.count, let d = doc.lines[j].style.block.listIndent, d > indent { j += 1 }
        return i..<j
    }

    /// The run of lines of one kind around line `i`: a whole list (any depth), a quote, a run
    /// of paragraph lines, or the block unit. Nil on a blank line.
    static func paragraphLines(_ doc: MarkdownDocument, _ rules: SelectionRules, line i: Int) -> Range<Int>? {
        if let unit = blockUnit(doc, rules, line: i) { return unit }
        enum Family { case list, quote, text }
        func family(_ k: Int) -> Family? {
            let line = doc.lines[k]
            if k == 0 || line.style.isTitle { return nil }
            if blockUnit(doc, rules, line: k) != nil { return nil }
            switch line.style.block {
            case .bullet, .ordered, .task: return .list
            case .quote: return .quote
            case .paragraph: return .text
            default: return nil
            }
        }
        guard let f = family(i) else {
            if case .blank = doc.lines[i].style.block { return nil }
            return i..<(i + 1)
        }
        var a = i, b = i + 1
        while a > 1, family(a - 1) == f { a -= 1 }
        while b < doc.lines.count, family(b) == f { b += 1 }
        return a..<b
    }

    /// The heading lines whose sections hold line `i`, innermost first (the title is no section).
    public static func enclosingHeadings(_ doc: MarkdownDocument, line i: Int) -> [Int] {
        var out: [Int] = []
        var limit = Int.max
        var k = i
        while k > 0 {
            if case .heading(let level) = doc.lines[k].style.block, !doc.lines[k].style.isTitle, level < limit {
                out.append(k)
                limit = level
                if level <= 1 { break }
            }
            k -= 1
        }
        return out
    }

    static func range(_ doc: MarkdownDocument, lines r: Range<Int>) -> Range<Int> {
        doc.lines[r.lowerBound].start..<doc.lines[r.upperBound - 1].end
    }

    /// The lines a selection touches: a range that ends at a line's start leaves that line out.
    static func touchedLines(_ doc: MarkdownDocument, _ selection: Range<Int>) -> Range<Int> {
        let a = doc.lineIndex(containing: selection.lowerBound)
        var b = doc.lineIndex(containing: selection.upperBound)
        if !selection.isEmpty, b > a, selection.upperBound == doc.lines[b].start { b -= 1 }
        return a..<(b + 1)
    }

    // MARK: - Expand and shrink a selection

    /// The ranges expanding from `origin` steps through, smallest first: the word, a styled
    /// span (inside its marks, then with them), the line's text, the line, the list item with
    /// its nested items, the block (a whole list, quote, code block, table, formula), each
    /// section a heading holds it in, the page's body, the whole page. Each is already a legal
    /// selection, and each holds the one before.
    public static func selectionSteps(text: NSString, document doc: MarkdownDocument, rules: SelectionRules,
                                      from origin: Range<Int>) -> [Range<Int>] {
        guard !doc.lines.isEmpty else { return [] }
        let length = text.length
        let o = min(origin.lowerBound, length)..<min(origin.upperBound, length)
        var candidates: [Range<Int>] = []
        let lines = touchedLines(doc, o)
        let i = lines.lowerBound
        let line = doc.lines[i]
        let unit = blockUnit(doc, rules, line: i)

        if lines.count == 1, rules.leaf(at: line.start) == nil {
            let cs = rules.contentStart(ofLineAt: line.start)
            // The word.
            if cs < line.end {
                text.enumerateSubstrings(in: NSRange(location: cs, length: line.end - cs), options: [.byWords, .substringNotRequired]) { _, r, _, stop in
                    let w = r.location..<NSMaxRange(r)
                    if w.lowerBound <= o.lowerBound, o.upperBound <= w.upperBound {
                        candidates.append(w)
                        stop.pointee = true
                    } else if w.lowerBound > o.upperBound {
                        stop.pointee = true
                    }
                }
            }
            // Styled spans around it, innermost first.
            let spans = rules.spans(ofLine: i).filter { $0.outer.lowerBound <= o.lowerBound && o.upperBound <= $0.outer.upperBound }
            for span in spans.sorted(by: { $0.outer.count < $1.outer.count }) {
                if span.kind != .pill, !span.content.isEmpty { candidates.append(span.content) }
                candidates.append(span.outer)
            }
            // The line's text, then the line with its marker.
            if cs < line.end { candidates.append(cs..<line.end) }
            candidates.append(line.range)
        }
        // Code lines: the code, then the block with its fences.
        if let unit, rules.leaf(at: line.start) == nil, unit.count > 2 {
            let last = lines.upperBound - 1
            if i > unit.lowerBound, last < unit.upperBound - 1 {
                candidates.append(range(doc, lines: (unit.lowerBound + 1)..<(unit.upperBound - 1)))
            }
        }
        // A list item with its nested items.
        if doc.lines[i].style.block.listIndent != nil {
            let item = itemLines(doc, line: i)
            if item.upperBound >= lines.upperBound { candidates.append(range(doc, lines: item)) }
        }
        // The block.
        if let block = paragraphLines(doc, rules, line: i), block.upperBound >= lines.upperBound {
            candidates.append(range(doc, lines: block))
        }
        // Sections.
        for h in enclosingHeadings(doc, line: i) {
            if let body = Folding.sectionLines(doc, heading: h) {
                candidates.append(range(doc, lines: h..<body.upperBound))
            } else {
                candidates.append(doc.lines[h].range)
            }
        }
        // The page's body, then all of it.
        if doc.lines.count > 1 {
            var last = doc.lines.count - 1
            while last > 1, case .blank = doc.lines[last].style.block { last -= 1 }
            candidates.append(doc.lines[1].start..<doc.lines[last].end)
        }
        candidates.append(0..<length)

        var out: [Range<Int>] = []
        var current = o
        for c in candidates {
            let r = rules.normalize(c, previous: c)
            guard r.lowerBound <= current.lowerBound, r.upperBound >= current.upperBound, r != current, !r.isEmpty else { continue }
            out.append(r)
            current = r
        }
        return out
    }

    /// The next larger selection than `selection`, stepping from `origin` (where expanding began;
    /// the selection itself when it didn't). Nil when there is none.
    public static func expandSelection(text: NSString, document doc: MarkdownDocument, rules: SelectionRules,
                                       selection: Range<Int>, origin: Range<Int>? = nil) -> Range<Int>? {
        let from = origin.flatMap { $0.lowerBound >= selection.lowerBound && $0.upperBound <= selection.upperBound ? $0 : nil } ?? selection
        return selectionSteps(text: text, document: doc, rules: rules, from: from).first {
            $0.lowerBound <= selection.lowerBound && $0.upperBound >= selection.upperBound && $0 != selection
        }
    }

    /// The step before `selection` on the way out from `origin`: the largest one inside it,
    /// else `origin` itself. Nil when the selection is already `origin` (or a caret).
    public static func shrinkSelection(text: NSString, document doc: MarkdownDocument, rules: SelectionRules,
                                       selection: Range<Int>, origin: Range<Int>?) -> Range<Int>? {
        guard !selection.isEmpty else { return nil }
        let from = origin.flatMap { $0.lowerBound >= selection.lowerBound && $0.upperBound <= selection.upperBound ? $0 : nil }
            ?? selection.lowerBound..<selection.lowerBound
        guard from != selection else { return nil }
        let steps = [from] + selectionSteps(text: text, document: doc, rules: rules, from: from)
        return steps.last { $0.lowerBound >= selection.lowerBound && $0.upperBound <= selection.upperBound && $0 != selection }
    }

    // MARK: - Select Line / Select Paragraph

    /// Select Line: the lines the selection touches, marker included. Again on whole lines:
    /// the next line too.
    public static func selectLine(document doc: MarkdownDocument, rules: SelectionRules, selection: Range<Int>) -> Range<Int>? {
        guard !doc.lines.isEmpty else { return nil }
        let lines = touchedLines(doc, selection)
        var r = range(doc, lines: lines)
        if r == selection || (r.lowerBound == selection.lowerBound && selection.upperBound == doc.lines[lines.upperBound - 1].fullEnd) {
            guard lines.upperBound < doc.lines.count else { return nil }
            r = r.lowerBound..<doc.lines[lines.upperBound].end
        }
        return rules.normalize(r, previous: r)
    }

    /// Select Paragraph: the block around the selection (a whole list, quote, code block,
    /// table, formula, or run of text lines).
    public static func selectParagraph(document doc: MarkdownDocument, rules: SelectionRules, selection: Range<Int>) -> Range<Int>? {
        guard !doc.lines.isEmpty else { return nil }
        let lines = touchedLines(doc, selection)
        let a = paragraphLines(doc, rules, line: lines.lowerBound) ?? lines
        let b = paragraphLines(doc, rules, line: lines.upperBound - 1) ?? lines
        let r = range(doc, lines: min(a.lowerBound, b.lowerBound)..<max(a.upperBound, b.upperBound))
        return rules.normalize(r, previous: r)
    }

    /// A triple-click or triple-tap's line: its text, without its block marker (`- [ ] `, `> `, `## `).
    public static func lineText(document doc: MarkdownDocument, rules: SelectionRules, at offset: Int) -> Range<Int>? {
        guard !doc.lines.isEmpty, rules.leaf(at: offset) == nil else { return nil }
        let line = doc.lines[doc.lineIndex(containing: offset)]
        let cs = rules.contentStart(ofLineAt: line.start)
        guard cs < line.end else { return nil }
        return rules.normalize(cs..<line.end, previous: cs..<line.end)
    }

    // MARK: - Smart Home

    /// Where ⌘← (or Home) goes from `caret` on its line: first to the start of the line's text
    /// (after its block marker and any indent), then, pressed there, to where the line itself
    /// starts (the same place when a marker is no caret stop).
    public static func smartHome(text: NSString, document doc: MarkdownDocument, rules: SelectionRules, caret: Int) -> Int {
        guard !doc.lines.isEmpty else { return 0 }
        let line = doc.lines[doc.lineIndex(containing: caret)]
        let cs = rules.contentStart(ofLineAt: line.start)
        var first = cs
        while first < line.end, LineParser.isWhitespace(text.character(at: first)) { first += 1 }
        if first == line.end { first = cs }
        return caret == first ? cs : first
    }

    // MARK: - Move a line or a block

    /// ⌥⌘↑ / ⌥⌘↓: the lines the selection touches swap with the unit above (below). A list item
    /// takes its nested items with it and passes a sibling with its own; a code block, table,
    /// formula or embed moves and is passed as one. Code lines move inside their block. The
    /// selection follows the text; ordered lists the move touched are numbered again. One edit.
    /// Nil when nothing can move (the title, the top or the end of the page).
    public static func moveLines(text: NSString, document doc: MarkdownDocument, selection: Range<Int>, up: Bool) -> TextEdit? {
        guard doc.lines.count > 2 else { return nil }
        let rules = SelectionRules(document: doc, text: text)
        let lines = doc.lines
        var unit = touchedLines(doc, selection)
        guard unit.lowerBound > 0 else { return nil }
        // Inside one code block (its code, not a fence): lines move within it.
        var inCode = false
        if let a = blockUnit(doc, rules, line: unit.lowerBound), a == blockUnit(doc, rules, line: unit.upperBound - 1),
           rules.leaf(at: lines[a.lowerBound].start) == nil, unit.lowerBound > a.lowerBound, unit.upperBound < a.upperBound,
           lines[a.upperBound - 1].style.block == .codeFence {
            inCode = true
        } else {
            for k in [unit.lowerBound, unit.upperBound - 1] {
                if let b = blockUnit(doc, rules, line: k) { unit = min(unit.lowerBound, b.lowerBound)..<max(unit.upperBound, b.upperBound) }
            }
        }
        let indent = inCode ? nil : lines[unit.lowerBound].style.block.listIndent
        if let indent {
            var b = unit.upperBound
            while b < lines.count, let d = lines[b].style.block.listIndent, d > indent { b += 1 }
            unit = unit.lowerBound..<b
        }
        // What it passes.
        var neighbor: Range<Int>
        if up {
            let k = unit.lowerBound - 1
            guard k >= 1 else { return nil }
            if inCode {
                guard case .code = lines[k].style.block else { return nil }
                neighbor = k..<(k + 1)
            } else if let b = blockUnit(doc, rules, line: k) {
                neighbor = b
            } else if let indent, let d = lines[k].style.block.listIndent, d > indent {
                var j = k
                while j > 1, let e = lines[j].style.block.listIndent, e > indent { j -= 1 }
                neighbor = lines[j].style.block.listIndent == indent ? j..<(k + 1) : k..<(k + 1)
            } else {
                neighbor = k..<(k + 1)
            }
        } else {
            let k = unit.upperBound
            guard k < lines.count else { return nil }
            if inCode {
                guard case .code = lines[k].style.block else { return nil }
                neighbor = k..<(k + 1)
            } else if let b = blockUnit(doc, rules, line: k) {
                neighbor = b
            } else if let indent, lines[k].style.block.listIndent == indent {
                neighbor = itemLines(doc, line: k)
            } else {
                neighbor = k..<(k + 1)
            }
        }
        guard neighbor.lowerBound >= 1 else { return nil }
        let unitRange = range(doc, lines: unit), neighborRange = range(doc, lines: neighbor)
        func sub(_ r: Range<Int>) -> String { text.substring(with: NSRange(location: r.lowerBound, length: r.count)) }
        let moved = sub(unitRange), passed = sub(neighborRange)
        let span: Range<Int>, replacement: String, shift: Int
        if up {
            span = neighborRange.lowerBound..<unitRange.upperBound
            replacement = moved + "\n" + passed
            shift = -(neighborRange.count + 1)
        } else {
            span = unitRange.lowerBound..<neighborRange.upperBound
            replacement = passed + "\n" + moved
            shift = neighborRange.count + 1
        }
        let sel = (selection.lowerBound + shift)..<(selection.upperBound + shift)
        // Ordered lists the move touched, numbered again in the same edit.
        let after = text.replacingCharacters(in: NSRange(location: span.lowerBound, length: span.count), with: replacement) as NSString
        let newDoc = MarkdownDocument(text: after)
        let first = newDoc.lineIndex(containing: span.lowerBound), last = newDoc.lineIndex(containing: span.upperBound)
        let start = TypingRules.listStart(document: doc, at: span.lowerBound)
        guard let renumber = TypingRules.renumber(text: after, document: newDoc, lines: first...last, previousStart: start, selection: sel) else {
            return TextEdit(range: span, replacement: replacement, selection: sel)
        }
        let final = after.replacingCharacters(in: NSRange(location: renumber.range.lowerBound, length: renumber.range.count),
                                              with: renumber.replacement) as NSString
        let lo = min(span.lowerBound, renumber.range.lowerBound), hi = max(span.upperBound, renumber.range.upperBound)
        let grown = final.length - after.length
        return TextEdit(range: lo..<hi, replacement: final.substring(with: NSRange(location: lo, length: hi - lo + grown)),
                        selection: renumber.selection)
    }

    // MARK: - Make List / Tasks / Numbered / Table

    public enum ListKind: Sendable, CaseIterable {
        case bullets, tasks, numbered
    }

    /// Make List, Make Tasks, Make Numbered: every text line the selection touches becomes an
    /// item of that kind (a list item keeps its depth; code, math, tables, images and blank
    /// lines stay as they are). The lines come back selected. Nil when nothing would change.
    public static func makeList(_ kind: ListKind, text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let rules = SelectionRules(document: doc, text: text)
        let lines = touchedLines(doc, selection)
        var numbers: [Int: Int] = [:]
        var out: [String] = []
        for i in lines {
            let line = doc.lines[i]
            let s = lineText(text, line)
            let skip: Bool = switch line.style.block {
            case .paragraph, .heading, .quote, .bullet, .ordered, .task: line.style.isTitle || blockUnit(doc, rules, line: i) != nil
            default: true
            }
            if skip || s.trimmingCharacters(in: .whitespaces).isEmpty { out.append(s); continue }
            let indent = line.style.block.listIndent ?? 0
            let body = String(decoding: Array(s.utf16)[min(line.style.contentStart, s.utf16.count)...], as: UTF16.self)
            for d in numbers.keys where d > indent { numbers[d] = nil }
            let marker: String
            switch kind {
            case .bullets: marker = "- "
            case .tasks:
                if case .task(_, let checked) = line.style.block { marker = checked ? "- [x] " : "- [ ] " } else { marker = "- [ ] " }
            case .numbered:
                let n = (numbers[indent] ?? 0) + 1
                numbers[indent] = n
                marker = "\(n). "
            }
            out.append(String(repeating: " ", count: indent) + marker + body)
        }
        let r = range(doc, lines: lines)
        let replacement = out.joined(separator: "\n")
        guard replacement != text.substring(with: NSRange(location: r.lowerBound, length: r.count)) else { return nil }
        return TextEdit(range: r, replacement: replacement, selection: r.lowerBound..<(r.lowerBound + (replacement as NSString).length))
    }

    /// Make Table: the lines the selection touches become a pipe table, the first one its
    /// header. Cells split at tabs (a spreadsheet's rows), else at commas when every line has
    /// one, else each line is one cell. Nil on a title, code, a table or blank lines only.
    public static func makeTable(text: NSString, document doc: MarkdownDocument, selection: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let rules = SelectionRules(document: doc, text: text)
        let lines = touchedLines(doc, selection)
        var rows: [String] = []
        for i in lines {
            let line = doc.lines[i]
            if line.style.isTitle || blockUnit(doc, rules, line: i) != nil { return nil }
            switch line.style.block {
            case .tableRow, .tableDelimiter, .tableAttributes, .code, .codeFence, .math, .mathFence, .mathLine, .image: return nil
            default: break
            }
            let s = lineText(text, line)
            let body = String(decoding: Array(s.utf16)[min(line.style.contentStart, s.utf16.count)...], as: UTF16.self)
            if !body.trimmingCharacters(in: .whitespaces).isEmpty { rows.append(body) }
        }
        guard !rows.isEmpty else { return nil }
        let separator: String? = rows.contains { $0.contains("\t") } ? "\t" : rows.allSatisfy { $0.contains(",") } ? "," : nil
        let cells = rows.map { row in
            (separator.map { row.components(separatedBy: $0) } ?? [row]).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let width = cells.map(\.count).max() ?? 1
        let table = PipeTable(header: Array((cells[0] + Array(repeating: "", count: width)).prefix(width)), rows: Array(cells.dropFirst()))
        let r = range(doc, lines: lines)
        let replacement = table.markdown()
        let end = r.lowerBound + (replacement as NSString).length
        return TextEdit(range: r, replacement: replacement, selection: r.lowerBound..<end)
    }
}

/// Folding a heading: its section's lines are left out of layout (never out of the text). A fold
/// is named by its heading, so it survives edits elsewhere and is kept per device.
public enum Folding {

    /// The lines a folded heading at line `heading` hides: those after it up to the next heading
    /// of its level or higher, blank lines at the end left showing. Nil when there are none.
    public static func sectionLines(_ doc: MarkdownDocument, heading i: Int) -> Range<Int>? {
        guard i < doc.lines.count, case .heading(let level) = doc.lines[i].style.block, !doc.lines[i].style.isTitle else { return nil }
        var j = i + 1
        while j < doc.lines.count {
            if case .heading(let l) = doc.lines[j].style.block, l <= level { break }
            j += 1
        }
        while j > i + 1, case .blank = doc.lines[j - 1].style.block { j -= 1 }
        return j > i + 1 ? (i + 1)..<j : nil
    }

    /// The headings that can fold, with the name each fold is kept under: the heading's level
    /// and text, and which one of that name it is.
    public static func headings(_ doc: MarkdownDocument, _ text: some UTF16Text) -> [(line: Int, key: String)] {
        var seen: [String: Int] = [:]
        return PageHeadings.list(doc, text).compactMap { h in
            let name = "\(h.level) \(h.text)"
            let n = seen[name, default: 0]
            seen[name] = n + 1
            guard sectionLines(doc, heading: h.line) != nil else { return nil }
            return (h.line, n == 0 ? name : "\(name) #\(n)")
        }
    }

    /// The heading line whose section holds line `i` (the nearest heading at or above it that folds).
    public static func heading(_ doc: MarkdownDocument, containing i: Int) -> Int? {
        for h in EditCommands.enclosingHeadings(doc, line: i) {
            if h == i { return h }
            if let s = sectionLines(doc, heading: h), s.contains(i) { return h }
        }
        return nil
    }
}
