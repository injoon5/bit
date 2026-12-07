import Foundation

/// A markdown file written elsewhere (a README, another app's note) in bit's dialect, for the
/// Mac's markdown viewer. bit reads every line as its own paragraph and knows only part of
/// CommonMark, so this rewrites what it would draw wrong:
///
/// - soft-wrapped paragraphs, list items and quotes are joined into one line (a hard break,
///   two trailing spaces or `\`, keeps its line);
/// - setext headings become `#` headings, indented code a fence, `- - -` a rule;
/// - nested lists get bit's two spaces a level, `1)` items `1.`;
/// - reference links are inlined, `<https://…>` autolinks become links;
/// - raw HTML becomes markdown where it has one (`<img>`, `<a>`, `<b>`, `<h2>`, `<br>`…), and
///   layout tags (`<p align=center>`, `<div>`, `<details>`) and comments go;
/// - relative links and images resolve against the file's folder as `file://` URLs (`#anchor`
///   links point at the file itself), and a remote image becomes a link to it: the viewer makes
///   no requests.
///
/// Front matter is left as it is (`FrontMatter.page` reads it); code and math are never touched.
public enum ForeignMarkdown {

    /// - Parameter file: the file's own URL; nil leaves relative links and images as they are.
    public static func bitText(_ text: String, file: URL?) -> String {
        var r = Rewriter(file: file)
        return r.run(text)
    }

    /// `file://` links reduced to their text: print and share pages only link out to the web.
    public static func withoutFileLinks(_ text: String) -> String {
        replace(fileLink, in: text) { g in g[1] }
    }

