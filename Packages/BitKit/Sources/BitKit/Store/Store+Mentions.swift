import Foundation
import GRDB

/// A place where a page's title (or alias) appears as plain text, not a link (4-1).
public struct Mention: Sendable, Hashable, Identifiable {
    public var source: PageSummary
    /// 0-based line in the source's body.
    public var line: Int
    /// The line as plain text.
    public var context: String
    /// The matched text and where it is (UTF-16, relative to the line's start in the body).
    public var text: String
    public var range: Range<Int>
    /// Where `text` is in `context` (UTF-16), for highlighting it there.
    public var contextRange: Range<Int>
    public var id: String { "\(source.id):\(line):\(range.lowerBound)" }
}

extension Store {

    /// Where this page's title or aliases appear in other pages as plain text
    /// (4-1): not inside a link, code, math or a date; not on a title line.
    /// Latin names match whole words; Korean names may take a particle after
    /// them (도쿄에서 mentions 도쿄). A one-word name of 3 letters or fewer ("Art", "Go")
    /// is too common to count (3.17); a Korean one of 2 or 3 syllables (도쿄) still does.
    public nonisolated func unlinkedMentions(of id: String, limit: Int = 50) -> [Mention] {
        guard let page = page(id), page.trashedAt == nil, page.kind != .daily, page.kind != .template else { return [] }
        var names = [page.title.trimmingCharacters(in: .whitespaces)]
        names += Self.aliases(in: page.props)
        names = names.filter(Self.isMentionable)
        guard !names.isEmpty else { return [] }
        // Longest first, so "Tokyo trip" wins over "Tokyo" where both match.
        names.sort { $0.utf16.count > $1.utf16.count }
        let candidates: [(PageSummary, String)] = (try? pool.read { db in
            let cond = names.map { _ in "instr(lower(body), ?) > 0" }.joined(separator: " OR ")
            return try Row.fetchAll(db, sql: """
                SELECT \(PageSummary.columns), body FROM page
                WHERE trashedAt IS NULL AND kind != 'template' AND id != ? AND (\(cond))
                ORDER BY updatedAt DESC LIMIT 200
                """, arguments: StatementArguments([id] + names.map { $0.lowercased() })).map { (try PageSummary(row: $0), $0["body"] as String) }
        }) ?? []
        var out: [Mention] = []
        for (summary, body) in candidates {
            out += Self.mentions(of: names, in: body, source: summary)
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }

    /// Whether a title or alias is distinctive enough to look for as plain text.
    static func isMentionable(_ name: String) -> Bool {
        guard name.count >= 2 else { return false }
        let oneWord = !name.contains(where: \.isWhitespace)
        let hangul = name.unicodeScalars.contains(where: SpellingFilter.isHangul)
        return !(oneWord && name.count <= 3 && !hangul)
    }

    static func mentions(of names: [String], in body: String, source: PageSummary) -> [Mention] {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        var out: [Mention] = []
        for (n, line) in doc.lines.enumerated() where !line.style.isTitle && n > 0 && line.style.block.isProse && line.style.block != .blank {
            let lineUnits = Array(units[line.start..<line.end])
            let ns = String(decoding: lineUnits, as: UTF16.self) as NSString
            var blocked = line.style.runs.filter { !$0.style.intersection(InlineStyle.notProse.union([.embed, .tag])).isEmpty }.map(\.range)
            blocked += line.style.markers.map(\.range)
            var taken: [Range<Int>] = []
            for name in names {
                var search = NSRange(location: line.style.contentStart, length: ns.length - line.style.contentStart)
                while search.length > 0 {
                    let r = ns.range(of: name, options: [.caseInsensitive], range: search)
                    guard r.location != NSNotFound else { break }
                    let range = r.location..<(r.location + r.length)
                    search = NSRange(location: NSMaxRange(r), length: ns.length - NSMaxRange(r))
                    guard boundaryOK(ns, range),
                          !blocked.contains(where: { $0.overlaps(range) }),
                          !taken.contains(where: { $0.overlaps(range) }) else { continue }
                    taken.append(range)
                    let plain = PageText.plain(lineUnits, line.style, readable: true)
                    let context = plain.trimmingCharacters(in: .whitespaces)
                    // The context has no markers and no leading spaces.
                    let lead = plain.unicodeScalars.prefix { CharacterSet.whitespaces.contains($0) }.reduce(0) { $0 + $1.utf16.count }
                    let start = PageText.plain(Array(lineUnits[..<range.lowerBound]), line.style, readable: true).utf16.count - lead
                    let length = context.utf16.count
                    let lower = max(0, min(start, length))
                    out.append(Mention(source: source, line: n, context: context, text: ns.substring(with: r), range: range,
                                       contextRange: lower..<min(lower + range.count, length)))
                }
            }
        }
        return out.sorted { ($0.line, $0.range.lowerBound) < ($1.line, $1.range.lowerBound) }
    }

    /// Not inside a word: nothing alphanumeric before; after, nothing Latin
    /// or digit (a Hangul particle may follow).
    static func boundaryOK(_ s: NSString, _ r: Range<Int>) -> Bool {
        func scalar(_ i: Int) -> Unicode.Scalar? { Unicode.Scalar(s.character(at: i)) }
        if r.lowerBound > 0, let c = scalar(r.lowerBound - 1), c.properties.isAlphabetic || CharacterSet.decimalDigits.contains(c) { return false }
        if r.upperBound < s.length, let c = scalar(r.upperBound) {
            if c.isASCII, c.properties.isAlphabetic || CharacterSet.decimalDigits.contains(c) { return false }
            // A name ending in a Latin letter can't run on into other letters either.
            if c.properties.isAlphabetic, let last = scalar(r.upperBound - 1), last.isASCII { return false }
        }
        return true
    }

    /// Turns one mention into a link (`[[text|p:id]]`), if the text is still there.
    public func linkMention(_ mention: Mention, to targetId: String) async throws {
        try await modify(mention.source.id) { page, tx in
            let units = Array(page.body.utf16)
            let doc = MarkdownDocument(text: units)
            guard mention.line < doc.lines.count else { return }
            let line = doc.lines[mention.line]
            let r = (line.start + mention.range.lowerBound)..<(line.start + mention.range.upperBound)
            guard r.upperBound <= line.end,
                  String(decoding: units[r], as: UTF16.self).caseInsensitiveCompare(mention.text) == .orderedSame else { return }
            let found = String(decoding: units[r], as: UTF16.self)
            let link = Array(PageLink.markdown(id: targetId, title: found).utf16)
            page.setBody(String(decoding: units[..<r.lowerBound] + link + units[r.upperBound...], as: UTF16.self), now: tx.now)
        }
    }
}
