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
