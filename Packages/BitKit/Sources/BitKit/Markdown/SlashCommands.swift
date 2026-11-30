import Foundation

/// Slash commands (PLAN §3, M3): `/table`, `/date`, `/math`, … in the same
/// completion UI as `[[` and `@`. Every command is a plain markdown edit, so
/// storage stays the text you'd have typed.
public enum SlashCommand: String, Sendable, CaseIterable {
    case table, task, heading, subheading, bullet, numbered, quote, callout, code, math, inlineMath, date, image, collection, divider, link

    public var title: String {
        switch self {
        case .table: "Table"
        case .task: "Task"
        case .heading: "Heading"
        case .subheading: "Subheading"
        case .bullet: "Bulleted List"
        case .numbered: "Numbered List"
        case .quote: "Quote"
        case .callout: "Callout"
        case .code: "Code Block"
        case .math: "Math Block"
        case .inlineMath: "Inline Math"
        case .date: "Date"
        case .image: "Image or PDF"
        case .collection: "Collection View"
        case .divider: "Divider"
        case .link: "Link to Page"
        }
    }

    /// An SF Symbol for the row.
    public var symbol: String {
        switch self {
        case .table: "tablecells"
        case .task: "checklist"
        case .heading: "textformat.size.larger"
        case .subheading: "textformat.size"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .quote: "text.quote"
        case .callout: "exclamationmark.bubble"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .math: "function"
        case .inlineMath: "x.squareroot"
        case .date: "calendar"
        case .image: "photo"
        case .collection: "square.grid.2x2"
        case .divider: "minus"
        case .link: "link"
        }
    }

    /// The markdown it writes, shown as the row's secondary text.
    public var hint: String {
        switch self {
        case .table: "| a | b |"
        case .task: "- [ ]"
        case .heading: "##"
        case .subheading: "###"
        case .bullet: "-"
        case .numbered: "1."
        case .quote: ">"
        case .callout: "> [!note]"
        case .code: "```"
        case .math: "$$"
        case .inlineMath: "$x$"
        case .date: "@"
        case .image: ""
        case .collection: "```bit-view"
        case .divider: "---"
        case .link: "[["
        }
    }

    /// Other words that find it (English and Korean).
    var aliases: [String] {
        switch self {
        case .table: ["grid", "표"]
        case .task: ["todo", "checkbox", "할일", "체크"]
        case .heading: ["h2", "title", "제목"]
        case .subheading: ["h3", "소제목"]
        case .bullet: ["list", "ul", "목록"]
        case .numbered: ["ol", "번호"]
        case .quote: ["blockquote", "인용"]
        case .callout: ["note", "admonition", "알림"]
        case .code: ["pre", "코드"]
        case .math: ["equation", "latex", "tex", "수식"]
        case .inlineMath: ["equation", "수식"]
        case .date: ["today", "day", "날짜"]
        case .image: ["photo", "picture", "pdf", "file", "이미지", "사진"]
        case .collection: ["database", "view", "embed", "gallery", "board", "컬렉션", "데이터베이스"]
        case .divider: ["rule", "hr", "line", "구분선"]
        case .link: ["page", "링크"]
        }
    }

