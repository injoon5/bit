import Foundation

/// Renders a page to one self-contained HTML document for share links
/// (rendered on the device, the Worker only stores it).
///
/// It walks the editor's parse like `TypstRenderer` does (`RenderPage`), so
/// a shared page has the structure of its print: the title, then each line
/// as its own paragraph, headings, lists, tasks, quotes,
/// code, booktabs tables, galleries, footnotes, highlights. Math comes as SVG
/// from the embedded Typst (`Options.math`), images through `Options.image`
/// (the share's own copies). Every piece of text is escaped; links are only
/// http(s) and mailto. No scripts, no external requests.
public enum HTMLRenderer {

    public struct Options: Sendable {
        /// `sf` → the system sans (Pretendard-like), `ny` → New York / Nanum Myeongjo.
        public var serif: Bool
        /// The page's properties grid, already in order.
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
        /// The page's own id: a heading link to it is an anchor on this page.
        public var pageId: String? = nil
        /// A share's attachment: where it is served, the blob to copy there (a JPEG copy for a
        /// photo browsers can't show), and whether it shows as an image or downloads as a file
        /// (by the blob's type, not its name). Nil: not shown (no copy, a plain name).
        public struct Attachment: Sendable, Equatable {
            public var url: String
            public var sha: String
            public var isImage: Bool
            public init(url: String, sha: String, isImage: Bool) {
                self.url = url
                self.sha = sha
                self.isImage = isImage
            }
        }
        /// When set, decides every `blob:` attachment (share pages); `image` is then only for other sources.
        public var attachment: (@Sendable (_ source: String) -> Attachment?)? = nil

        /// Link the server's brand icons (`/favicon.svg`, `/favicon.ico`, `/apple-touch-icon.png`):
        /// share pages (the server serves them), not exports.
        public var icons = false
        /// Show the server's "Shared with bit" badge (`/badge.svg`, `/badge-dark.svg`) in the
        /// footer, linking to the server's home: share pages only.
        public var badge = false

        public init(serif: Bool = false, properties: [(name: String, value: PropValue)] = [],
                    math: @escaping @Sendable (String, Bool) -> String? = { _, _ in nil },
                    image: @escaping @Sendable (String) -> String? = { _ in nil },
                    collection: @escaping @Sendable (String) -> CollectionSnapshot? = { _ in nil },
                    footer: String? = nil) {
            self.serif = serif
            self.properties = properties
            self.math = math
            self.image = image
            self.collection = collection
            self.footer = footer
        }
    }

