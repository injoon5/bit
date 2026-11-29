import Foundation

/// Print templates (PLAN §9, M3). Each is a Typst file in `Resources/Print`
/// that styles the same body markup, so every template handles headings,
/// lists, tasks, quotes and callouts, code, tables, math, images, footnotes
/// and links, in Korean, English or both.
public enum PrintTemplate: String, Sendable, CaseIterable, Codable {
    case simple, report, speech, letter, handout

    public var title: String {
        switch self {
        case .simple: "Simple"
        case .report: "Report"
        case .speech: "Speech"
        case .letter: "Letter"
        case .handout: "Handout"
        }
    }

    public var summary: String {
        switch self {
        case .simple: "A quiet page, justified or ragged"
        case .report: "Numbered sections, Computer Modern"
        case .speech: "A large script, then your notecards"
        case .letter: "Dated, one page, a signature"
        case .handout: "Two columns, compact"
        }
    }

    /// Whether the template takes the Font setting (Pretendard or New York).
    public var hasFontChoice: Bool { self == .simple || self == .letter || self == .handout }

    /// The Typst file for a font: Simple is one template to you, but each font
    /// gets its own tuned design (Pretendard: `minimal.typ`, New York: `essay.typ`).
    func file(_ font: TypstRenderer.BodyFont) -> String {
        self == .simple ? (font == .sfPro ? "minimal" : "essay") : rawValue
    }

    /// The default for a page: Simple.
    public static func `default`(for kind: PageKind) -> PrintTemplate { .simple }
}

/// The print font for templates that offer one.
public enum PrintFont: String, Sendable, CaseIterable, Codable {
    case sans, serif
    public var title: String { self == .sans ? "Pretendard" : "New York" }
}

/// What a page prints with, stored in its `printTemplate` field (synced):
/// `"simple"`, or with an explicit font `"simple:serif"`. No font: the page's
/// Aa font decides (SF Pro → Pretendard, New York → New York).
public struct PrintChoice: Sendable, Equatable {
    public var template: PrintTemplate
    public var font: PrintFont?

    public init(template: PrintTemplate, font: PrintFont? = nil) {
        self.template = template
        self.font = font
    }

    public init(stored: String?, kind: PageKind) {
        let parts = (stored ?? "").split(separator: ":").map(String.init)
        // Names from earlier builds.
        let legacy = ["essay": PrintTemplate.simple, "minimal": .simple, "letter-sans": .letter, "daily": .simple]
        template = parts.first.flatMap { PrintTemplate(rawValue: $0) ?? legacy[$0] } ?? .default(for: kind)
        font = parts.count > 1 ? PrintFont(rawValue: parts[1]) : (parts.first == "minimal" || parts.first == "letter-sans" ? .sans : nil)
    }

    public var stored: String { font.map { "\(template.rawValue):\($0.rawValue)" } ?? template.rawValue }
}

/// Renders bit markdown to Typst (D10). It walks the same `MarkdownDocument`
/// the editor uses, so print and screen agree on what each line is. Markers
/// are dropped; each line is its own paragraph (M0-1); the first line is the
/// title and goes to the template.
public enum TypstRenderer {

    public enum BodyFont: String, Sendable { case sfPro = "sf", newYork = "ny" }

    public struct Options: Sendable {
        public var template: PrintTemplate
        public var bodyFont: BodyFont
        /// Shown under the title by templates that print a date (ISO).
        public var date: String?
        /// Image files for `![](blob:…)` / relative paths: the name inside the root folder.
        public var imagePath: @Sendable (String) -> String?

        public init(template: PrintTemplate = .simple, bodyFont: BodyFont = .newYork, date: String? = nil,
                    imagePath: @escaping @Sendable (String) -> String? = { _ in nil }) {
            self.template = template
            self.bodyFont = bodyFont
            self.date = date
            self.imagePath = imagePath
        }
    }

    /// The Typst source of a template (`Resources/Print/<name>.typ`, after `common.typ`).
    public static func templateSource(_ t: PrintTemplate, font: BodyFont = .newYork) -> String {
        func load(_ name: String) -> String {
            guard let url = Bundle.module.url(forResource: name, withExtension: "typ", subdirectory: "Print"),
                  let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
            return s
        }
        return load("common") + "\n" + load(t.file(font))
    }

    /// Kept for callers that only pick a font (M0–M2): the Simple template.
    public static func render(_ markdown: String, font: BodyFont = .newYork) -> String {
        render(markdown, options: Options(template: .simple, bodyFont: font))
    }