    /// Commands matching `query`, best first (all of them for an empty query).
    public static func matches(_ query: String) -> [SlashCommand] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return allCases }
        let scored: [(SlashCommand, Int)] = allCases.compactMap { c in
            let best = ([c.title, c.rawValue] + c.aliases).compactMap { FuzzyMatch.score(q, $0) }.max()
            return best.map { (c, $0) }
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

extension EditCommands {

    /// `/query` before the caret: at the start of a line's content or after a
    /// space, letters only (a space closes it). Not inside paths or URLs.
    static func slashTrigger(units: [UInt16], line: MarkdownDocument.Line, caret: Int) -> CompletionTrigger? {
        var j = units.count - 1
        while j >= 0, units.count - j <= 21 {
            let c = units[j]
            if c == A.slash {
                let prevOK = j == 0 || LineParser.isWhitespace(units[j - 1]) || j == line.style.contentStart
                guard prevOK else { return nil }
                return .slash(range: (line.start + j)..<caret, query: String(decoding: units[(j + 1)...], as: UTF16.self))
            }
            guard LineParser.isLetter(c) || LineParser.isDigit(c) else { return nil }
            j -= 1
        }
        return nil
    }

    /// The edit a slash command makes. `trigger` is the `/query` range.
    /// Line commands rewrite the line the slash is on (an empty line gets the
    /// block; a line with text becomes a task, heading or quote); blocks that
    /// need their own lines (table, code, math, divider) go on a new line.
    /// `/date` and `/link` turn into `@` and `[[`, which open their own completion.
    public static func slash(_ command: SlashCommand, text: NSString, document doc: MarkdownDocument, trigger: Range<Int>) -> TextEdit? {
        guard !doc.lines.isEmpty else { return nil }
        let line = doc.lines[doc.lineIndex(containing: trigger.lowerBound)]
        // The line without the `/query`.
        let before = text.substring(with: NSRange(location: line.start, length: trigger.lowerBound - line.start))
        let after = text.substring(with: NSRange(location: trigger.upperBound, length: line.end - trigger.upperBound))
        var rest = (before + after)
        let indent = String(rest.prefix { $0 == " " || $0 == "\t" })
        // What's on the line apart from its own block marker (`- `, `> `…).
        let (style, _) = LineParser.parse(Array(rest.utf16), state: line.startState, isFirstLine: false)
        var body = String(decoding: Array(rest.utf16)[min(style.contentStart, rest.utf16.count)...], as: UTF16.self)
        // A trigger after a word leaves its space behind: drop it.
        if after.isEmpty, !body.trimmingCharacters(in: .whitespaces).isEmpty {
            while body.hasSuffix(" ") { body.removeLast(); rest.removeLast() }
        }
        let lineRange = line.start..<line.end
        let isEmpty = body.trimmingCharacters(in: .whitespaces).isEmpty

        func prefix(_ marker: String) -> TextEdit {
            let new = indent + marker + body
            let caret = line.start + (new as NSString).length
            return TextEdit(range: lineRange, replacement: new, selection: caret..<caret)
        }
        /// A block on its own lines: in place of an empty line, else after this one.
        /// `caretAt` is an offset into `block`.
        func block(_ block: String, caretAt: Int) -> TextEdit {
            if isEmpty && !line.style.isTitle {
                let caret = line.start + caretAt
                return TextEdit(range: lineRange, replacement: block, selection: caret..<caret)
            }
            let kept = rest
            let caret = line.start + (kept as NSString).length + 1 + caretAt
            return TextEdit(range: lineRange, replacement: kept + "\n" + block, selection: caret..<caret)
        }
        /// Text in place of the trigger (no line change).
        func inline(_ s: String, caretAt: Int) -> TextEdit {
            let caret = trigger.lowerBound + caretAt
            return TextEdit(range: trigger, replacement: s, selection: caret..<caret)
        }

        switch command {
        case .task: return line.style.isTitle ? nil : prefix("- [ ] ")
        case .heading: return line.style.isTitle ? nil : prefix("## ")
        case .subheading: return line.style.isTitle ? nil : prefix("### ")
        case .bullet: return line.style.isTitle ? nil : prefix("- ")
        case .numbered: return line.style.isTitle ? nil : prefix("1. ")
        case .quote: return line.style.isTitle ? nil : prefix("> ")
        case .callout:
            if line.style.isTitle { return nil }
            return isEmpty ? prefix("> [!note] ") : block("> [!note] ", caretAt: 10)
        case .table:
            let t = "| Column | Column |\n| --- | --- |\n|  |  |"
            return block(t, caretAt: 2)
        case .code:
            return block("```\n\n```", caretAt: 4)
        case .math:
            return block("$$\n\n$$", caretAt: 3)
        case .inlineMath:
            return inline("$$", caretAt: 1)
        case .divider:
            return block("---", caretAt: 3)
        case .date:
            return inline("@", caretAt: 1)
        case .link:
            return inline("[[", caretAt: 2)
        case .image, .collection:
            return inline("", caretAt: 0)   // the app opens a picker and inserts at the caret
        }
    }
}

/// `[[Title|p:<id>]]`: a link to a page.
public enum PageLink {
    /// The title can't end the link early or start another one: `|` → `-`, `]]` → `] ]`, `[[` → `[ [`.
    public static func markdown(id: String, title: String) -> String {
        let clean = title.replacingOccurrences(of: "|", with: "-").replacingOccurrences(of: "]]", with: "] ]")
            .replacingOccurrences(of: "[[", with: "[ [")
        return "[[\(clean)|p:\(id)]]"
    }

    /// A link to a heading (M7-1): `[[Title › Heading|p:id#Heading]]`; with
    /// no title (a link inside the same page) the label is the heading alone.
    public static func markdown(id: String, title: String?, heading: String) -> String {
        let h = cleanHeading(heading)
        let label = title.map { "\($0) › \(h)" } ?? h
        let clean = label.replacingOccurrences(of: "|", with: "-").replacingOccurrences(of: "]]", with: "] ]")
            .replacingOccurrences(of: "[[", with: "[ [")
        return "[[\(clean)|p:\(id)#\(h)]]"
    }

    /// A heading's text as a link target holds it: on one line, no `|`, `]]` or `[[`.
    public static func cleanHeading(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "|", with: "-")
            .replacingOccurrences(of: "]]", with: "] ]").replacingOccurrences(of: "[[", with: "[ [")
    }

    /// A link run's payload (`p:id` or `p:id#Heading`): the page and the heading it names.
    public static func target(_ payload: String) -> (id: String, heading: String?)? {
        guard payload.hasPrefix("p:") else { return nil }
        let rest = payload.dropFirst(2)
        guard let hash = rest.firstIndex(of: "#") else { return rest.isEmpty ? nil : (String(rest), nil) }
        let heading = String(rest[rest.index(after: hash)...])
        let id = String(rest[..<hash])
        return id.isEmpty ? nil : (id, heading.isEmpty ? nil : heading)
    }
}

