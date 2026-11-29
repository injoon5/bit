import Foundation

/// The parts of bit's markdown that `LineParser` leaves to its readers:
/// callouts (a quote's first line), footnotes, dividers, how far a list item
/// nests, and the links and highlights inside plain text. Print and share
/// pages read them here, so the two agree (the editor reads dividers too).
public enum Dialect {

    // MARK: - Blocks

    private static let calloutHeader = try! NSRegularExpression(pattern: #"^\[!([A-Za-z]+)\][+-]?\s*"#)
    /// `[^id]`, the id captured.
    private static let footnoteRef = #"\[\^([^\]\s]+)\]"#
    private static let footnoteDefinition = try! NSRegularExpression(pattern: "^" + footnoteRef + #":\s*"#)
    private static let footnoteRefOrDefinition = try! NSRegularExpression(pattern: footnoteRef + "(:?)")

    /// `[!kind] Title` (`[!kind]-` folded, `+` open) at the start of a quote's
    /// first line: the kind, lowercased, and the title after it.
    static func callout(_ content: String) -> (kind: String, title: String)? {
        let ns = content as NSString
        guard let m = calloutHeader.firstMatch(in: content, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)).lowercased(), ns.substring(from: m.range.upperBound))
    }

    /// A `[^id]: text` line: the id and the note.
    static func footnote(_ line: String) -> (id: String, text: String)? {
        let ns = line as NSString
        guard let m = footnoteDefinition.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: m.range(at: 1)), ns.substring(from: m.range.upperBound))
    }

    /// Every `[^id]` in a line (UTF-16 ranges): the whole ref, the id, and
    /// whether it is the `[^id]:` that starts a definition line.
    public static func footnoteRanges(in line: String) -> [(whole: NSRange, id: NSRange, isDefinition: Bool)] {
        footnoteRefOrDefinition.matches(in: line, range: NSRange(location: 0, length: (line as NSString).length)).map { m in
            (m.range, m.range(at: 1), m.range.location == 0 && m.range(at: 2).length > 0)
        }
    }

    /// Every footnote definition in a document, by id (a later one wins).
    static func footnotes(_ doc: MarkdownDocument, _ units: [UInt16]) -> [String: String] {
        var result: [String: String] = [:]
        for line in doc.lines {
            if let (id, text) = footnote(String(decoding: units[line.start..<line.end], as: UTF16.self)) { result[id] = text }
        }
        return result
    }

    /// `---`, `***` or `___` (three or more) alone on a paragraph line: a divider.
    public static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        // The editor asks for every paragraph line it styles: most fail at the first character.
        guard let c = t.first, c == "-" || c == "*" || c == "_", t.allSatisfy({ $0 == c }) else { return false }
        return t.count >= 3
    }

    static func listDepth(_ indent: Int) -> Int { indent / 2 }

    // MARK: - Plain text

    /// Plain text (outside the parser's runs), cut at what only the renderers
    /// read: `[text](url)`, bare URLs, `==highlight==` and `[^footnote]` refs.
    enum Span {
        case text(String)
        case link(label: String, url: String)
        case url(String)
        case mark(String)
        /// `raw` is the whole `[^id]`, for an id with no definition.
        case footnote(id: String, raw: String)
    }

    private static let spanTail = #"|(https?://[^\s<>()]+[^\s<>().,;:!?'"])|==([^=]+)==|"# + footnoteRef
    private static let webSpans = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\((https?://[^\s)]+)\)"# + spanTail)
    private static let webAndMailSpans = try! NSRegularExpression(pattern: #"\[([^\]]+)\]\(((?:https?://|mailto:)[^\s)]+)\)"# + spanTail)

    /// `mailto`: whether `[text](mailto:…)` is a link (share pages) or text (print).
    static func spans(_ s: String, mailto: Bool) -> [Span] {
        guard s.contains(where: { $0 == "[" || $0 == "h" || $0 == "=" }) else { return [.text(s)] }
        let ns = s as NSString
        var out: [Span] = []
        var last = 0
        for m in (mailto ? webAndMailSpans : webSpans).matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > last { out.append(.text(ns.substring(with: NSRange(location: last, length: m.range.location - last)))) }
            func g(_ k: Int) -> String? { m.range(at: k).location == NSNotFound ? nil : ns.substring(with: m.range(at: k)) }
            if let label = g(1), let url = g(2) {
                out.append(.link(label: label, url: url))
            } else if let url = g(3) {
                out.append(.url(url))
            } else if let mark = g(4) {
                out.append(.mark(mark))
            } else if let id = g(5) {
                out.append(.footnote(id: id, raw: ns.substring(with: m.range)))
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length { out.append(.text(ns.substring(from: last))) }
        return out
    }
}
