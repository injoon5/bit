import Foundation

/// A heading of a page (M7-1): its level, its text as shown (markers
/// dropped), its line and where that text starts.
public struct PageHeading: Sendable, Hashable {
    public var level: Int
    public var text: String
    public var line: Int
    /// UTF-16 offset in the body where the heading's text starts (after `## `).
    public var location: Int

    public init(level: Int, text: String, line: Int, location: Int) {
        self.level = level
        self.text = text
        self.line = line
        self.location = location
    }
}

/// Headings as link targets (M7-1): `[[Title › Heading|p:id#Heading]]`. A
/// link names a heading by its text as written (NFC, any case on lookup);
/// the first heading with that text wins. No slugs in storage, so renaming
/// a heading breaks only the links that name it (they then open the page's top).
public enum PageHeadings {

    /// Every heading after the title, in page order.
    public static func list(_ doc: MarkdownDocument, _ text: some UTF16Text) -> [PageHeading] {
        var out: [PageHeading] = []
        for (n, line) in doc.lines.enumerated() {
            guard case .heading(let level) = line.style.block, !line.style.isTitle else { continue }
            let units = text.utf16Units(in: line.range)
            let shown = PageText.plain(units, line.style).trimmingCharacters(in: .whitespaces)
            guard !shown.isEmpty else { continue }
            out.append(PageHeading(level: level, text: shown, line: n, location: line.start + min(line.style.contentStart, line.length)))
        }
        return out
    }

    public static func list(_ body: String) -> [PageHeading] {
        let units = Array(body.utf16)
        return list(MarkdownDocument(text: units), units)
    }

    /// The headings `query` finds: all of them in page order for an empty
    /// query, else fuzzy (`FuzzyMatch`), best first, page order on ties.
    public static func matching(_ query: String, in headings: [PageHeading]) -> [PageHeading] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return headings }
        var scored: [(heading: PageHeading, score: Int, order: Int)] = []
        for (i, h) in headings.enumerated() {
            if let s = FuzzyMatch.score(q, h.text) { scored.append((h, s, i)) }
        }
        scored.sort { a, b in a.score != b.score ? a.score > b.score : a.order < b.order }
        return scored.map(\.heading)
    }

    /// The first heading a link's heading text names (NFC, any case), or nil.
    public static func find(_ name: String, in headings: [PageHeading]) -> PageHeading? {
        let k = key(name)
        return headings.first { key($0.text) == k }
    }

    /// Where a link's heading starts in `body`: the start of its text, or nil
    /// when no heading has that text (the link then opens the page's top).
    public static func location(of name: String, in body: String) -> Int? {
        find(name, in: list(body))?.location
    }

    /// What two heading texts are compared by.
    static func key(_ s: String) -> String {
        PageLink.cleanHeading(PageText.nfc(s)).trimmingCharacters(in: .whitespaces).lowercased()
    }

    // MARK: - Anchors (share pages, export)

    /// A GitHub-style anchor for a heading's text: lowercase, spaces to
    /// hyphens, punctuation dropped (letters of any script kept), so
    /// `Title.md#heading` works in other markdown viewers too.
    public static func slug(_ text: String) -> String {
        var out = ""
        for ch in PageText.nfc(text).lowercased() {
            if ch == " " || ch == "-" { out.append("-") }
            else if ch == "_" || ch.isLetter || ch.isNumber { out.append(ch) }
        }
        return out
    }

    /// Each heading's anchor in page order; a repeated one gets `-1`, `-2`…,
    /// so the first heading with a text keeps the plain slug (the one links name).
    public static func slugs(_ headings: [PageHeading]) -> [String] {
        var used: [String: Int] = [:]
        return headings.map { h in
            let base = slug(h.text)
            let n = used[base, default: 0]
            used[base] = n + 1
            return n == 0 ? base : "\(base)-\(n)"
        }
    }
}
