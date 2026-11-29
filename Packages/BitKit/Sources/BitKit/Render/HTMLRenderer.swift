import Foundation

/// Renders a page to one self-contained HTML document for share links
/// (M4, D12; PLAN §5: rendered on the device, the Worker only stores it).
///
/// It walks the same `MarkdownDocument` as the editor and `TypstRenderer`, so
/// a shared page has the structure of its print: the title, then each line
/// as its own paragraph (M0-1), headings, lists, tasks, quotes and callouts,
/// code, booktabs tables, galleries, footnotes, highlights. Math comes as SVG
/// from the embedded Typst (`Options.math`), images through `Options.image`
/// (the share's own copies). Every piece of text is escaped; links are only
/// http(s) and mailto. No scripts, no external requests.
public enum HTMLRenderer {

    public struct Options: Sendable {
        /// `sf` → the system sans (Pretendard-like), `ny` → New York / Nanum Myeongjo.
        public var serif: Bool
        public var lang: String?
        /// The page's properties grid (Q-E), already in order.
        public var properties: [(name: String, value: PropValue)]
        /// LaTeX → an `<svg>` (display or inline), or nil to show the source.
        public var math: @Sendable (_ latex: String, _ display: Bool) -> String?
        /// `blob:<sha>` (or a path) → the URL the share serves it at, or nil.
        public var image: @Sendable (_ source: String) -> String?
        /// A `bit-view` block's collection: its schema and rows, or nil.
        public var collection: @Sendable (_ id: String) -> CollectionSnapshot?
        /// Shown at the foot of the page (e.g. "Updated 2026-11-29").
        public var footer: String?
        /// A linked page's public URL when it is shared too (links between shares navigate).
        public var pageURL: @Sendable (_ pageId: String) -> String? = { _ in nil }
        /// An absolute image URL for link previews (the page's first image), or nil.
        public var ogImage: String? = nil
        /// The share's own address, for `og:url` (link previews group by it).
        public var url: String? = nil

        public init(serif: Bool = false, lang: String? = nil, properties: [(name: String, value: PropValue)] = [],
                    math: @escaping @Sendable (String, Bool) -> String? = { _, _ in nil },
                    image: @escaping @Sendable (String) -> String? = { _ in nil },
                    collection: @escaping @Sendable (String) -> CollectionSnapshot? = { _ in nil },
                    footer: String? = nil) {
            self.serif = serif
            self.lang = lang
            self.properties = properties
            self.math = math
            self.image = image
            self.collection = collection
            self.footer = footer
        }
    }

    /// The page as HTML, plus every `blob:` source it shows (to copy into the share).
    public static func render(_ markdown: String, options o: Options = Options()) -> (html: String, blobs: [String]) {
        let text = PageText.nfc(markdown)
        let units = Array(text.utf16)
        let doc = MarkdownDocument(text: units)
        let korean = PageText.stats(text).isMostlyKorean
        var ctx = Context(options: o, footnoteDefs: TypstRenderer.footnotes(doc, units))
        ctx.korean = o.lang.map { $0 == "ko" } ?? korean
        let titleLine = doc.lines.first
        let title = titleLine.map { PageText.plain(Array(units[$0.start..<$0.end]), $0.style).trimmingCharacters(in: .whitespaces) } ?? ""
        var body = ""
        body += "<h1 class=\"title\">\(titleLine.map { ctx.inline(Array(units[$0.start..<$0.end]), $0.style) } ?? "")</h1>\n"
        if !o.properties.isEmpty {
            body += "<dl class=\"props\">\n"
            for (name, value) in o.properties {
                body += "<div><dt>\(esc(name))</dt><dd>\(propHTML(value))</dd></div>\n"
            }
            body += "</dl>\n"
        }
        body += ctx.blocks(doc, units)
        if !ctx.notes.isEmpty {
            body += "<section class=\"footnotes\"><hr><ol>\n"
            for (i, note) in ctx.notes.enumerated() {
                body += "<li id=\"fn-\(i + 1)\">\(note) <a href=\"#ref-\(i + 1)\" class=\"back\">↩</a></li>\n"
            }
            body += "</ol></section>\n"
        }
        if let footer = o.footer { body += "<footer>\(esc(footer))</footer>\n" }
        let lang = o.lang ?? (korean ? "ko" : "en")
        // Link previews (Messages, KakaoTalk): the start of the text. The image and a
        // favicon come with bit's branding (PLAN §21).
        let description = String(PageText.preview(text, maxLength: 180))
        let html = """
            <!doctype html>
            <html lang="\(lang)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="robots" content="noindex, nofollow">
            <meta name="color-scheme" content="light dark">
            <meta name="generator" content="bit">
            <title>\(esc(title.isEmpty ? "Untitled" : title))</title>
            <meta property="og:type" content="article">
            <meta property="og:title" content="\(esc(title.isEmpty ? "Untitled" : title))">
            <meta name="description" content="\(esc(description))">
            <meta property="og:description" content="\(esc(description))">
            <meta property="og:site_name" content="bit">
            <meta property="og:locale" content="\(lang == "ko" ? "ko_KR" : "en_US")">
            <meta name="theme-color" content="#ffffff" media="(prefers-color-scheme: light)">
            <meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">
            <meta name="twitter:card" content="\(o.ogImage == nil ? "summary" : "summary_large_image")">\(o.url.map { "\n<meta property=\"og:url\" content=\"\(esc($0))\">" } ?? "")\(o.ogImage.map { "\n<meta property=\"og:image\" content=\"\(esc($0))\">" } ?? "")
            <style>\(css)</style>
            </head>
            <body class="\(o.serif ? "serif" : "sans")">
            <article>
            \(body)</article>
            </body>
            </html>

            """
        return (html, ctx.blobs)
    }

