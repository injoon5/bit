import Foundation

/// One page a page-link property points to (M6-5), stored as the same
/// `[[Title|p:id]]` text a link in a body is. The title is the one it had
/// when linked; lists show each id's current title (`PropValue.display(titles:)`).
public struct PageRef: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    /// `[[Title|p:id]]` (the whole string).
    public init?(markdown s: String) {
        guard let m = s.wholeMatch(of: Self.pattern) else { return nil }
        self.init(id: String(m.output.2), title: String(m.output.1))
    }

    public var markdown: String { PageLink.markdown(id: id, title: title) }

    /// Every `[[Title|p:id]]` in a string, in order.
    public static func all(in s: String) -> [PageRef] {
        s.matches(of: pattern).map { PageRef(id: String($0.output.2), title: String($0.output.1)) }
    }

    nonisolated(unsafe) static let pattern = /\[\[([^\]|\n]*)\|p:([A-Za-z0-9_:.-]+)\]\]/
}

extension PropValue {
    /// Plain text with each linked page's current title (`titles` returns nil
    /// for a page it doesn't know: the stored title then). Other types: `display`.
    public func display(titles: (String) -> String?) -> String {
        guard type == .page else { return display }
        return pageRefs.map { titles($0.id).map { $0.isEmpty ? PageText.untitled : $0 } ?? $0.title }.joined(separator: ", ")
    }
}

// MARK: - Tags (M6-6)

/// A page's tags: its inline `#tags` and the values of a multi-select
/// property named Tags (any case). Matched without case; shown as first written.
public enum PageTags {
    /// Whether a property (by its name) holds the page's tags.
    public static func isTagsProperty(_ name: String) -> Bool { name.lowercased() == "tags" }

    /// The tags in a Tags property's value (a leading `#` dropped).
    public static func values(_ v: PropValue) -> [String] {
        let strings = v.type == .multiSelect ? v.strings : v.display.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return strings.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
    }

    /// The inline tags of a body, in order, once each (any case).
    public static func inline(_ body: String) -> [String] {
        var seen = Set<String>()
        return PageText.index(body).links.filter { $0.kind == .tag && seen.insert($0.target).inserted }.map(\.context)
    }

    /// Every tag of a page: inline first, then the Tags property's (any case, once each).
    /// `names` maps a property key to its name (a row's columns); nil: the key is the name.
    public static func tags(body: String, props: [String: PropValue], names: [String: String]? = nil) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for t in inline(body) where seen.insert(t.lowercased()).inserted { out.append(t) }
        for (key, v) in props.sorted(by: { $0.key < $1.key }) where isTagsProperty(names?[key] ?? key) {
            for t in values(v) where seen.insert(t.lowercased()).inserted { out.append(t) }
        }
        return out
    }
}

/// A tag and how many pages have it (`#` alone in search, M6-6).
public struct TagCount: Sendable, Hashable, Identifiable {
    public var tag: String
    public var count: Int
    public var id: String { tag.lowercased() }
}