/// ` ```bit-view collection=p:<id> view=<kind> ``` `: a collection shown inside a page (M4).
public enum CollectionEmbed {
    public static func markdown(collection id: String, view: String = "table") -> String {
        "```bit-view collection=p:\(id) view=\(view)\n```"
    }

    /// A fence's info string (`bit-view collection=p:<id> view=<kind>`): the
    /// collection's id, and the view if it names one. Nil without a collection.
    public static func parse(info: String) -> (collection: String, view: String?)? {
        guard info.hasPrefix("bit-view") else { return nil }
        var id: String?, view: String?
        for part in info.dropFirst(8).split(separator: " ") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            if kv[0] == "collection" { id = kv[1].hasPrefix("p:") ? String(kv[1].dropFirst(2)) : kv[1] }
            if kv[0] == "view" { view = kv[1] }
        }
        return id.map { ($0, view) }
    }

    /// The embed a fence opens at line `i`, by the one rule the editor and share pages share: an opening line of
    /// exactly three backticks and `bit-view` naming a collection, closed by a fence within 3 lines (an embed has
    /// no body). Any other fence is a code block.
    public static func parse(_ doc: MarkdownDocument, fenceAt i: Int, in text: some UTF16Text) -> (close: Int, collection: String, view: String?)? {
        let open = String(decoding: text.utf16Units(in: doc.lines[i].range), as: UTF16.self).trimmingCharacters(in: .whitespaces)
        guard open.hasPrefix("```bit-view"),
              let close = (i + 1..<min(doc.lines.count, i + 4)).first(where: { doc.lines[$0].style.block == .codeFence }),
              let embed = parse(info: String(open.dropFirst(3))) else { return nil }
        return (close, embed.collection, embed.view)
    }
}