    private static let fileLink = re(#"(?<!!)\[((?:[^\[\]]|\[[^\[\]]*\])+)\]\(file://[^\s)]*\)"#)

    // MARK: - Lines

    private struct Rewriter {
        let file: URL?
        var defs: [String: String] = [:]
        var out: [String] = []

        /// The paragraph, list item or quote line that later lines may still join, in its
        /// pieces (joined once, at the end: joining on every line was quadratic).
        var pendingParts: [String] = []
        var hasPending: Bool { !pendingParts.isEmpty }
        var pending: String? { pendingParts.isEmpty ? nil : pendingParts.joined(separator: " ") }
        var pendingKind = PendingKind.paragraph
        /// The pending line ended in a hard break: the next line starts its own.
        var pendingBreak = false
        /// Open list items: where each marker and its text start (columns).
        var lists: [(marker: Int, content: Int)] = []
        var lastBlank = true
        var inTable = false
        /// A fence open inside a quote: its lines are code, kept as they are.
        var quoteFence: (char: Character, count: Int)?

        enum PendingKind: Equatable { case paragraph, item, quote(Int) }

        init(file: URL?) { self.file = file }

        mutating func run(_ text: String) -> String {
            var lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
            // Front matter stays for `FrontMatter.page`.
            var head: [String] = []
            if let close = ForeignMarkdown.frontMatterEnd(lines) {
                head = Array(lines[...close])
                lines.removeSubrange(...close)
            }
            lines = takeDefinitions(lines)

            // Each line, whether it starts its own (a split `<br>`), and whether its HTML is done.
            var queue = lines.reversed().map { ($0, false, false) }
            var fence: (char: Character, count: Int, indent: Int)?
            var math = false
            var comment = false
            var code: [String]?
            var codeIndent = 0

            while let (raw, forcedBreak, htmlDone) = queue.popLast() {
                if comment {
                    if let end = raw.range(of: "-->") {
                        comment = false
                        let rest = String(raw[end.upperBound...])
                        if !rest.trimmingCharacters(in: .whitespaces).isEmpty { queue.append((rest, true, false)) }
                    }
                    continue
                }
                if let f = fence {
                    let (indent, content) = Self.indent(raw)
                    if indent <= f.indent + 3, content.first == f.char,
                       content.prefix(while: { $0 == f.char }).count >= f.count,
                       content.drop(while: { $0 == f.char }).allSatisfy(\.isWhitespace) {
                        fence = nil
                        emitRaw(String(repeating: f.char, count: f.count))
                    } else {
                        emitRaw(Self.dedent(raw, by: f.indent))
                    }
                    continue
                }
                if math {
                    let t = raw.trimmingCharacters(in: .whitespaces)
                    emitRaw(t)
                    if t == "$$" { math = false }
                    continue
                }
                let (indent, content) = Self.indent(raw)
                let blank = content.trimmingCharacters(in: .whitespaces).isEmpty

                // Indented code: kept until a line that is neither blank nor indented enough.
                if var lines = code {
                    if blank || indent >= codeIndent {
                        lines.append(blank ? "" : Self.dedent(raw, by: codeIndent))
                        code = lines
                        continue
                    }
                    flushCode(lines)
                    code = nil
                }
                if blank {
                    flush()
                    inTable = false
                    blankLine()
                    continue
                }
                let listContent = lists.last?.content ?? 0
                if indent >= listContent + 4, !hasPending, quoteFence == nil, lastBlank || lists.isEmpty {
                    codeIndent = listContent + 4
                    code = [Self.dedent(raw, by: codeIndent)]
                    continue
                }
                if let f = Self.fenceOpen(content) {
                    flush()
                    fence = (f.char, f.count, indent)
                    emitRaw(String(repeating: f.char, count: f.count) + f.info)
                    continue
                }
                if content.trimmingCharacters(in: .whitespaces) == "$$" {
                    flush()
                    math = true
                    emitRaw("$$")
                    continue
                }
                // A comment that runs on (outside code spans): the rest of the line before it still counts.
                if quoteFence == nil, content.contains("<!--"), let start = ForeignMarkdown.openComment(content) {
                    comment = true
                    let before = String(content[..<start])
                    if !before.trimmingCharacters(in: .whitespaces).isEmpty { queue.append((String(repeating: " ", count: indent) + before, forcedBreak, false)) }
                    continue
                }
                // Raw HTML: markdown where it has one; a line of layout tags only goes. Once:
                // `&lt;b&gt;` decoded is text, not a tag.
                if !htmlDone, quoteFence == nil, content.contains("<") || content.contains("&") {
                    let pieces = ForeignMarkdown.html(content)
                    if pieces.count != 1 || pieces[0] != content {
                        let kept = pieces.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                        // Layout tags around a paragraph's lines don't end it.
                        if kept.isEmpty { if pieces.count > 1 { flush() }; continue }
                        let pad = String(repeating: " ", count: indent)
                        for (n, p) in pieces.enumerated().reversed() where !p.trimmingCharacters(in: .whitespaces).isEmpty {
                            queue.append((pad + p, forcedBreak || n > 0, true))
                        }
                        continue
                    }
                }
                if forcedBreak { pendingBreak = true }
                line(raw, indent: indent, content: content)
            }
            if let code { flushCode(code) }
            if fence != nil { emitRaw("```") }
            flush()
            while out.last?.isEmpty == true { out.removeLast() }
            return (head + out).joined(separator: "\n")
        }

        /// One line outside code, math and comments.
        mutating func line(_ raw: String, indent: Int, content: String) {
            let trimmed = content.trimmingCharacters(in: .whitespaces)
            // Setext: `===` or `---` under a paragraph makes it a heading.
            if quoteFence == nil, hasPending, pendingKind == .paragraph, !pendingBreak, indent <= 3 {
                if trimmed.allSatisfy({ $0 == "=" }) {
                    heading(1)
                    return
                }
                if trimmed.count >= 2, trimmed.allSatisfy({ $0 == "-" }) {
                    heading(2)
                    return
                }
            }
            if quoteFence == nil, indent <= 3, ForeignMarkdown.isBreak(trimmed) {
                flush()
                lists = []
                // `***` first: a `---` there would read as front matter's opening.
                emitRaw(out.isEmpty ? "***" : "---")
                return
            }
            if indent <= 3, let m = ForeignMarkdown.match(ForeignMarkdown.atx, trimmed) {
                flush()
                lists = []
                let text = ForeignMarkdown.replace(ForeignMarkdown.closingHashes, in: m[2] ?? "") { _ in "" }
                emit(m[1]! + (text.isEmpty ? "" : " " + text))
                return
            }
            if trimmed.hasPrefix(">") || quoteFence != nil {
                quote(trimmed)
                return
            }
            if trimmed.hasPrefix("|") {
                flush()
                inTable = true
                emit(trimmed)
                return
            }
            // A table without outer pipes: its delimiter row under a header row.
            if pendingParts.count == 1, let header = pendingParts.first, pendingKind == .paragraph, !pendingBreak,
               header.contains("|"), trimmed.contains("|"), ForeignMarkdown.match(ForeignMarkdown.delimiterRow, trimmed) != nil {
                pendingParts = []
                inTable = true
                emit(Self.piped(header))
                emit(Self.piped(trimmed))
                return
            }
            if inTable, trimmed.contains("|") {
                emit(Self.piped(trimmed))
                return
            }
            inTable = false
            // A list item, except where CommonMark lets none start: an ordered one from other
            // than 1, or an empty one, can't interrupt a paragraph (`The year was\n1986. …`).
            if let m = ForeignMarkdown.match(ForeignMarkdown.listItem, content),
               !(hasPending && pendingKind == .paragraph && !pendingBreak
                 && ((m[2]!.first!.isNumber && Int(m[2]!.dropLast()) != 1) || (m[4] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)) {
                item(indent: indent, marker: m[2]!, gap: m[3] ?? "", text: m[4] ?? "")
                return
            }
            // Images (and linked badges) keep their own lines: joined into text, bit wouldn't draw them.
            if ForeignMarkdown.match(ForeignMarkdown.imageOnly, trimmed) != nil {
                flush()
                for image in ForeignMarkdown.matches(ForeignMarkdown.imageOrBadge, trimmed) { emit(image) }
                return
            }
            if hasPending, !pendingBreak {
                appendToPending(raw: content)
                return
            }
            flush()
            // Text under a list item after a blank line: still the item's when indented to its text.
            if let last = lists.last, indent < last.content { lists = [] }
            start(Self.breakless(content).text.trimmingCharacters(in: .whitespaces), kind: .paragraph, raw: content)
        }

        mutating func heading(_ level: Int) {
            let text = pending ?? ""
            pendingParts = []
            lists = []
            emit(String(repeating: "#", count: level) + " " + text)
        }

        mutating func quote(_ trimmed: String) {
            var depth = 0
            var rest = Substring(trimmed)
            while rest.first == ">" {
                depth += 1
                rest = rest.dropFirst()
                if rest.first == " " { rest = rest.dropFirst() }
                rest = rest.drop(while: { $0 == " " })
            }
            let text = String(rest)
            let prefix = Array(repeating: ">", count: max(1, depth)).joined(separator: " ")
            // A fence in a quote: its lines are code, kept whole (bit shows them as quote lines).
            if let f = quoteFence {
                let t = text.trimmingCharacters(in: .whitespaces)
                if depth == 0 || (t.first == f.char && t.prefix(while: { $0 == f.char }).count >= f.count && t.drop(while: { $0 == f.char }).isEmpty) {
                    quoteFence = nil
                }
                if depth == 0 { return line(trimmed, indent: 0, content: trimmed) }
                emitRaw(prefix + " " + text)
                return
            }
            if let f = Self.fenceOpen(text.trimmingCharacters(in: .whitespaces)) {
                flush()
                quoteFence = (f.char, f.count)
                emitRaw(prefix + " " + text)
                return
            }
            if text.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
                emitRaw(prefix)
                return
            }
            let plain = ForeignMarkdown.match(ForeignMarkdown.listItem, text) == nil && ForeignMarkdown.match(ForeignMarkdown.atx, text) == nil
                && !text.hasPrefix("|") && !text.hasPrefix("```") && !text.hasPrefix("~~~")
            if hasPending, !pendingBreak, plain, pendingKind == .quote(depth) {
                appendToPending(raw: text)
                return
            }
            flush()
            lists = []
            if plain {
                start(prefix + " " + Self.breakless(text).text.trimmingCharacters(in: .whitespaces), kind: .quote(depth), raw: text)
            } else {
                emit(prefix + " " + text.trimmingCharacters(in: .whitespaces))
            }
        }

        mutating func item(indent: Int, marker: String, gap: String, text: String) {
            flush()
            let width = gap.isEmpty || gap.count > 4 ? 1 : gap.count
            while let last = lists.last, last.content > indent { lists.removeLast() }
            lists.append((indent, indent + marker.count + width))
            let depth = lists.count - 1
            var m = marker
            if m.hasSuffix(")") { m = String(m.dropLast()) + "." }
            let pad = String(repeating: "  ", count: depth)
            start(pad + m + " " + Self.breakless(text).text.trimmingCharacters(in: .whitespaces), kind: .item, raw: text)
        }

        mutating func start(_ line: String, kind: PendingKind, raw: String) {
            pendingParts = [line]
            pendingKind = kind
            pendingBreak = Self.breakless(raw).hardBreak
            lastBlank = false
        }

        mutating func appendToPending(raw: String) {
            let (text, hard) = Self.breakless(raw)
            let t = text.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { pendingParts.append(t) }
            pendingBreak = hard
        }

        mutating func flush() {
            if let p = pending { emit(p) }
            pendingParts = []
            pendingBreak = false
        }

        mutating func blankLine() {
            if out.last?.isEmpty == false { out.append("") }
            lastBlank = true
        }

        /// A line of text: links and images rewritten.
        mutating func emit(_ s: String) {
            out.append(ForeignMarkdown.inline(s, defs: defs, file: file))
            lastBlank = false
        }

        mutating func emitRaw(_ s: String) {
            out.append(s)
            lastBlank = false
        }

        mutating func flushCode(_ lines: [String]) {
            var lines = lines
            while lines.last?.isEmpty == true { lines.removeLast() }
            flush()
            emitRaw("```")
            for l in lines { emitRaw(l) }
            emitRaw("```")
            out.append("")
            lastBlank = true
        }

        /// `[id]: url "title"` lines, taken out into `defs` (outside fences).
        mutating func takeDefinitions(_ lines: [String]) -> [String] {
            var kept: [String] = []
            var fence: Character?
            for l in lines {
                let t = l.trimmingCharacters(in: .whitespaces)
                if let f = fence {
                    if t.hasPrefix(String(repeating: f, count: 3)) { fence = nil }
                    kept.append(l)
                    continue
                }
                if let f = Self.fenceOpen(t) { fence = f.char; kept.append(l); continue }
                if Self.indent(l).0 <= 3, let m = ForeignMarkdown.match(ForeignMarkdown.definition, t), let label = m[1], !label.hasPrefix("^") {
                    let key = ForeignMarkdown.key(label)
                    if defs[key] == nil { defs[key] = m[2] ?? m[3] ?? "" }
                    continue
                }
                kept.append(l)
            }
            return kept
        }

        // MARK: Helpers

        /// Leading indent in columns (a tab is four) and the rest of the line.
        static func indent(_ s: String) -> (Int, String) {
            var cols = 0
            var i = s.startIndex
            while i < s.endIndex, s[i] == " " || s[i] == "\t" {
                cols += s[i] == "\t" ? 4 - cols % 4 : 1
                i = s.index(after: i)
            }
            return (cols, String(s[i...]))
        }

        /// Up to `n` columns of leading indent removed.
        static func dedent(_ s: String, by n: Int) -> String {
            var cols = 0
            var i = s.startIndex
            while i < s.endIndex, cols < n, s[i] == " " || s[i] == "\t" {
                cols += s[i] == "\t" ? 4 - cols % 4 : 1
                i = s.index(after: i)
            }
            return String(s[i...])
        }

        static func fenceOpen(_ content: String) -> (char: Character, count: Int, info: String)? {
            guard let c = content.first, c == "`" || c == "~" else { return nil }
            let n = content.prefix(while: { $0 == c }).count
            guard n >= 3 else { return nil }
            let info = content.dropFirst(n).trimmingCharacters(in: .whitespaces)
            if c == "`", info.contains("`") { return nil }
            return (c, n, info)
        }

        /// The text without a trailing hard break, and whether it had one.
        static func breakless(_ s: String) -> (text: String, hardBreak: Bool) {
            if s.hasSuffix("\\") { return (String(s.dropLast()), true) }
            let trailing = s.reversed().prefix(while: { $0 == " " }).count
            return trailing >= 2 ? (String(s.dropLast(trailing)), true) : (s, false)
        }

        /// A table row with the outer pipes bit's tables need.
        static func piped(_ s: String) -> String {
            var t = s.trimmingCharacters(in: .whitespaces)
            if !t.hasPrefix("|") { t = "| " + t }
            if !t.hasSuffix("|") || t.hasSuffix("\\|") { t += " |" }
            return t
        }
    }

    // MARK: - Inline

    /// Links and images in a line of text: references inlined, paths resolved, remote images as links.
    static func inline(_ s: String, defs: [String: String], file: URL?) -> String {
        outsideCode(s) { part in
            var t = part
            t = replace(autolink, in: t) { g in "[\(g[1]!)](\(g[1]!))" }
            if !defs.isEmpty {
                t = replace(fullReference, in: t) { g in
                    let label = (g[3] ?? "").isEmpty ? g[2]! : g[3]!
                    guard let url = defs[key(label)] else { return nil }
                    return "\(g[1]!)[\(g[2]!)](\(url))"
                }
                t = replace(shortcutReference, in: t) { g in
                    guard let url = defs[key(g[2]!)] else { return nil }
                    return "\(g[1]!)[\(g[2]!)](\(url))"
                }
            }
            // `[![alt](image)](link)`: bit nests neither, so a badge becomes its link and a local
            // image stays an image.
            t = replace(linkedImage, in: t) { g in
                let alt = g[1]!, src = unwrap(g[2]!), href = unwrap(g[3]!)
                if isRemote(src) { return "[\(label(alt, src))](\(destination(href, file: file)))" }
                return "![\(alt)](\(destination(src, file: file)))"
            }
            t = replace(link, in: t) { g in
                let bang = g[1]!, text = g[2]!, dest = unwrap(g[3]!)
                if bang == "!" {
                    if isRemote(dest) { return "[\(label(text, dest))](\(dest))" }
                    return "![\(text)](\(destination(dest, file: file)))"
                }
                return "[\(text)](\(destination(dest, file: file)))"
            }
            return t
        }
    }

    /// Where a link goes in bit: the web and mail as they are, the rest as a `file://` URL.
    static func destination(_ dest: String, file: URL?) -> String {
        guard let file, !dest.isEmpty, match(scheme, dest) == nil else { return dest }
        var path = dest
        var fragment: String?
        if let hash = dest.firstIndex(of: "#") {
            path = String(dest[..<hash])
            fragment = String(dest[dest.index(after: hash)...])
        }
        let decoded = path.removingPercentEncoding ?? path
        let url: URL
        if decoded.isEmpty { url = file }
        else if decoded.hasPrefix("/") { url = URL(fileURLWithPath: decoded) }
        else if decoded.hasPrefix("~/") { url = URL(fileURLWithPath: (decoded as NSString).expandingTildeInPath) }
        else { url = URL(fileURLWithPath: decoded, relativeTo: file.deletingLastPathComponent()) }
        // `(` and `)` encoded: bit's link and image syntax ends at a parenthesis.
        var s = url.absoluteURL.standardizedFileURL.absoluteString
            .replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        if let fragment, !fragment.isEmpty {
            s += "#" + (fragment.removingPercentEncoding ?? fragment).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.subtracting(CharacterSet(charactersIn: "()")))!
        }
        return s
    }