    public static func render(_ markdown: String, options: Options) -> String {
        let text = PageText.nfc(markdown)
        let units = Array(text.utf16)
        let doc = MarkdownDocument(text: units)
        let stats = PageText.stats(text)
        let title = doc.lines.first.map { inline(Array(units[$0.start..<$0.end]), $0.style, options) } ?? ""
        var out = "// Generated by bit (TypstRenderer, \(options.template.rawValue)).\n"
        let face: BodyFont = options.template.hasFontChoice ? options.bodyFont : .newYork
        out += templateSource(options.template, font: face)
        out += "\n#show: bit-doc.with(title: [\(title)], date: \(options.date.map { quoted(formatDate($0, korean: stats.isMostlyKorean)) } ?? "none"), "
        out += "lang: \"\(stats.isMostlyKorean ? "ko" : "en")\", body-font: \"\(face.rawValue)\")\n\n"
        let notes = footnotes(doc, units)
        if options.template == .speech {
            let (script, cards) = speechParts(doc, units)
            out += body(doc, units, options, footnotes: notes, lines: script)
            if !cards.isEmpty {
                out += "\n#bit-cards(title: [\(title)], lang: \"\(stats.isMostlyKorean ? "ko" : "en")\", (\n"
                for c in cards {
                    let content = c.lines.map { l -> String in
                        let u = Array(l.utf16)
                        let (st, _) = LineParser.parse(u, state: .normal, isFirstLine: false)
                        return inline(u, st, options, footnotes: notes)
                    }.joined(separator: " #linebreak()\n")
                    out += "  ([\(inline(Array(c.label.utf16), LineParser.inline(Array(c.label.utf16)), options))], [\(content)]),\n"
                }
                out += "))\n"
            }
        } else {
            out += body(doc, units, options, footnotes: notes)
        }
        return out
    }

    struct Card { var label: String; var lines: [String] }

