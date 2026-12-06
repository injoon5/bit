import Foundation

/// What the store derives from a page body: its title, plain text, links,
/// tasks, word count. All of it comes from the editor's own parser.
public enum PageText {

    // MARK: - Title rule

    /// What lists, links and share pages show for a page with an empty title.
    public static let untitled = "Untitled"

    /// The first line, without its `#` marker or inline markers. Empty if the
    /// first line is empty (lists show `untitled`).
    public static func title(fromBody body: String) -> String {
        let units = Array(splitTitle(body).first.utf16)
        let (style, _) = LineParser.parse(units, state: .normal, isFirstLine: true)
        return plain(units, style).trimmingCharacters(in: .whitespaces)
    }

    /// The stored form: the first line always starts with `# `. If you
    /// delete the `#` in the editor, the line still renders as the title and the
    /// `#` comes back here. An empty first line stays empty.
    public static func normalizedBody(_ raw: String) -> String {
        let body = nfc(raw)
        let (first, rest) = splitTitle(body)
        let content = first.drop { $0 == "#" }.drop { $0 == " " || $0 == "\t" }
        // `#tag` at the start of the title is content, not a marker.
        let hashes = first.prefix { $0 == "#" }.count
        let isMarker = hashes > 0 && hashes <= 6 && (first.count == hashes || first.dropFirst(hashes).first.map { $0 == " " || $0 == "\t" } == true)
        let text = isMarker ? String(content) : String(first)
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return body }
        let normalized = "# " + text
        return normalized == first ? body : normalized + rest
    }

    /// Replaces the title line, keeping the rest of the body.
    public static func body(_ body: String, withTitle title: String) -> String {
        let rest = splitTitle(body).rest
        let clean = title.replacingOccurrences(of: "\n", with: " ")
        return (clean.isEmpty ? "" : "# " + clean) + rest
    }

    /// The first line, and the rest from its newline on (empty without one).
    static func splitTitle(_ s: String) -> (first: Substring, rest: Substring) {
        let nl = s.firstIndex(of: "\n") ?? s.endIndex
        return (s[..<nl], s[nl...])
    }

    // MARK: - Plain text

    /// A line's text with every marker removed (block and inline, `|p:id` too).
    /// A line's text without its markers. `readable`: a table row reads as its
    /// cells joined by spaces, not its pipes (snippets, previews, mentions; S-31).
    static func plain(_ units: [UInt16], _ style: LineStyle, readable: Bool = false) -> String {
        let text: String
        if style.markers.isEmpty {
            text = String(decoding: units, as: UTF16.self)
        } else {
            var keep = [Bool](repeating: true, count: units.count)
            for m in style.markers { for i in m.range where i < keep.count { keep[i] = false } }
            var out: [UInt16] = []
            out.reserveCapacity(units.count)
            for (i, u) in units.enumerated() where keep[i] { out.append(u) }
            text = String(decoding: out, as: UTF16.self)
        }
        return readable && style.block == .tableRow ? rowText(text) : text
    }

    /// `| a | b  c |` as `a b c ` : pipes and runs of spaces become one space, none
    /// leading; `\|` is a pipe. The text of a row's prefix is a prefix of the row's
    /// (a mention's place in its context is counted that way).
    static func rowText(_ s: String) -> String {
        var out = ""
        var space = false
        var escaped = false
        func put(_ c: Character) {
            if space, !out.isEmpty { out.append(" ") }
            space = false
            out.append(c)
        }
        for ch in s {
            if escaped {
                escaped = false
                if ch != "|" { put("\\") }
                put(ch)
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" || ch.isWhitespace {
                space = true
            } else {
                put(ch)
            }
        }
        if escaped { put("\\") }
        if space, !out.isEmpty { out.append(" ") }
        return out
    }

    public static func plainLines(_ body: String, readable: Bool = false) -> [(text: String, block: BlockKind)] {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        return doc.lines.map { line in
            (plain(Array(units[line.start..<line.end]), line.style, readable: readable).trimmingCharacters(in: .whitespaces), line.style.block)
        }
    }

    /// Words in the body, title included. Whitespace-separated tokens that hold
    /// a letter or digit, so Korean (spaced by word) counts like English.
    public static func wordCount(_ body: String) -> Int {
        var count = 0
        for (text, block) in plainLines(body) where !block.isCode {
            var inWord = false
            for scalar in text.unicodeScalars {
                if scalar.properties.isWhitespace {
                    inWord = false
                } else if !inWord, scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    count += 1
                    inWord = true
                }
            }
        }
        return count
    }

    /// Counts for the corner and the Aa sheet. Korean writing counts
    /// characters (글자 수, with and without spaces), not words, so a page
    /// that is mostly Hangul leads with characters (your call: in English).
    /// Markup doesn't count; code blocks don't count.
    public struct Stats: Sendable, Equatable {
        public var words = 0
        public var characters = 0
        public var charactersWithoutSpaces = 0
        public var hangul = 0
        public var latinWords = 0
        /// 원고지 rows (20 squares each): every paragraph starts with an
        /// indented square and starts a new row, like on real manuscript paper.
        public var manuscriptRows = 0

        /// 원고지 매수: sheets of 200 squares (10 rows of 20).
        public var manuscriptSheets: Int { max(1, (manuscriptRows + 9) / 10) }

        /// More Hangul syllables than Latin words: lead with characters.
        public var isMostlyKorean: Bool { hangul > 0 && hangul >= latinWords }

        /// ~500 Hangul characters or ~230 English words a minute.
        public var readingMinutes: Int {
            max(1, Int((Double(hangul) / 500 + Double(latinWords) / 230).rounded()))
        }

        /// One of the Aa counts: a number and what it counts.
        public struct Figure: Sendable, Equatable {
            public var value: String
            public var label: String
        }

        /// The Aa counts, the same on both apps (parity-4): characters, words, reading time.
        public var figures: [Figure] {
            [Figure(value: characters.formatted(), label: characters == 1 ? "character" : "characters"),
             Figure(value: words.formatted(), label: words == 1 ? "word" : "words"),
             Figure(value: readingMinutes.formatted(), label: "min read")]
        }

        /// "1,234 characters" on Korean pages, "153 words" otherwise.
        public var short: String {
            isMostlyKorean ? Self.plural(characters, "character") : Self.plural(words, "word")
        }

        /// The Aa sheet's lines (Korean pages add 원고지 매수, in English).
        public var detail: String {
            isMostlyKorean
                ? "\(Self.plural(characters, "character")), \(charactersWithoutSpaces.formatted()) without spaces, \(readingMinutes) min read\n"
                    + "\(Self.plural(manuscriptSheets, "manuscript sheet")) of 200 characters"
                : "\(Self.plural(words, "word")), \(Self.plural(characters, "character")), \(readingMinutes) min read"
        }

        static func plural(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n.formatted()) \(noun)s" }
    }

    public static func stats(_ body: String) -> Stats {
        var s = Stats()
        let lines = plainLines(body).filter { !$0.block.isCode }
        // Line breaks aren't characters (as in Word and Korean 글자 수 counters).
        for (text, _) in lines {
            if !text.isEmpty { s.manuscriptRows += (text.count + 1 + 19) / 20 }
            var inWord = false, wordHasLatin = false
            for ch in text {
                s.characters += 1
                if ch.isWhitespace {
                    if inWord, wordHasLatin { s.latinWords += 1 }
                    inWord = false
                    wordHasLatin = false
                    continue
                }
                s.charactersWithoutSpaces += 1
                if ch.unicodeScalars.contains(where: { Hangul.syllables.contains($0.value) || Hangul.jamo.contains($0.value) || Hangul.compatibilityJamo.contains($0.value) }) {
                    s.hangul += 1
                } else if ch.isLetter {
                    wordHasLatin = true
                }
                if !inWord, ch.isLetter || ch.isNumber {
                    s.words += 1
                    inWord = true
                }
            }
            if inWord, wordHasLatin { s.latinWords += 1 }
        }
        return s
    }

    /// Unicode NFC for stored and pasted text. Hangul from some apps and
    /// files arrives decomposed (NFD): it looks the same, but search, counts,
    /// the paragraph merge and Windows file names treat it differently.
    public static func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// A short plain-text preview after the title (Recent cards): it reads as text, so
    /// tables, rules, code and images are left out and marks are dropped.
    public static func preview(_ body: String, maxLength: Int = 160) -> String {
        var parts: [String] = []
        var length = 0
        for (i, (text, block)) in plainLines(body).enumerated() where i > 0 {
            // Prose, plus the LaTeX of display math (previews have always shown it).
            if text.isEmpty || !(block.isProse || block == .math || block == .mathLine) || block == .tableRow || Dialect.isRule(text) { continue }
            parts.append(text)
            length += text.count + 1
            if length >= maxLength { break }
        }
        let joined = parts.joined(separator: " ")
        return joined.count > maxLength ? String(joined.prefix(maxLength)) + "…" : joined
    }

    /// Every attachment in a body, in order: (label, `blob:<sha>`).
    public static func attachments(_ body: String) -> [(name: String, source: String)] {
        body.matches(of: /!\[([^\]\n]*)\]\((blob:[^)\s]*)\)/).compactMap { m in
            let source = String(m.output.2)
            // `name|320`: the width isn't part of the name.
            let name = String(m.output.1).replacing(/\|[0-9]{1,5}([xX][0-9]+)?$/, with: "")
            return BlobRef.sha(of: source) == nil ? nil : (name, source)
        }
    }

    /// The first attachment that looks like an image (gallery cards).
    public static func firstImage(_ body: String) -> String? {
        attachments(body).first { isImage(name: $0.name) }?.source
    }

    static let fileExtensions: Set<String> = ["pdf", "zip", "txt", "md", "doc", "docx", "xls", "xlsx", "key", "pages", "numbers", "csv", "json"]

    /// Whether an attachment shows as an image (or as a file, a chip with its
    /// name), by its name: PDFs and other files keep their extension when stored.
    static func isImage(name: String) -> Bool {
        !fileExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Plain text around the first occurrence of `query` in the body (not the
    /// title). Hangul terms ignore spacing and 초성 terms match initials, like search.
    public static func snippet(_ body: String, matching query: String, radius: Int = 48) -> String {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return "" }
        for (i, (text, _)) in plainLines(body, readable: true).enumerated() where i > 0 {
            guard let r = looseRange(of: needle, in: text) else { continue }
            let start = text.index(r.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(r.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
            return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
        }
        return ""
    }

    // MARK: - Korean search forms

    /// Whether a term is only 초성 (compatibility consonant jamo: ㄷㅋ).
    public static func isChoseong(_ term: String) -> Bool {
        !term.isEmpty && term.unicodeScalars.allSatisfy { Hangul.compatibilityConsonants.contains($0.value) }
    }

    static func hasHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { Hangul.syllables.contains($0.value) || Hangul.compatibilityJamo.contains($0.value) }
    }

    /// A syllable's initial (도 → ㄷ); any other character as is.
    static func choseong(_ c: Character) -> Character {
        guard c.unicodeScalars.count == 1, let initial = c.unicodeScalars.first.flatMap(Hangul.choseong(of:)) else { return c }
        return Character(initial)
    }

    /// What the search shadow index stores for a body: its plain text with
    /// every space removed (so 할수있다 finds 할 수 있다), and the same with
    /// each Hangul syllable replaced by its initial (so ㄷㅋ finds 도쿄 in a body).
    public static func searchForms(_ body: String) -> (noSpace: String, choseong: String) {
        let plain = plainLines(body).filter { !$0.block.isCode }.map(\.text).joined(separator: " ")
        let compact = String(nfc(plain).filter { !$0.isWhitespace }).lowercased()
        return (compact, String(compact.map(choseong)))
    }

    /// `needle` in `text`, ignoring spaces in `text` when the needle has Hangul,
    /// and matching syllables by their initials when the needle is 초성.
    public static func looseRange(of needle: String, in text: String) -> Range<String.Index>? {
        if let r = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) { return r }
        let chos = isChoseong(needle)
        guard chos || hasHangul(needle) else { return nil }
        let n = Array(needle.lowercased().filter { !$0.isWhitespace })
        guard !n.isEmpty else { return nil }
        var start = text.startIndex
        while start < text.endIndex {
            if !text[start].isWhitespace {
                var i = start, k = 0
                while i < text.endIndex, k < n.count {
                    let c = Character(text[i].lowercased())
                    if c.isWhitespace { i = text.index(after: i); continue }
                    guard c == n[k] || (chos && choseong(c) == n[k]) else { break }
                    k += 1
                    i = text.index(after: i)
                }
                if k == n.count { return start..<i }
            }
            start = text.index(after: start)
        }
        return nil
    }

    // MARK: - Index

    public struct LinkRef: Sendable, Hashable {
        /// `tag`: target is the tag in lowercase, context the tag as written.
        public enum Kind: String, Sendable { case page, date, tag }
        public var target: String
        public var kind: Kind
        public var line: Int
        public var context: String
    }

    public struct TaskRef: Sendable, Hashable {
        public var line: Int
        public var text: String
        public var due: String?
        public var checked: Bool
        /// The repeat rule after the date (5-4), e.g. "every week".
        public var repeats: String? = nil
    }

    /// Page links (`p:id` → id), date mentions, `#tags` and task lines.
    public static func index(_ body: String) -> (links: [LinkRef], tasks: [TaskRef]) {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        var links: [LinkRef] = []
        var tasks: [TaskRef] = []
        for (n, line) in doc.lines.enumerated() {
            let style = line.style
            let lineUnits = Array(units[line.start..<line.end])
            var plainText: String?
            func context() -> String {
                if let plainText { return plainText }
                let p = plain(lineUnits, style).trimmingCharacters(in: .whitespaces)
                plainText = p
                return p
            }
            var due: String? = nil
            var seen = Set<String>()
            for run in style.runs {
                guard let payload = run.payload else { continue }
                if run.style.contains(.link), let target = PageLink.target(payload)?.id {
                    // A heading link links the page: the anchor isn't part of the target.
                    if seen.insert("p" + target).inserted {
                        links.append(LinkRef(target: target, kind: .page, line: n, context: context()))
                    }
                } else if run.style.contains(.tag) {
                    if seen.insert("t" + payload.lowercased()).inserted {
                        links.append(LinkRef(target: payload.lowercased(), kind: .tag, line: n, context: payload))
                    }
                } else if run.style.contains(.date) {
                    if due == nil { due = payload }
                    if seen.insert("d" + payload).inserted {
                        links.append(LinkRef(target: payload, kind: .date, line: n, context: context()))
                    }
                }
            }
            if case .task(_, let checked) = style.block {
                // The task's own text: no markers, no date (the agenda groups by day).
                var drop = style
                for run in style.runs where run.style.contains(.date) {
                    drop.markers.append(HiddenMarker(range: run.range, kind: .inline, revealRange: nil))
                }
                // A repeat rule after the date (5-4) isn't part of the text either.
                var repeats: String?
                if let (run, rule, length) = EditCommands.repeatingDate(style, units: lineUnits) {
                    drop.markers.append(HiddenMarker(range: run.range.upperBound..<(run.range.upperBound + length), kind: .inline, revealRange: nil))
                    drop.markers.sort { $0.range.lowerBound < $1.range.lowerBound }
                    due = run.payload
                    repeats = rule.label
                }
                let text = plain(lineUnits, drop).split(whereSeparator: { $0 == " " }).joined(separator: " ")
                tasks.append(TaskRef(line: n, text: text, due: due, checked: checked, repeats: repeats))
            }
        }
        return (links, tasks)
    }
}