    static func isRemote(_ src: String) -> Bool {
        let l = src.lowercased()
        return l.hasPrefix("http://") || l.hasPrefix("https://") || l.hasPrefix("//")
    }

    /// A remote image's link text: its alt, else its file name.
    static func label(_ alt: String, _ src: String) -> String {
        let a = alt.split(separator: "|").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !a.isEmpty { return a }
        let name = URL(string: src)?.deletingPathExtension().lastPathComponent ?? ""
        return name.isEmpty || name == "/" ? "Image" : name
    }

    static func unwrap(_ dest: String) -> String {
        dest.hasPrefix("<") && dest.hasSuffix(">") ? String(dest.dropFirst().dropLast()) : dest
    }

    static func key(_ label: String) -> String {
        label.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: - HTML

    /// A line's raw HTML as markdown, outside code spans. More than one piece: a `<br>` or a
    /// block tag split it. An empty piece: only tags were there.
    static func html(_ s: String) -> [String] {
        let converted = outsideCode(s) { part in
            var t = part
            t = replace(comment, in: t) { _ in "" }
            // `<kbd>⌘</kbd><kbd>R</kbd>`: one key combination, one code span (`⌘R`), not two that touch.
            t = replace(keyJoin, in: t) { g in g[1] }
            t = replace(heading, in: t) { g in "\n" + String(repeating: "#", count: Int(g[1]!)!) + " " + g[2]!.trimmingCharacters(in: .whitespaces) + "\n" }
            t = replace(image, in: t) { g in
                let tag = g[0]!
                guard let src = attribute(tag, "src") else { return "" }
                var alt = attribute(tag, "alt") ?? ""
                if let w = attribute(tag, "width"), let n = Int(w), n > 0 { alt += "|\(n)" }
                return "![\(alt)](\(src.replacingOccurrences(of: " ", with: "%20")))"
            }
            t = replace(anchor, in: t) { g in
                let inner = g[2]!.trimmingCharacters(in: .whitespaces)
                guard let href = attribute(g[1]!, "href"), !inner.isEmpty else { return inner }
                return "[\(inner)](\(href.replacingOccurrences(of: " ", with: "%20")))"
            }
            for (tags, mark) in [("b|strong", "**"), ("i|em", "_"), ("code|kbd|samp|tt", "`"), ("s|del|strike", "~~"), ("mark", "=="), ("summary", "**")] {
                t = replace(re(#"<(\#(tags))\b[^>]*>(.{0,2000}?)</\1\s*>"#, caseless: true), in: t) { g in
                    let inner = g[2]!.trimmingCharacters(in: .whitespaces)
                    return inner.isEmpty ? "" : mark + inner + mark
                }
            }
            t = replace(lineBreak, in: t) { _ in "\n" }
            t = replace(rule, in: t) { _ in "\n---\n" }
            t = replace(blockTag, in: t) { _ in "\n" }
            t = replace(inlineTag, in: t) { _ in "" }
            return entities(t)
        }
        guard converted != s else { return [s] }
        return converted.components(separatedBy: "\n").map { piece in
            // Spaces a tag left at either end; a hard break's two spaces would read as one.
            var p = piece
            while p.hasSuffix(" ") { p.removeLast() }
            return p
        }
    }

    static func attribute(_ tag: String, _ name: String) -> String? {
        let r = re(#"\b\#(name)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#, caseless: true)
        guard let m = match(r, tag) else { return nil }
        return m[1] ?? m[2] ?? m[3]
    }

    static func entities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return replace(entity, in: s) { g in
            let name = g[1]!
            if name.hasPrefix("#x") || name.hasPrefix("#X") {
                return UInt32(name.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String(Character($0)) }
            }
            if name.hasPrefix("#") { return UInt32(name.dropFirst()).flatMap(Unicode.Scalar.init).map { String(Character($0)) } }
            return namedEntities[name]
        }
    }

    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "copy": "©", "reg": "®",
        "trade": "™", "mdash": "—", "ndash": "–", "hellip": "…", "middot": "·", "bull": "•", "rarr": "→", "larr": "←",
        "times": "×", "laquo": "«", "raquo": "»", "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
    ]

    // MARK: - Patterns

    static let autolink = re(#"<(https?://[^\s<>]+)>"#)
    static let fullReference = re(#"(!?)\[((?:[^\[\]]|\[[^\[\]]*\])+)\]\[([^\[\]]*)\]"#)
    static let shortcutReference = re(#"(?<![\[\]\\])(!?)\[([^\[\]^][^\[\]]*)\](?![\[\(:\]])"#)
    static let linkedImage = re(#"\[!\[([^\[\]]*)\]\((<[^>]*>|[^\s()]+)(?:\s+"[^"]*")?\)\]\((<[^>]*>|[^\s()]+)(?:\s+"[^"]*")?\)"#)
    static let link = re(#"(!?)\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\(\s*(<[^>\n]*>|[^\s()]*(?:\([^\s()]*\)[^\s()]*)*)(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*\)"#)
    static let scheme = re(#"^[a-zA-Z][a-zA-Z0-9+.\-]*:"#)
    static let definition = re(#"^\[([^\]]+)\]:\s*(?:<([^>]*)>|(\S+))(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*$"#)
    static let atx = re(#"^(#{1,6})(?:[ \t]+(.*?))?[ \t]*$"#)
    static let closingHashes = re(#"(?:^|[ \t]+)#+[ \t]*$"#)
    static let listItem = re(#"^(\s*)([-*+]|\d{1,9}[.)])(?:([ \t]+)(.*)|$)"#)
    static let delimiterRow = re(#"^\|?\s*:?-+:?\s*(?:\|\s*:?-+:?\s*)*\|?$"#)
    static let imageOrBadge = re(#"\[!\[[^\[\]]*\]\([^()\s]+(?:\s+"[^"]*")?\)\]\([^()\s]+(?:\s+"[^"]*")?\)|!\[[^\[\]]*\]\([^()\s]+(?:\s+"[^"]*")?\)"#)
    static let imageOnly = re(#"^(?:(?:\[!\[[^\[\]]*\]\([^()\s]+(?:\s+"[^"]*")?\)\]\([^()\s]+(?:\s+"[^"]*")?\)|!\[[^\[\]]*\]\([^()\s]+(?:\s+"[^"]*")?\))\s*)+$"#)

    static let comment = re(#"<!--.{0,4000}?-->"#)
    static let keyJoin = re(#"</kbd>(\s*\+\s*|)<kbd>"#, caseless: true)
    // Lazy spans are capped: an unclosed tag must not rescan the rest of a long line from each match.
    static let heading = re(#"<h([1-6])\b[^>]*>(.{0,2000}?)</h\1\s*>"#, caseless: true)
    static let image = re(#"<img\b[^>]*>"#, caseless: true)
    static let anchor = re(#"<a\b([^>]*)>(.{0,2000}?)</a\s*>"#, caseless: true)
    static let lineBreak = re(#"<br\s*/?>"#, caseless: true)
    static let rule = re(#"<hr\s*/?>"#, caseless: true)
    /// Tags that hold blocks: they end a line.
    static let blockTag = re(#"</?(?:p|div|details|section|article|header|footer|figure|figcaption|center|table|thead|tbody|tr|ul|ol|li|dl|dt|dd|nav|aside|main|blockquote|pre)\b[^>]*>"#, caseless: true)
    /// Tags with no markdown: gone, their text kept. Only known names, so `Array<Int>` stays.
    static let inlineTag = re(#"</?(?:span|picture|source|sup|sub|small|big|u|ins|font|td|th|abbr|cite|q|var|video|audio|iframe|a|img)\b[^>]*>"#, caseless: true)
    static let entity = re(#"&(#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6}|[a-zA-Z]+);"#)

    /// Where a comment that doesn't close on its line opens, outside code spans; nil when none does.
    static func openComment(_ s: String) -> String.Index? {
        // Code spans blanked out, character for character, so offsets carry over.
        var masked = ""
        _ = outsideCode(s, { part in masked += part; return part }, codeSpan: { span in masked += String(repeating: " ", count: span.count) })
        guard let r = masked.range(of: "<!--", options: .backwards),
              masked.range(of: "-->", range: r.upperBound..<masked.endIndex) == nil else { return nil }
        return s.index(s.startIndex, offsetBy: masked.distance(from: masked.startIndex, to: r.lowerBound), limitedBy: s.endIndex)
    }

    /// The closing line of front matter at the top: `---`, YAML (key lines, lists, indented
    /// values, comments), then `---` or `...`. Nil when the top is a rule and text instead.
    public static func frontMatterEnd(_ lines: [String]) -> Int? {
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let close = lines.dropFirst().firstIndex(where: { ["---", "..."].contains($0.trimmingCharacters(in: .whitespaces)) }) else { return nil }
        let body = lines[1..<close].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !body.isEmpty else { return close }
        let yaml = body.allSatisfy { l in
            l.first == " " || l.first == "\t" || l.hasPrefix("- ") || l.hasPrefix("#") || match(yamlKey, l) != nil
        }
        return yaml && match(yamlKey, body[body.startIndex]) != nil ? close : nil
    }

    static let yamlKey = re(#"^["']?[A-Za-z0-9_][^:]*["']?:(\s|$)"#)

    static func isBreak(_ t: String) -> Bool {
        let chars = t.filter { $0 != " " && $0 != "\t" }
        guard let c = chars.first, c == "-" || c == "*" || c == "_", chars.count >= 3 else { return false }
        return chars.allSatisfy { $0 == c }
    }

    // MARK: - Regex plumbing

    static func re(_ pattern: String, caseless: Bool = false) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: caseless ? [.caseInsensitive] : [])
    }

    /// The groups of the first match (0 is the whole match), or nil.
    static func match(_ r: NSRegularExpression, _ s: String) -> [String?]? {
        let ns = s as NSString
        guard let m = r.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
    }

    static func matches(_ r: NSRegularExpression, _ s: String) -> [String] {
        let ns = s as NSString
        return r.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// Each match replaced by what `f` makes of its groups (nil keeps it).
    static func replace(_ r: NSRegularExpression, in s: String, _ f: ([String?]) -> String?) -> String {
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in r.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            let groups = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? nil : ns.substring(with: m.range(at: $0)) }
            guard let replacement = f(groups) else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += replacement
            last = NSMaxRange(m.range)
        }
        return last == 0 ? s : out + ns.substring(from: last)
    }

    /// `f` applied to the parts of `s` outside code spans.
    static func outsideCode(_ s: String, _ f: (String) -> String, codeSpan: (Substring) -> Void = { _ in }) -> String {
        guard s.contains("`") else { return f(s) }
        var out = ""
        var i = s.startIndex
        var plain = i
        while i < s.endIndex {
            guard s[i] == "`" else { i = s.index(after: i); continue }
            let run = s[i...].prefix(while: { $0 == "`" })
            var k = run.endIndex
            var close: String.Index?
            while k < s.endIndex {
                if s[k] == "`" {
                    let other = s[k...].prefix(while: { $0 == "`" })
                    if other.count == run.count { close = other.endIndex; break }
                    k = other.endIndex
                } else {
                    k = s.index(after: k)
                }
            }
            guard let close else { i = run.endIndex; continue }
            out += f(String(s[plain..<i]))
            codeSpan(s[i..<close])
            out += s[i..<close]
            i = close
            plain = close
        }
        return out + f(String(s[plain...]))
    }
}