    /// The page as HTML, plus every `blob:` source it shows (to copy into the share).
    public static func render(_ markdown: String, options o: Options = Options()) -> (html: String, blobs: [String]) {
        let page = RenderPage(markdown)
        let korean = PageText.stats(page.text).isMostlyKorean
        var ctx = Context(options: o, footnoteDefs: page.footnotes)
        ctx.korean = korean
        let headings = PageHeadings.list(page.doc, page.units)
        ctx.anchors = Dictionary(zip(headings.map(\.line), PageHeadings.slugs(headings)), uniquingKeysWith: { a, _ in a })
        let hasTitle = !page.doc.lines.isEmpty
        let title = hasTitle ? PageText.plain(page.units(of: 0), page.style(of: 0)).trimmingCharacters(in: .whitespaces) : ""
        var body = ""
        body += "<h1 class=\"title\">\(hasTitle ? ctx.inline(page.units(of: 0), page.style(of: 0)) : "")</h1>\n"
        if !o.properties.isEmpty {
            body += "<dl class=\"props\">\n"
            for (name, value) in o.properties {
                body += "<div><dt>\(esc(name))</dt><dd>\(propHTML(value))</dd></div>\n"
            }
            body += "</dl>\n"
        }
        body += ctx.blocks(page)
        if !ctx.notes.isEmpty {
            body += "<section class=\"footnotes\"><hr><ol>\n"
            for (i, note) in ctx.notes.enumerated() {
                body += "<li id=\"fn-\(i + 1)\">\(note) <a href=\"#ref-\(i + 1)\" class=\"back\">↩</a></li>\n"
            }
            body += "</ol></section>\n"
        }
        if o.badge || o.footer != nil {
            let badge = o.badge ? badgeLink + (o.footer == nil ? "" : " ") : ""
            body += "<footer>\(badge)\(o.footer.map(esc) ?? "")</footer>\n"
        }
        let lang = korean ? "ko" : "en"
        // Link previews (Messages, KakaoTalk): the start of the text. The image and a
        // favicon come with bit's branding.
        let description = String(PageText.preview(page.text, maxLength: 180))
        let html = """
            <!doctype html>
            <html lang="\(lang)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <meta name="robots" content="noindex, nofollow">
            <meta name="color-scheme" content="light dark">
            <meta name="generator" content="bit">
            <title>\(esc(title.isEmpty ? PageText.untitled : title))</title>
            <meta property="og:type" content="article">
            <meta property="og:title" content="\(esc(title.isEmpty ? PageText.untitled : title))">
            <meta name="description" content="\(esc(description))">
            <meta property="og:description" content="\(esc(description))">
            <meta property="og:site_name" content="bit">
            <meta property="og:locale" content="\(lang == "ko" ? "ko_KR" : "en_US")">
            <meta name="theme-color" content="#ffffff" media="(prefers-color-scheme: light)">
            <meta name="theme-color" content="#000000" media="(prefers-color-scheme: dark)">
            <meta name="twitter:card" content="\(o.ogImage == nil ? "summary" : "summary_large_image")">\(o.icons ? "\n" + iconLinks : "")\(o.url.map { "\n<meta property=\"og:url\" content=\"\(esc($0))\">" } ?? "")\(o.ogImage.map { "\n<meta property=\"og:image\" content=\"\(esc($0))\">" } ?? "")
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
        /// Each heading line's anchor (`id`).
        var anchors: [Int: String] = [:]

        init(options: Options, footnoteDefs: [String: String]) {
            self.options = options
            self.footnoteDefs = footnoteDefs
        }

        mutating func blocks(_ page: RenderPage) -> String {
            var out = ""
            var list: [String] = []          // open list tags, innermost last
            // Items stay open, so a nested list sits inside its parent item (valid HTML).
            func closeLists(_ out: inout String, to depth: Int = 0) {
                while list.count > depth { out += "</li>\n</\(list.removeLast())>\n" }
            }
            func paragraphs(_ lines: Range<Int>) -> String {
                lines.map { "<p>\(inline(page.units(of: $0), page.style(of: $0)))</p>" }.joined()
            }

            for block in page.blocks() {
                if case .item = block {} else { closeLists(&out) }
                switch block {
                case .heading(let level, let n):
                    let h = min(6, max(2, level))
                    let id = anchors[n].map { $0.isEmpty ? "" : " id=\"\(esc($0))\"" } ?? ""
                    out += "<h\(h)\(id)>\(inline(page.units(of: n), page.style(of: n)))</h\(h)>\n"
                case .paragraph(let n):
                    out += "<p>\(inline(page.units(of: n), page.style(of: n)))</p>\n"
                case .item(let n, let level, _):
                    let style = page.style(of: n)
                    let depth = level + 1
                    let tag: String = { if case .ordered = style.block { return "ol" }; return "ul" }()
                    if list.count > depth { closeLists(&out, to: depth) }
                    if list.count == depth, list.last != tag { closeLists(&out, to: depth - 1) }
                    if list.count == depth { out += "</li>\n" }      // the previous item at this depth
                    while list.count < depth {
                        var open = "<\(tag)"
                        if case .ordered(_, let number) = style.block, number != 1, list.count == depth - 1 { open += " start=\"\(number)\"" }
                        if case .task = style.block { open += " class=\"tasks\"" }
                        out += open + ">\n"
                        list.append(tag)
                    }
                    if case .task(_, let checked) = style.block {
                        out += "<li class=\"task\(checked ? " done" : "")\"><span class=\"box\" aria-hidden=\"true\">\(checked ? "✓" : "")</span><span>\(inline(page.units(of: n), style))</span>"
                    } else {
                        out += "<li>\(inline(page.units(of: n), style))"
                    }
                case .quote(let lines):
                    out += "<blockquote>\(paragraphs(lines))</blockquote>\n"
                case .code(let info, let lines, let closed, let embed):
                    let code = esc(lines.map(page.text(of:)).joined(separator: "\n"))
                    if let embed {
                        out += collectionView(embed.collection, view: embed.view)
                    } else if !closed {
                        out += "<pre><code>\(code)</code></pre>\n"
                    } else {
                        out += "<pre><code\(info.isEmpty ? "" : " class=\"language-\(esc(info))\"")>\(code)</code></pre>\n"
                    }
                case .math(let latex, _):
                    out += displayMath(latex)
                case .attachments(let items, let captionLine):
                    let figures = items.map { attachment($0.alt, $0.src, width: $0.width) }
                    let caption = captionLine.map { "<figcaption>\(inline(page.units(of: $0), page.style(of: $0)))</figcaption>" }
                    if figures.count == 1 { out += "<figure>\(figures[0])\(caption ?? "")</figure>\n" }
                    else if !figures.isEmpty {
                        let gallery = "<div class=\"gallery\">\(figures.map { "<figure>\($0)</figure>" }.joined())</div>"
                        // A gallery takes one caption, under all of it.
                        out += caption.map { "<figure class=\"captioned\">\(gallery)\($0)</figure>\n" } ?? gallery + "\n"
                    }
                case .table(let t):
                    out += table(t)
                case .pipes(let n):
                    out += "<p>\(esc(page.text(of: n)))</p>\n"
                case .rule:
                    out += "<hr>\n"
                case .gap:
                    break
                }
            }
            closeLists(&out)
            return out
        }

        func displayMath(_ latex: String) -> String {
            if let svg = options.math(latex, true) { return "<div class=\"math display\" role=\"math\" aria-label=\"\(esc(latex))\">\(svg)</div>\n" }
            return "<pre class=\"math display\"><code>\(esc(latex))</code></pre>\n"
        }

        /// `![name](src)` → an image, or a file name for PDFs and other files.
        mutating func attachment(_ alt: String, _ src: String, width: Int? = nil) -> String {
            if let decide = options.attachment, BlobRef.sha(of: src) != nil {
                guard let a = decide(src) else { return "<span class=\"file\">\(esc(alt.isEmpty ? "File" : alt))</span>" }
                blobs.append(a.sha)
                if a.isImage {
                    return "<img src=\"\(esc(a.url))\" alt=\"\(esc(alt))\"\(width.map { " width=\"\($0)\"" } ?? "") loading=\"lazy\">"
                }
                let name = alt.isEmpty ? "File" : alt
                return "<a class=\"file\" href=\"\(esc(a.url))\" download=\"\(esc(name))\">\(esc(name))</a>"
            }
            // Share pages have always shown `.md` and `.json` attachments as images.
            let isFile = !PageText.isImage(name: alt) && !["md", "json"].contains((alt as NSString).pathExtension.lowercased())
            if !isFile, let url = options.image(src) {
                if let sha = BlobRef.sha(of: src) { blobs.append(sha) }
                // A width in points of the column as the image's CSS pixels; CSS caps it at the column.
                return "<img src=\"\(esc(url))\" alt=\"\(esc(alt))\"\(width.map { " width=\"\($0)\"" } ?? "") loading=\"lazy\">"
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
        mutating func collectionView(_ collection: String, view name: String?) -> String {
            guard let snap = options.collection(collection) else { return "" }
            let view = CollectionView.resolve(name, in: snap.views)
            var images: [String] = []
            let html = HTMLRenderer.collectionHTML(snap, view: view) { src in
                guard let url = options.image(src) else { return nil }
                if let sha = BlobRef.sha(of: src) { images.append(sha) }
                return url
            }
            blobs += images
            return html
        }

        // MARK: Inline

        mutating func inline(_ line: [UInt16], _ style: LineStyle) -> String {
            var out = ""
            for piece in style.visiblePieces(line) {
                switch piece {
                case .text(let s): out += plain(s)
                case .run(let s, let run): out += wrap(s, run)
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
            // What the parser reads now (the editor shows them too); the output is what `plain` wrote for them.
            if style.contains(.strike) { s = "<s>\(s)</s>" }
            if style.contains(.highlight) { s = "<mark>\(s)</mark>" }
            if style.contains(.url), let url = run.payload { s = "<a href=\"\(esc(url))\" rel=\"noopener noreferrer nofollow\">\(s)</a>" }
            // Page links: a real link when that page is shared too; otherwise a quiet span.
            if style.contains(.link) {
                let target = run.payload.flatMap(PageLink.target)
                // A heading link goes to the heading's anchor: on this page, or on the linked share.
                let anchor = target?.heading.map { "#" + PageHeadings.slug($0) } ?? ""
                if let target, target.id == options.pageId, !anchor.isEmpty {
                    s = "<a class=\"pagelink\" href=\"\(esc(anchor))\">\(s)</a>"
                } else if let target, let url = options.pageURL(target.id) {
                    s = "<a class=\"pagelink\" href=\"\(esc(url + anchor))\">\(s)</a>"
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

        /// Text outside the parser's runs: links (http(s) and mailto), highlights, footnote refs (`Dialect.spans`).
        mutating func plain(_ s: String) -> String {
            var out = ""
            for span in Dialect.spans(s, mailto: true) {
                switch span {
                case .text(let t):
                    out += esc(t)
                case .link(let label, let url):
                    out += "<a href=\"\(esc(url))\" rel=\"noopener noreferrer nofollow\">\(esc(label))</a>"
                case .url(let url):
                    out += "<a href=\"\(esc(url))\" rel=\"noopener noreferrer nofollow\">\(esc(url))</a>"
                case .mark(let mark):
                    out += "<mark>\(esc(mark))</mark>"
                case .footnote(let id, let raw):
                    guard let def = footnoteDefs[id] else { out += esc(raw); continue }
                    let number: Int
                    if let k = noteIndex[id] { number = k } else {
                        let u = Array(def.utf16)
                        var nested = Context(options: options, footnoteDefs: [:])
                        notes.append(nested.inline(u, LineParser.inline(u)))
                        number = notes.count
                        noteIndex[id] = number
                    }
                    out += "<sup class=\"fnref\" id=\"ref-\(number)\"><a href=\"#fn-\(number)\">\(number)</a></sup>"
                }
            }
            return out
        }
    }

    // MARK: - Pieces

    /// A collection's rows under a view (sort and filter applied), read-only.
    public static func collectionHTML(_ snap: CollectionSnapshot, view: CollectionView, image: (String) -> String? = { _ in nil }) -> String {
        let rows = CollectionQuery.apply(view, schema: snap.schema, rows: snap.rows)
        let columns = view.columns(snap.schema)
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
            out += "<ul class=\"rows\">"
            for (day, r) in CollectionQuery.datedList(view, schema: snap.schema, rows: snap.rows) {
                out += "<li><time>\(esc(day))</time> <span class=\"row-title\">\(esc(r.displayTitle))</span></li>"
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

    /// The "Shared with bit" badge the Worker serves, light and dark (inline styles: the
    /// stylesheet stays the print templates').
    static let badgeLink = #"<a href="/" style="display:inline-block;vertical-align:middle;margin-right:.5em"><picture><source srcset="/badge-dark.svg" media="(prefers-color-scheme: dark)"><img src="/badge.svg" alt="Shared with bit" width="162" height="36" style="display:block"></picture></a>"#

    /// The brand icons the Worker serves.
    static let iconLinks = """
        <link rel="icon" href="/favicon.svg" type="image/svg+xml">
        <link rel="icon" href="/favicon.ico" sizes="32x32">
        <link rel="apple-touch-icon" href="/apple-touch-icon.png">
        """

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
        figcaption{text-align:center;color:var(--secondary);font-size:.85em;line-height:1.4;margin-top:.5em}
        figure.captioned .gallery{margin:0}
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