    /// Speech: the script lines, and the cards. A `## Notecards` / `## 노트카드`
    /// section holds them (`###` = a card's label, the lines under it = the
    /// card); otherwise each `##` section of the script is a card, with its
    /// list items (or its paragraphs' first sentences).
    static func speechParts(_ doc: MarkdownDocument, _ units: [UInt16]) -> (script: Range<Int>, cards: [Card]) {
        let lines = doc.lines
        func text(_ i: Int) -> String { PageText.plain(Array(units[lines[i].start..<lines[i].end]), lines[i].style).trimmingCharacters(in: .whitespaces) }
        func level(_ i: Int) -> Int? { if case .heading(let l) = lines[i].style.block, !lines[i].style.isTitle { return l }; return nil }
        let names: Set<String> = ["notecards", "notecard", "cards", "notes", "노트카드", "카드", "큐카드", "cue cards"]
        if let start = lines.indices.first(where: { level($0) == 2 && names.contains(text($0).lowercased()) }) {
            let end = lines.indices.first(where: { $0 > start && level($0) == 2 }) ?? lines.count
            var cards: [Card] = []
            for i in (start + 1)..<end {
                if level(i) != nil { cards.append(Card(label: text(i), lines: [])); continue }
                if case .blank = lines[i].style.block { continue }
                if cards.isEmpty { cards.append(Card(label: "", lines: [])) }
                cards[cards.count - 1].lines.append(String(decoding: units[(lines[i].start + lines[i].style.contentStart)..<lines[i].end], as: UTF16.self))
            }
            return (1..<start, cards)
        }
        var cards: [Card] = []
        for i in lines.indices where level(i) == 2 {
            let end = lines.indices.first(where: { $0 > i && level($0) != nil && level($0)! <= 2 }) ?? lines.count
            var items: [String] = [], firsts: [String] = []
            for k in (i + 1)..<end {
                switch lines[k].style.block {
                case .bullet, .ordered, .task:
                    items.append(String(decoding: units[(lines[k].start + lines[k].style.contentStart)..<lines[k].end], as: UTF16.self))
                case .paragraph:
                    let t = text(k)
                    let first = t.range(of: #"^.+?[.!?。](\s|$)"#, options: .regularExpression).map { String(t[$0]) } ?? t
                    firsts.append(first.trimmingCharacters(in: .whitespaces))
                default: break
                }
            }
            cards.append(Card(label: text(i), lines: items.isEmpty ? Array(firsts.prefix(3)) : items))
        }
        return (1..<lines.count, cards)
    }

    // MARK: - Body

    /// `[^id]: text` lines: the footnote definitions, by id.
    static func footnotes(_ doc: MarkdownDocument, _ units: [UInt16]) -> [String: String] {
        var result: [String: String] = [:]
        for line in doc.lines {
            let s = String(decoding: units[line.start..<line.end], as: UTF16.self)
            if let m = s.range(of: #"^\[\^([^\]\s]+)\]:\s*"#, options: .regularExpression) {
                let id = String(s[m].dropFirst(2).prefix { $0 != "]" })
                result[id] = String(s[m.upperBound...])
            }
        }
        return result
    }

    static func body(_ doc: MarkdownDocument, _ units: [UInt16], _ o: Options, footnotes: [String: String], lines range: Range<Int>? = nil) -> String {
        var out = ""
        let tables = Dictionary(doc.tableBlocks(in: units).map { ($0.lines.lowerBound, $0) }, uniquingKeysWith: { a, _ in a })
        let lines = doc.lines
        var n = range?.lowerBound ?? 1      // line 0 is the title
        let endLine = range?.upperBound ?? lines.count
        var inCode = false
        var abstract: String? = nil
        var mathLines: [String]? = nil
        func lineText(_ i: Int) -> String { String(decoding: units[lines[i].start..<lines[i].end], as: UTF16.self) }
        func inl(_ i: Int) -> String {
            inline(Array(units[lines[i].start..<lines[i].end]), lines[i].style, o, footnotes: footnotes)
        }

        while n < endLine {
            let line = lines[n]
            let raw = lineText(n)
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            // Display math: `$$` … `$$` on their own lines (or `$$x$$` on one).
            if mathLines != nil {
                if trimmed == "$$" {
                    out += "$ " + MathConvert.typst(mathLines!.joined(separator: " ")) + " $\n\n"
                    mathLines = nil
                } else {
                    mathLines!.append(raw)
                }
                n += 1; continue
            }
            if !inCode, trimmed == "$$" { mathLines = []; n += 1; continue }
            if !inCode, trimmed.count > 4, trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$") {
                out += "$ " + MathConvert.typst(String(trimmed.dropFirst(2).dropLast(2))) + " $\n\n"
                n += 1; continue
            }
            if let block = tables[n] {
                out += table(block.table, o, footnotes) + "\n\n"
                n = block.lines.upperBound; continue
            }
            switch line.style.block {
            case .codeFence:
                if !inCode {
                    let info = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "`~ "))
                    let lang = info.split(separator: " ").first.map(String.init) ?? ""
                    out += "```\(lang)\n"
                    inCode = true
                } else {
                    out += "```\n\n"
                    inCode = false
                }
                n += 1
            case .code:
                // Raw blocks only end at a matching fence, so content stays verbatim.
                out += raw.replacingOccurrences(of: "```", with: "`\u{200B}``") + "\n"
                n += 1
            case .blank:
                n += 1
            case .heading(let level):
                let l = max(1, level - 1)       // `#` is the title; `##` is a top section
                out += String(repeating: "=", count: l) + " " + inl(n) + "\n\n"
                n += 1
            case .quote:
                // Consecutive `>` lines are one quote; `> [!kind] Title` starts a callout.
                var parts: [String] = []
                var kind: String? = nil
                var calloutTitle = ""
                var k = n
                while k < lines.count, case .quote = lines[k].style.block {
                    let content = String(decoding: units[(lines[k].start + lines[k].style.contentStart)..<lines[k].end], as: UTF16.self)
                    if k == n, let m = content.range(of: #"^\[!([A-Za-z]+)\][+-]?\s*"#, options: .regularExpression) {
                        kind = String(content[m].dropFirst(2).prefix { $0 != "]" }).lowercased()
                        let rest = Array(String(content[m.upperBound...]).utf16)
                        calloutTitle = inline(rest, LineParser.inline(rest), o, footnotes: footnotes)
                    } else {
                        parts.append(inl(k))
                    }
                    k += 1
                }
                let inner = parts.joined(separator: "\n\n")
                if let kind, o.template == .report, abstract == nil, kind == "abstract" || kind == "summary" {
                    // AMS: the abstract sits right under the title, wherever it is in the page.
                    abstract = "#bit-callout(\(quoted(kind)), title: [\(calloutTitle)])[\(inner)]\n\n"
                } else if let kind {
                    out += "#bit-callout(\(quoted(kind)), title: [\(calloutTitle)])[\(inner)]\n\n"
                } else {
                    out += "#bit-quote[\(inner)]\n\n"
                }
                n = k
            case .bullet(let indent):
                out += String(repeating: "  ", count: indent / 2) + "- " + inl(n) + "\n"
                if n + 1 >= lines.count || !isListLine(lines[n + 1].style.block) { out += "\n" }
                n += 1
            case .ordered(let indent, let number):
                out += String(repeating: "  ", count: indent / 2) + "\(number). " + inl(n) + "\n"
                if n + 1 >= lines.count || !isListLine(lines[n + 1].style.block) { out += "\n" }
                n += 1
            case .task(let indent, let checked):
                out += "#bit-task(\(checked), \(indent / 2))[" + inl(n) + "]\n"
                if n + 1 >= lines.count || !isListLine(lines[n + 1].style.block) { out += "\n" }
                n += 1
            case .mathFence, .math, .mathLine:
                n += 1      // handled above, before the switch
            case .image:
                // One image, or consecutive ones as a gallery; a PDF prints as its name.
                var images: [String] = []
                var k = n
                while k < lines.count, case .image = lines[k].style.block {
                    if let img = image(lineText(k).trimmingCharacters(in: .whitespaces), o) { images.append(img) }
                    k += 1
                }
                if images.count == 1 { out += "#bit-image(\(images[0]))\n\n" }
                else if !images.isEmpty { out += "#bit-gallery(\(images.map { "(\($0))" }.joined(separator: ", ")))\n\n" }
                n = k
            case .tableRow, .tableDelimiter, .tableAttributes:
                // Pipes that don't make a table (no delimiter row): plain text.
                out += escape(raw) + "\n\n"
                n += 1
            case .paragraph:
                if raw.range(of: #"^\[\^[^\]\s]+\]:"#, options: .regularExpression) != nil { n += 1; continue }   // a footnote definition
                if trimmed.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil {
                    out += "#bit-rule()\n\n"; n += 1; continue
                }
                // Consecutive image lines are a gallery.
                if let first = image(trimmed, o) {
                    var images = [first]
                    var k = n + 1
                    while k < lines.count, let img = image(lineText(k).trimmingCharacters(in: .whitespaces), o) { images.append(img); k += 1 }
                    out += images.count == 1 ? "#bit-image(\(images[0]))\n\n" : "#bit-gallery(\(images.map { "(\($0))" }.joined(separator: ", ")))\n\n"
                    n = k; continue
                }
                if o.template == .letter, trimmed.hasPrefix("— ") || trimmed.hasPrefix("– ") || trimmed.hasPrefix("-- ") {
                    out += "#bit-signature[\(inl(n))]\n\n"; n += 1; continue
                }
                out += inl(n) + "\n\n"
                n += 1
            }
        }
        if inCode { out += "```\n" }
        if let mathLines { out += "$ " + MathConvert.typst(mathLines.joined(separator: " ")) + " $\n" }
        return (abstract ?? "") + out
    }

    static func isListLine(_ b: BlockKind) -> Bool {
        switch b { case .bullet, .ordered, .task: true; default: false }
    }

    /// `![alt](path)` alone on a line → the arguments of `bit-image`.
    static func image(_ line: String, _ o: Options) -> String? {
        guard line.hasPrefix("!["), let close = line.range(of: "]("), line.hasSuffix(")") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound])
        let src = String(line[close.upperBound..<line.index(before: line.endIndex)])
        guard let path = o.imagePath(src) else { return "none, alt: \(quoted(alt))" }
        return "\(quoted(path)), alt: \(quoted(alt))"
    }

    // MARK: - Tables

    static func table(_ t: PipeTable, _ o: Options = Options(), _ footnotes: [String: String] = [:]) -> String {
        let n = t.columnCount
        let columns = t.widths.isEmpty ? "auto" : "(" + t.widths.map { "\($0)fr" }.joined(separator: ", ") + ",)"
        let align = "(" + t.align.map { a -> String in
            switch a { case .center: "center"; case .right: "right"; default: "left" }
        }.joined(separator: ", ") + ",)"
        func cell(_ s: String) -> String {
            let units = Array(s.utf16)
            return "[" + inline(units, LineParser.inline(units), o, footnotes: footnotes) + "]"
        }
        let header = t.header.map(cell).joined(separator: ", ")
        let rows = t.displayOrder().map { t.rows[$0].map(cell).joined(separator: ", ") }.joined(separator: ",\n  ")
        return "#bit-table(columns: \(columns), count: \(n), align: \(align),\n  header: (\(header),),\n  \(rows.isEmpty ? "" : rows + ",")\n)"
    }

    // MARK: - Inline

    static func inline(_ line: [UInt16], _ style: LineStyle, _ o: Options = Options(), footnotes: [String: String] = [:]) -> String {
        var hidden = [Bool](repeating: false, count: line.count)
        for i in 0..<min(style.contentStart, line.count) { hidden[i] = true }
        for m in style.markers {
            for i in m.range where i < line.count { hidden[i] = true }
        }
        var out = ""
        var i = 0
        var runIndex = 0
        let runs = style.runs
        while i < line.count {
            if hidden[i] { i += 1; continue }
            while runIndex < runs.count, runs[runIndex].range.upperBound <= i { runIndex += 1 }
            if runIndex < runs.count, runs[runIndex].range.contains(i) {
                let run = runs[runIndex]
                let visible = run.range.filter { $0 >= i && !hidden[$0] }.map { line[$0] }
                out += wrap(String(decoding: visible, as: UTF16.self), run, footnotes: footnotes)
                i = run.range.upperBound
            } else {
                var j = i
                while j < line.count, !hidden[j], !(runIndex < runs.count && runs[runIndex].range.contains(j)) { j += 1 }
                out += plain(String(decoding: line[i..<j], as: UTF16.self), footnotes: footnotes)
                i = j
            }
        }
        return out
    }

    static func wrap(_ text: String, _ run: StyleRun, footnotes: [String: String]) -> String {
        let style = run.style
        if style.contains(.code) { return "#raw(\(quoted(text)))" }
        if style.contains(.math) { return "$" + MathConvert.typst(run.payload ?? text) + "$" }
        if style.contains(.date) { return "#bit-date(\(quoted(run.payload ?? text)))" }
        if style.contains(.tag) { return "#bit-tag[\(escape(text))]" }
        var s = plain(text, footnotes: footnotes)
        if style.contains(.emphasis) { s = "#emph[\(s)]" }
        if style.contains(.strong) { s = "#strong[\(s)]" }
        if style.contains(.link) { s = "#bit-link[\(s)]" }
        return s
    }

    /// Plain text with the syntax the editor doesn't parse yet: inline math
    /// `$…$`, `[text](url)` and bare URLs, `==highlight==`, `[^footnote]`.
    static func plain(_ s: String, footnotes: [String: String]) -> String {
        guard s.contains(where: { "$[h=".contains($0) }) else { return escape(s) }
        let pattern = #"\$([^$\s][^$]*?)\$|\[([^\]]+)\]\((https?://[^\s)]+)\)|(https?://[^\s<>()]+[^\s<>().,;:!?'"])|==([^=]+)==|\[\^([^\]\s]+)\]"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return escape(s) }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += escape(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            func g(_ k: Int) -> String? { m.range(at: k).location == NSNotFound ? nil : ns.substring(with: m.range(at: k)) }
            if let math = g(1) {
                out += "$" + MathConvert.typst(math) + "$"
            } else if let label = g(2), let url = g(3) {
                out += "#link(\(quoted(url)))[\(escape(label))]"
            } else if let url = g(4) {
                out += "#link(\(quoted(url)))[\(escape(url))]"
            } else if let mark = g(5) {
                out += "#bit-highlight[\(escape(mark))]"
            } else if let id = g(6) {
                if let note = footnotes[id] {
                    let units = Array(note.utf16)
                    out += "#footnote[\(inline(units, LineParser.inline(units), footnotes: [:]))]"
                } else {
                    out += escape(ns.substring(with: m.range))
                }
            }
            last = m.range.location + m.range.length
        }
        out += escape(ns.substring(from: last))
        return out
    }

    /// Escapes Typst markup characters so text is always literal.
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "\\", "#", "*", "_", "`", "$", "<", ">", "@", "[", "]", "=", "-", "+", "/", "~":
                out.append("\\")
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        return out
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// "29 November 2026" / "2026년 11월 29일".
    static func formatDate(_ iso: String, korean: Bool) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: iso) else { return iso }
        f.locale = Locale(identifier: korean ? "ko_KR" : "en_GB")
        f.setLocalizedDateFormatFromTemplate(korean ? "yMMMMd" : "d MMMM y")
        return f.string(from: d)
    }
}