    // MARK: - Walk

    struct Context {
        let options: Options
        let footnoteDefs: [String: String]
        var notes: [String] = []
        var noteIndex: [String: Int] = [:]
        var blobs: [String] = []
        var korean = false

        init(options: Options, footnoteDefs: [String: String]) {
            self.options = options
            self.footnoteDefs = footnoteDefs
        }

        mutating func blocks(_ doc: MarkdownDocument, _ units: [UInt16]) -> String {
            var out = ""
            let tables = Dictionary(doc.tableBlocks(in: units).map { ($0.lines.lowerBound, $0) }, uniquingKeysWith: { a, _ in a })
            let lines = doc.lines
            var n = 1
            var codeLines: [String]? = nil
            var codeLang = ""
            var mathLines: [String]? = nil
            var list: [String] = []          // open list tags, innermost last
            func text(_ i: Int) -> String { String(decoding: units[lines[i].start..<lines[i].end], as: UTF16.self) }
            func content(_ i: Int) -> (units: [UInt16], style: LineStyle) {
                (Array(units[lines[i].start..<lines[i].end]), lines[i].style)
            }
            // Items stay open, so a nested list sits inside its parent item (valid HTML).
            func closeLists(_ out: inout String, to depth: Int = 0) {
                while list.count > depth { out += "</li>\n</\(list.removeLast())>\n" }
            }

            while n < lines.count {
                let line = lines[n]
                let raw = text(n)
                let trimmed = raw.trimmingCharacters(in: .whitespaces)
                if var code = codeLines {
                    if case .codeFence = line.style.block {
                        if codeLang.hasPrefix("bit-view") {
                            out += collectionView(codeLang)
                        } else {
                            out += "<pre><code\(codeLang.isEmpty ? "" : " class=\"language-\(esc(codeLang))\"")>\(esc(code.joined(separator: "\n")))</code></pre>\n"
                        }
                        codeLines = nil
                    } else {
                        code.append(raw)
                        codeLines = code
                    }
                    n += 1; continue
                }
                if var math = mathLines {
                    if trimmed == "$$" {
                        out += displayMath(math.joined(separator: " "))
                        mathLines = nil
                    } else { math.append(raw); mathLines = math }
                    n += 1; continue
                }
                let isList: Bool = { switch line.style.block { case .bullet, .ordered, .task: true; default: false } }()
                if !isList { closeLists(&out) }
                if trimmed == "$$" { mathLines = []; n += 1; continue }
                if trimmed.count > 4, trimmed.hasPrefix("$$"), trimmed.hasSuffix("$$") {
                    out += displayMath(String(trimmed.dropFirst(2).dropLast(2))); n += 1; continue
                }
                if let block = tables[n] {
                    out += table(block.table)
                    n = block.lines.upperBound; continue
                }
                switch line.style.block {
                case .codeFence:
                    codeLang = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "`~ "))
                    codeLines = []
                    n += 1
                case .code, .math, .mathFence, .mathLine, .blank:
                    n += 1
                case .heading(let level):
                    let h = min(6, max(2, level))
                    let (u, s) = content(n)
                    out += "<h\(h)>\(inline(u, s))</h\(h)>\n"
                    n += 1
                case .quote:
                    var parts: [String] = []
                    var kind: String?
                    var calloutTitle = ""
                    var k = n
                    while k < lines.count, case .quote = lines[k].style.block {
                        let c = String(decoding: units[(lines[k].start + lines[k].style.contentStart)..<lines[k].end], as: UTF16.self)
                        if k == n, let m = c.range(of: #"^\[!([A-Za-z]+)\][+-]?\s*"#, options: .regularExpression) {
                            kind = String(c[m].dropFirst(2).prefix { $0 != "]" }).lowercased()
                            let rest = Array(String(c[m.upperBound...]).utf16)
                            calloutTitle = inline(rest, LineParser.inline(rest))
                        } else {
                            let (u, s) = content(k)
                            parts.append("<p>\(inline(u, s))</p>")
                        }
                        k += 1
                    }
                    if let kind {
                        let label = calloutTitle.isEmpty ? esc(calloutLabel(kind, korean: korean)) : calloutTitle
                        out += "<aside class=\"callout \(esc(kind))\"><p class=\"callout-title\">\(label)</p>\(parts.joined())</aside>\n"
                    } else {
                        out += "<blockquote>\(parts.joined())</blockquote>\n"
                    }
                    n = k
                case .bullet(let indent), .ordered(let indent, _), .task(let indent, _):
                    let depth = indent / 2 + 1
                    let tag: String = { if case .ordered = line.style.block { return "ol" }; return "ul" }()
                    if list.count > depth { closeLists(&out, to: depth) }
                    if list.count == depth, list.last != tag { closeLists(&out, to: depth - 1) }
                    if list.count == depth { out += "</li>\n" }      // the previous item at this depth
                    while list.count < depth {
                        var open = "<\(tag)"
                        if case .ordered(_, let number) = line.style.block, number != 1, list.count == depth - 1 { open += " start=\"\(number)\"" }
                        if case .task = line.style.block { open += " class=\"tasks\"" }
                        out += open + ">\n"
                        list.append(tag)
                    }
                    let (u, s) = content(n)
                    if case .task(_, let checked) = line.style.block {
                        out += "<li class=\"task\(checked ? " done" : "")\"><span class=\"box\" aria-hidden=\"true\">\(checked ? "✓" : "")</span><span>\(inline(u, s))</span>"
                    } else {
                        out += "<li>\(inline(u, s))"
                    }
                    n += 1
                case .image:
                    var items: [String] = []
                    var k = n
                    while k < lines.count, case .image = lines[k].style.block {
                        if let item = attachment(text(k).trimmingCharacters(in: .whitespaces)) { items.append(item) }
                        k += 1
                    }
                    if items.count == 1 { out += "<figure>\(items[0])</figure>\n" }
                    else if !items.isEmpty { out += "<div class=\"gallery\">\(items.map { "<figure>\($0)</figure>" }.joined())</div>\n" }
                    n = k
                case .tableRow, .tableDelimiter, .tableAttributes:
                    out += "<p>\(esc(raw))</p>\n"
                    n += 1
                case .paragraph:
                    if raw.range(of: #"^\[\^[^\]\s]+\]:"#, options: .regularExpression) != nil { n += 1; continue }
                    if trimmed.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { out += "<hr>\n"; n += 1; continue }
                    let (u, s) = content(n)
                    out += "<p>\(inline(u, s))</p>\n"
                    n += 1
                }
            }
            closeLists(&out)
            if let code = codeLines { out += "<pre><code>\(esc(code.joined(separator: "\n")))</code></pre>\n" }
            if let math = mathLines { out += displayMath(math.joined(separator: " ")) }
            return out
        }

        func displayMath(_ latex: String) -> String {
            if let svg = options.math(latex, true) { return "<div class=\"math display\" role=\"math\" aria-label=\"\(esc(latex))\">\(svg)</div>\n" }
            return "<pre class=\"math display\"><code>\(esc(latex))</code></pre>\n"
        }

        /// `![name](src)` → an image, or a file name for PDFs and other files.
        mutating func attachment(_ line: String) -> String? {
            guard line.hasPrefix("!["), let close = line.range(of: "]("), line.hasSuffix(")") else { return nil }
            let alt = String(line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound])
            let src = String(line[close.upperBound..<line.index(before: line.endIndex)])
            let ext = (alt as NSString).pathExtension.lowercased()
            let isFile = ["pdf", "zip", "doc", "docx", "xls", "xlsx", "key", "pages", "numbers", "txt", "csv"].contains(ext)
            if !isFile, let url = options.image(src) {
                if src.hasPrefix("blob:") { blobs.append(String(src.dropFirst(5))) }
                return "<img src=\"\(esc(url))\" alt=\"\(esc(alt))\" loading=\"lazy\">"
            }
            return "<span class=\"file\">\(esc(alt.isEmpty ? "File" : alt))</span>"
        }

        mutating func table(_ t: PipeTable) -> String {
            func align(_ c: Int) -> String {
                switch t.align[c] {
                case .center: " class=\"c\""
                case .right: " class=\"r\""
                default: ""
                }
            }
            var out = "<div class=\"table\"><table>\n<thead><tr>"
            for (c, h) in t.header.enumerated() {
                let u = Array(h.utf16)
                out += "<th\(align(c))>\(inline(u, LineParser.inline(u)))</th>"
            }
            out += "</tr></thead>\n<tbody>\n"
            for r in t.displayOrder() {
                out += "<tr>"
                for (c, cell) in t.rows[r].enumerated() {
                    let u = Array(cell.utf16)
                    out += "<td\(align(c))>\(inline(u, LineParser.inline(u)))</td>"
                }
                out += "</tr>\n"
            }
            return out + "</tbody></table></div>\n"
        }

        /// A `bit-view collection=p:<id> view=<kind>` block: the collection's
        /// rows as a table (or a list / cards), read-only.
        mutating func collectionView(_ info: String) -> String {
            var id: String?, kind = "table"
            for part in info.split(separator: " ") {
                let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                if kv[0] == "collection" { id = kv[1].hasPrefix("p:") ? String(kv[1].dropFirst(2)) : kv[1] }
                if kv[0] == "view" { kind = kv[1] }
            }
            guard let id, let snap = options.collection(id) else { return "" }
            let view = snap.views.first { $0.id == kind || $0.kind.rawValue == kind } ?? CollectionView(kind: .table)
            var images: [String] = []
            let html = HTMLRenderer.collectionHTML(snap, view: view) { src in
                guard let url = options.image(src) else { return nil }
                if src.hasPrefix("blob:") { images.append(String(src.dropFirst(5))) }
                return url
            }
            blobs += images
            return html
        }

        // MARK: Inline

        mutating func inline(_ line: [UInt16], _ style: LineStyle) -> String {
            var hidden = [Bool](repeating: false, count: line.count)
            for i in 0..<min(style.contentStart, line.count) { hidden[i] = true }
            for m in style.markers { for i in m.range where i < line.count { hidden[i] = true } }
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
                    out += wrap(String(decoding: visible, as: UTF16.self), run)
                    i = run.range.upperBound
                } else {
                    var j = i
                    while j < line.count, !hidden[j], !(runIndex < runs.count && runs[runIndex].range.contains(j)) { j += 1 }
                    out += plain(String(decoding: line[i..<j], as: UTF16.self))
                    i = j
                }
            }
            return out
        }

        mutating func wrap(_ text: String, _ run: StyleRun) -> String {
            let style = run.style
            if style.contains(.code) { return "<code>\(esc(text))</code>" }
            if style.contains(.math) { return inlineMath(run.payload ?? text) }
            if style.contains(.date) { return "<time datetime=\"\(esc(run.payload ?? text))\">\(esc(run.payload ?? text))</time>" }
            if style.contains(.tag) { return "<span class=\"tag\">\(esc(text))</span>" }
            var s = plain(text)
            if style.contains(.emphasis) { s = "<em>\(s)</em>" }
            if style.contains(.strong) { s = "<strong>\(s)</strong>" }
            // Page links: a real link when that page is shared too; otherwise a quiet span.
            if style.contains(.link) {
                if let id = run.payload.flatMap({ $0.hasPrefix("p:") ? String($0.dropFirst(2)) : nil }), let url = options.pageURL(id) {
                    s = "<a class=\"pagelink\" href=\"\(esc(url))\">\(s)</a>"
                } else {
                    s = "<span class=\"pagelink\">\(s)</span>"
                }
            }
            return s
        }

        func inlineMath(_ latex: String) -> String {
            if let svg = options.math(latex, false) { return "<span class=\"math\" role=\"math\" aria-label=\"\(esc(latex))\">\(svg)</span>" }
            return "<code class=\"math\">\(esc(latex))</code>"
        }

        /// Text with `$math$`, `[text](url)`, bare URLs, `==highlight==`, `[^note]`.
        mutating func plain(_ s: String) -> String {
            guard s.contains(where: { "$[h=".contains($0) }) else { return esc(s) }
            let pattern = #"\$([^$\s][^$]*?)\$|\[([^\]]+)\]\(((?:https?://|mailto:)[^\s)]+)\)|(https?://[^\s<>()]+[^\s<>().,;:!?'"])|==([^=]+)==|\[\^([^\]\s]+)\]"#
            guard let re = try? NSRegularExpression(pattern: pattern) else { return esc(s) }
            let ns = s as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += esc(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
                func g(_ k: Int) -> String? { m.range(at: k).location == NSNotFound ? nil : ns.substring(with: m.range(at: k)) }
                if let math = g(1) {
                    out += inlineMath(math)
                } else if let label = g(2), let url = g(3) {
                    out += "<a href=\"\(esc(url))\" rel=\"noopener noreferrer nofollow\">\(esc(label))</a>"
                } else if let url = g(4) {
                    out += "<a href=\"\(esc(url))\" rel=\"noopener noreferrer nofollow\">\(esc(url))</a>"
                } else if let mark = g(5) {
                    out += "<mark>\(esc(mark))</mark>"
                } else if let id = g(6), let def = footnoteDefs[id] {
                    let number: Int
                    if let k = noteIndex[id] { number = k } else {
                        let u = Array(def.utf16)
                        var nested = Context(options: options, footnoteDefs: [:])
                        notes.append(nested.inline(u, LineParser.inline(u)))
                        blobs += nested.blobs
                        number = notes.count
                        noteIndex[id] = number
                    }
                    out += "<sup class=\"fnref\" id=\"ref-\(number)\"><a href=\"#fn-\(number)\">\(number)</a></sup>"
                } else {
                    out += esc(ns.substring(with: m.range))
                }
                last = m.range.location + m.range.length
            }
            out += esc(ns.substring(from: last))
            return out
        }
    }

    // MARK: - Pieces

    /// A collection's rows under a view (sort and filter applied), read-only.
    public static func collectionHTML(_ snap: CollectionSnapshot, view: CollectionView, image: (String) -> String? = { _ in nil }) -> String {
        let rows = CollectionQuery.apply(view, schema: snap.schema, rows: snap.rows)
        let columns = view.visible.map { keys in keys.compactMap { k in snap.schema.first { $0.key == k } } } ?? snap.schema
        var out = "<div class=\"collection cv-\(view.kind.rawValue)\"><p class=\"collection-title\">\(esc(snap.page.title))</p>"
        switch view.kind {
        case .table:
            out += "<div class=\"table\"><table><thead><tr><th>Name</th>"
            for c in columns { out += "<th\(c.type == .number ? " class=\"r\"" : "")>\(esc(c.name))</th>" }
            out += "</tr></thead><tbody>\n"
            for r in rows {
                out += "<tr><td>\(esc(r.displayTitle))</td>"
                for c in columns { out += "<td\(c.type == .number ? " class=\"r\"" : "")>\(r.value(c).map(propHTML) ?? "")</td>" }
                out += "</tr>\n"
            }
            out += "</tbody></table></div>"
        case .list, .gallery:
            out += "<ul class=\"rows\">"
            for r in rows {
                let meta = columns.prefix(2).compactMap { c in r.value(c).flatMap { $0.isEmpty ? nil : propHTML($0) } }.joined(separator: ", ")
                out += "<li>"
                if view.kind == .gallery {
                    if let src = r.firstImage, let url = image(src) { out += "<img src=\"\(esc(url))\" alt=\"\" loading=\"lazy\">" }
                    else if !r.preview.isEmpty { out += "<p class=\"preview\">\(esc(r.preview))</p>" }
                }
                out += "<span class=\"row-title\">\(esc(r.displayTitle))</span>\(meta.isEmpty ? "" : " <span class=\"meta\">\(meta)</span>")"
                out += "</li>"
            }
            out += "</ul>"
        case .calendar:
            // A calendar reads as a dated list on a page: by day, earliest first.
            let byDay = CollectionQuery.byDay(view, schema: snap.schema, rows: snap.rows)
            out += "<ul class=\"rows\">"
            for day in byDay.keys.sorted() {
                for r in byDay[day]! {
                    out += "<li><time>\(esc(day))</time> <span class=\"row-title\">\(esc(r.displayTitle))</span></li>"
                }
            }
            out += "</ul>"
        }
        return out + "</div>\n"
    }

    static func propHTML(_ v: PropValue) -> String {
        switch v.type {
        case .checkbox: return v.bool ? "<span class=\"check on\">✓</span>" : "<span class=\"check\"></span>"
        case .multiSelect, .select: return v.strings.map { "<span class=\"pill\">\(esc($0))</span>" }.joined(separator: " ")
        case .url:
            let s = v.display
            if s.hasPrefix("https://") || s.hasPrefix("http://") { return "<a href=\"\(esc(s))\" rel=\"noopener noreferrer nofollow\">\(esc(s))</a>" }
            return esc(s)
        case .date: return "<time>\(esc(v.display))</time>"
        default: return esc(v.formatted)
        }
    }

    static func calloutLabel(_ kind: String, korean: Bool) -> String {
        let en = ["note": "Note", "tip": "Tip", "warning": "Warning", "important": "Important", "caution": "Caution",
                  "abstract": "Abstract", "summary": "Summary", "info": "Info", "question": "Question", "quote": "Quote"]
        let ko = ["note": "참고", "tip": "팁", "warning": "주의", "important": "중요", "caution": "경고",
                  "abstract": "요약", "summary": "요약", "info": "정보", "question": "질문", "quote": "인용"]
        return (korean ? ko[kind] : en[kind]) ?? kind.capitalized
    }

    /// Escapes text for HTML content and attribute values.
    public static func esc(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }

    /// The print templates' structure as CSS: a quiet column, the title as
    /// the only large type, booktabs tables, light and dark.
    static let css = """
        :root{--text:#1d1d1f;--secondary:#6e6e73;--tertiary:#aeaeb2;--rule:#d2d2d7;--fill:#f5f5f7;--accent:#0a66d6;--mark:#fff3a3;--bg:#fff}
        @media (prefers-color-scheme:dark){:root{--text:#f5f5f7;--secondary:#a1a1a6;--tertiary:#636366;--rule:#3a3a3c;--fill:#1c1c1e;--accent:#4c9bff;--mark:#5c4b00;--bg:#000}}
        *{box-sizing:border-box}
        html{-webkit-text-size-adjust:100%;text-size-adjust:100%}
        body{margin:0;background:var(--bg);color:var(--text);font:17px/1.6 -apple-system,BlinkMacSystemFont,"Apple SD Gothic Neo","Pretendard","Noto Sans KR","Segoe UI",sans-serif;-webkit-font-smoothing:antialiased;word-break:keep-all;overflow-wrap:break-word}
        body.serif{font-family:ui-serif,"New York","Nanum Myeongjo","Noto Serif KR",Georgia,serif;font-size:18px}
        article{max-width:680px;margin:0 auto;padding:56px 20px 80px}
        h1.title{font-size:2.1em;line-height:1.2;margin:0 0 .6em;letter-spacing:-.01em}
        h2{font-size:1.35em;margin:1.6em 0 .4em;line-height:1.3}
        h3{font-size:1.15em;margin:1.4em 0 .3em}
        h4,h5,h6{font-size:1em;margin:1.2em 0 .2em}
        p{margin:0 0 .55em}
        a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}
        .pagelink{text-decoration:underline;text-decoration-color:var(--tertiary);text-underline-offset:2px}
        time,.tag{color:var(--accent)}
        mark{background:var(--mark);color:inherit;border-radius:3px;padding:0 .1em}
        code{font:.88em/1.4 ui-monospace,"SF Mono",Menlo,monospace;background:var(--fill);border-radius:4px;padding:.1em .3em}
        pre{background:var(--fill);border-radius:10px;padding:14px 16px;overflow-x:auto;margin:.8em 0}
        pre code{background:none;padding:0;font-size:.85em}
        blockquote{margin:.8em 0;padding:0 0 0 1em;border-left:3px solid var(--rule);color:var(--secondary)}
        .callout{margin:1em 0;padding:12px 16px;border-radius:10px;background:var(--fill)}
        .callout-title{font-weight:600;margin-bottom:.3em}
        .callout.warning .callout-title,.callout.caution .callout-title{color:#c93400}
        .callout.tip .callout-title{color:#248a3d}
        ul,ol{margin:.2em 0 .7em;padding-left:1.4em}
        li{margin:.15em 0}
        ul.tasks{list-style:none;padding-left:.2em}
        li.task{display:grid;grid-template-columns:auto 1fr;column-gap:.55em;align-items:baseline}li.task>ul,li.task>ol{grid-column:2}
        li.task .box{flex:none;width:1em;height:1em;border:1.5px solid var(--tertiary);border-radius:4px;display:inline-flex;align-items:center;justify-content:center;font-size:.75em;line-height:1;position:relative;top:.12em}
        li.task.done .box{background:var(--accent);border-color:var(--accent);color:#fff}
        li.task.done>span:last-child{color:var(--secondary);text-decoration:line-through;text-decoration-color:var(--tertiary)}
        hr{border:0;border-top:1px solid var(--rule);margin:1.6em 0}
        figure{margin:1em 0}
        figure img{display:block;max-width:100%;max-height:80vh;height:auto;border-radius:8px;margin:0 auto}
        .gallery{display:grid;grid-template-columns:repeat(3,1fr);gap:6px;margin:1em 0}
        .gallery figure{margin:0}.gallery img{width:100%;aspect-ratio:4/3;object-fit:cover;max-height:none}
        @media (max-width:520px){.gallery{grid-template-columns:repeat(2,1fr)}}
        .file{display:inline-block;padding:4px 10px;border-radius:8px;background:var(--fill);font-size:.9em}
        .table{overflow-x:auto;margin:1em 0}
        table{border-collapse:collapse;width:100%;font-size:.92em;font-variant-numeric:tabular-nums lining-nums;border-top:1.5px solid var(--text);border-bottom:1.5px solid var(--text)}
        th{font-weight:600;text-align:left;color:var(--secondary);border-bottom:1px solid var(--secondary);padding:6px 10px}
        td{padding:6px 10px;border-top:1px solid var(--rule);vertical-align:top}
        tr:first-child td{border-top:0}
        .c{text-align:center}.r{text-align:right}
        .math svg{vertical-align:-.25em;overflow:visible}
        .math svg *{fill:currentColor}
        .math.display{text-align:center;margin:1em 0;overflow-x:auto}
        .math.display svg{vertical-align:middle;max-width:100%}
        dl.props{display:grid;grid-template-columns:max-content 1fr;gap:4px 20px;margin:-.2em 0 1.6em;font-size:.92em}
        dl.props div{display:contents}
        dl.props dt{color:var(--secondary)}
        dl.props dd{margin:0}
        .pill{display:inline-block;padding:0 .55em;border-radius:999px;background:var(--fill);font-size:.92em}
        .check{display:inline-block;width:1em;height:1em;border:1.5px solid var(--tertiary);border-radius:4px;vertical-align:-.15em;text-align:center;line-height:.9;font-size:.85em}
        .check.on{background:var(--accent);border-color:var(--accent);color:#fff}
        .collection{margin:1.2em 0}
        .collection-title{font-weight:600;margin-bottom:.2em}
        ul.rows{list-style:none;padding:0}ul.rows li{padding:6px 0;border-top:1px solid var(--rule)}
        .meta{color:var(--secondary);font-size:.9em}.preview{color:var(--secondary);font-size:.9em;margin:.2em 0 0}
        .cv-gallery ul.rows{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:10px}
        .cv-gallery ul.rows li{border:1px solid var(--rule);border-radius:10px;padding:0 12px 10px;overflow:hidden;display:flex;flex-direction:column;justify-content:flex-end;min-height:150px}
        .cv-gallery ul.rows li img{margin:0 -12px 8px;width:calc(100% + 24px);aspect-ratio:4/3;object-fit:cover}
        .cv-gallery ul.rows li .preview{flex:1;margin:10px 0 8px;display:-webkit-box;-webkit-line-clamp:4;-webkit-box-orient:vertical;overflow:hidden}
        .cv-gallery .row-title{font-weight:600;display:block}.cv-gallery .meta{display:block}
        .footnotes{font-size:.88em;color:var(--secondary);margin-top:2.5em}
        .footnotes hr{margin:0 0 1em;width:30%}
        .fnref a{font-size:.75em;margin-left:1px}
        .back{margin-left:.3em}
        footer{margin-top:3em;color:var(--tertiary);font-size:.8em}
        """
}
