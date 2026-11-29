import Foundation

/// What the store derives from a page body: its title, plain text, links,
/// tasks, word count. All of it comes from the editor's own parser.
public enum PageText {

    // MARK: - Title rule (Q14)

    /// The first line, without its `#` marker or inline markers. Empty if the
    /// first line is empty (lists show "Untitled").
    public static func title(fromBody body: String) -> String {
        let first = firstLine(body)
        let units = Array(first.utf16)
        let (style, _) = LineParser.parse(units, state: .normal, isFirstLine: true)
        return plain(units, style).trimmingCharacters(in: .whitespaces)
    }

    /// The stored form: the first line always starts with `# ` (Q14). If you
    /// delete the `#` in the editor, the line still renders as the title and the
    /// `#` comes back here. An empty first line stays empty.
    public static func normalizedBody(_ raw: String) -> String {
        let body = nfc(raw)
        let nl = body.firstIndex(of: "\n") ?? body.endIndex
        let first = body[..<nl]
        let content = first.drop { $0 == "#" }.drop { $0 == " " || $0 == "\t" }
        // `#tag` at the start of the title is content, not a marker.
        let hashes = first.prefix { $0 == "#" }.count
        let isMarker = hashes > 0 && hashes <= 6 && (first.count == hashes || first.dropFirst(hashes).first.map { $0 == " " || $0 == "\t" } == true)
        let text = isMarker ? String(content) : String(first)
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return body }
        let normalized = "# " + text
        return normalized == first ? body : normalized + body[nl...]
    }

    /// Replaces the title line, keeping the rest of the body.
    public static func body(_ body: String, withTitle title: String) -> String {
        let rest = body.firstIndex(of: "\n").map { String(body[$0...]) } ?? ""
        let clean = title.replacingOccurrences(of: "\n", with: " ")
        return (clean.isEmpty ? "" : "# " + clean) + rest
    }

    static func firstLine(_ s: String) -> Substring {
        s.firstIndex(of: "\n").map { s[..<$0] } ?? s[...]
    }

    // MARK: - Plain text

    /// A line's text with every marker removed (block and inline, `|p:id` too).
    static func plain(_ units: [UInt16], _ style: LineStyle) -> String {
        guard !style.markers.isEmpty else { return String(decoding: units, as: UTF16.self) }
        var keep = [Bool](repeating: true, count: units.count)
        for m in style.markers { for i in m.range where i < keep.count { keep[i] = false } }
        var out: [UInt16] = []
        out.reserveCapacity(units.count)
        for (i, u) in units.enumerated() where keep[i] { out.append(u) }
        return String(decoding: out, as: UTF16.self)
    }

    /// Every line of `body` as plain text, with its block kind.
    public static func plainLines(_ body: String) -> [(text: String, block: BlockKind)] {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        return doc.lines.map { line in
            (plain(Array(units[line.start..<line.end]), line.style).trimmingCharacters(in: .whitespaces), line.style.block)
        }
    }

    /// Words in the body, title included. Whitespace-separated tokens that hold
    /// a letter or digit, so Korean (spaced by word) counts like English.
    public static func wordCount(_ body: String) -> Int {
        var count = 0
        for (text, block) in plainLines(body) {
            if case .codeFence = block { continue }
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

        /// More Hangul syllables than Latin words: lead with characters.
        public var isMostlyKorean: Bool { hangul > 0 && hangul >= latinWords }

        /// ~500 Hangul characters or ~230 English words a minute.
        public var readingMinutes: Int {
            max(1, Int((Double(hangul) / 500 + Double(latinWords) / 230).rounded()))
        }

        /// "1,234 characters" on Korean pages, "153 words" otherwise.
        public var short: String {
            isMostlyKorean ? Self.plural(characters, "character") : Self.plural(words, "word")
        }

        /// The Aa sheet's line.
        public var detail: String {
            isMostlyKorean
                ? "\(Self.plural(characters, "character")) · \(charactersWithoutSpaces.formatted()) without spaces · \(readingMinutes) min read"
                : "\(Self.plural(words, "word")) · \(Self.plural(characters, "character")) · \(readingMinutes) min read"
        }

        static func plural(_ n: Int, _ noun: String) -> String { n == 1 ? "1 \(noun)" : "\(n.formatted()) \(noun)s" }
    }

    public static func stats(_ body: String) -> Stats {
        var s = Stats()
        let lines = plainLines(body).filter { if case .codeFence = $0.1 { return false }; return true }
        // Line breaks aren't characters (as in Word and Korean 글자 수 counters).
        for (text, _) in lines {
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
                if ch.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x1100...0x11FF).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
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

    /// A short plain-text preview after the title (Recent cards).
    public static func preview(_ body: String, maxLength: Int = 160) -> String {
        var parts: [String] = []
        var length = 0
        for (i, (text, block)) in plainLines(body).enumerated() where i > 0 {
            if case .codeFence = block { continue }
            if text.isEmpty { continue }
            parts.append(text)
            length += text.count + 1
            if length >= maxLength { break }
        }
        let joined = parts.joined(separator: " ")
        return joined.count > maxLength ? String(joined.prefix(maxLength)) + "…" : joined
    }

    /// Plain text around the first occurrence of `query` in the body (not the title).
    public static func snippet(_ body: String, matching query: String, radius: Int = 48) -> String {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return "" }
        for (i, (text, _)) in plainLines(body).enumerated() where i > 0 {
            guard let r = text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let start = text.index(r.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(r.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
            return (start > text.startIndex ? "…" : "") + text[start..<end] + (end < text.endIndex ? "…" : "")
        }
        return ""
    }

    // MARK: - Index

    public struct LinkRef: Sendable, Hashable {
        public enum Kind: String, Sendable { case page, date }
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
    }

    /// Page links (`p:id` → id), date mentions and task lines.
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
                if run.style.contains(.link), payload.hasPrefix("p:") {
                    let target = String(payload.dropFirst(2))
                    if seen.insert("p" + target).inserted {
                        links.append(LinkRef(target: target, kind: .page, line: n, context: context()))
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
                let text = plain(lineUnits, drop).split(whereSeparator: { $0 == " " }).joined(separator: " ")
                tasks.append(TaskRef(line: n, text: text, due: due, checked: checked))
            }
        }
        return (links, tasks)
    }
}
