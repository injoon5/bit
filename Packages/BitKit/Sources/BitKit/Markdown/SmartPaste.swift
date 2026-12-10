import Foundation

/// What pasted text becomes when it is more than text. Today: a link to one of the
/// vault's pages becomes a page link. Each rule reads the whole paste and returns
/// the markdown to insert instead, or nil to paste it as it is.
public enum SmartPaste {

    /// How the owner finds a page for a rule: by a share link's slug.
    public struct Lookup {
        public var pageForShareSlug: (String) -> (id: String, title: String)?
        public init(pageForShareSlug: @escaping (String) -> (id: String, title: String)?) {
            self.pageForShareSlug = pageForShareSlug
        }
    }

    /// The markdown to insert for `pasted`, or nil for the plain paste.
    public static func replacement(for pasted: String, lookup: Lookup) -> String? {
        if let slug = shareSlug(in: pasted), let page = lookup.pageForShareSlug(slug) {
            return PageLink.markdown(id: page.id, title: page.title.isEmpty ? PageText.untitled : page.title)
        }
        return nil
    }

    // MARK: - A link over a selection

    /// A web address pasted over selected words: the edit that makes them its link
    /// (`[words](url)`), applied after the plain paste of `pasted` over `selection`, so the
    /// first undo gives back the plain address and the second the words. Nil when the paste
    /// isn't one address, the selection is empty or runs over a line, holds link brackets,
    /// or sits in code, math or an address.
    public static func linkOverSelection(_ pasted: String, text: NSString, document doc: MarkdownDocument,
                                         selection: Range<Int>) -> TextEdit? {
        guard !selection.isEmpty, selection.upperBound <= text.length, let url = webURL(in: pasted) else { return nil }
        let words = text.substring(with: NSRange(location: selection.lowerBound, length: selection.count))
        guard !words.contains(where: \.isNewline), !words.trimmingCharacters(in: .whitespaces).isEmpty,
              !words.contains("["), !words.contains("]"),
              TypingRules.context(text: text, document: doc, at: selection.lowerBound) == .prose,
              TypingRules.context(text: text, document: doc, at: selection.upperBound) == .prose else { return nil }
        // Not inside a link already, a page link, a date, code or math.
        if !doc.lines.isEmpty {
            let line = doc.lines[doc.lineIndex(containing: selection.lowerBound)]
            let taken: InlineStyle = [.url, .link, .date, .code, .math]
            if line.style.runs.contains(where: { !$0.style.isDisjoint(with: taken)
                && ((line.start + $0.range.lowerBound)..<(line.start + $0.range.upperBound)).overlaps(selection) }) { return nil }
        }
        // Spaces the selection took in stay outside the brackets.
        let lead = words.prefix { $0 == " " }.count, trail = words.reversed().prefix { $0 == " " }.count
        let inner = String(words.dropFirst(lead).dropLast(trail))
        let link = "[" + inner + "](" + target(url) + ")"
        let start = selection.lowerBound
        let pastedLength = (url as NSString).length
        let replacement = String(repeating: " ", count: lead) + link + String(repeating: " ", count: trail)
        let end = start + (replacement as NSString).length
        // Replaces the address the plain paste put in (where the selection was).
        return TextEdit(range: start..<(start + pastedLength), replacement: replacement, selection: end..<end)
    }

    /// The paste as one web or mail address (surrounding spaces aside), or nil.
    public static func webURL(in pasted: String) -> String? {
        let t = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(where: \.isWhitespace), let url = URL(string: t),
              let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return url.host()?.isEmpty == false ? t : nil
        case "mailto": return t.count > 7 ? t : nil
        default: return nil
        }
    }

    /// A destination that can't end the link early: unbalanced parentheses are escaped.
    static func target(_ url: String) -> String {
        var depth = 0
        for ch in url {
            if ch == "(" { depth += 1 } else if ch == ")" { depth -= 1; if depth < 0 { break } }
        }
        guard depth != 0 else { return url }
        return url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    /// A page's share link (`https://host/s/<slug>`, what Aa ▸ Share copies): the slug.
    /// The whole paste must be the link (surrounding spaces aside).
    public static func shareSlug(in pasted: String) -> String? {
        let t = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.contains(where: \.isWhitespace), let url = URL(string: t), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host() != nil else { return nil }
        let parts = url.path(percentEncoded: false).split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0] == "s", ShareSetting.isValid(String(parts[1])) else { return nil }
        return String(parts[1])
    }
}
