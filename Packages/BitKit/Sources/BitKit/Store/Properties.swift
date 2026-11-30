import Foundation

// MARK: - Properties (M4, D5, Q-E)

/// The property types (PLAN §2; `page` is M6-5's page link).
public enum PropType: String, Codable, Sendable, CaseIterable {
    case text, number, date, select, multiSelect = "multi", checkbox, url, page

    public var title: String {
        switch self {
        case .text: "Text"
        case .number: "Number"
        case .date: "Date"
        case .select: "Select"
        case .multiSelect: "Multi-select"
        case .checkbox: "Checkbox"
        case .url: "URL"
        case .page: "Page Link"
        }
    }

    public var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .number: "number"
        case .date: "calendar"
        case .select: "chevron.down.circle"
        case .multiSelect: "list.bullet"
        case .checkbox: "checkmark.square"
        case .url: "link"
        case .page: "arrow.up.forward.square"
        }
    }

    /// Select and multi-select: a value is picked from options.
    public var hasOptions: Bool { self == .select || self == .multiSelect }
}

/// One property value. It carries its type, so a page outside a collection
/// (no schema) still knows how to show and edit it. Synced per key as the
/// page field `props.<key>` (per-key LWW: each key has its own clock).
/// Stored values: text/date/select/url → string, number → number,
/// checkbox → bool, multi-select → array of strings. Dates are ISO (`2026-12-03`).
public struct PropValue: Codable, Sendable, Hashable {
    public var type: PropType
    public var value: JSONValue

    public init(type: PropType, value: JSONValue) {
        self.type = type
        self.value = value
    }

    public static func text(_ s: String) -> PropValue { .init(type: .text, value: .string(s)) }
    public static func number(_ n: Double) -> PropValue { .init(type: .number, value: .number(n)) }
    public static func date(_ iso: String) -> PropValue { .init(type: .date, value: .string(iso)) }
    public static func select(_ s: String) -> PropValue { .init(type: .select, value: .string(s)) }
    public static func multi(_ a: [String]) -> PropValue { .init(type: .multiSelect, value: .array(a.map(JSONValue.string))) }
    public static func checkbox(_ b: Bool) -> PropValue { .init(type: .checkbox, value: .bool(b)) }
    public static func url(_ s: String) -> PropValue { .init(type: .url, value: .string(s)) }
    /// A page link (M6-5): one `[[Title|p:id]]` string per page.
    public static func pages(_ refs: [PageRef]) -> PropValue { .init(type: .page, value: .array(refs.map { .string($0.markdown) })) }

    /// A page link's pages, in order (strings that aren't links are skipped).
    public var pageRefs: [PageRef] { strings.compactMap(PageRef.init(markdown:)) }

    public var string: String? { if case .string(let s) = value { return s }; return nil }
    public var number: Double? {
        switch value {
        case .number(let n): n
        case .string(let s): Double(s.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }
    public var bool: Bool { if case .bool(let b) = value { return b }; return false }
    public var strings: [String] {
        switch value {
        case .array(let a): a.compactMap { if case .string(let s) = $0 { return s }; return nil }
        case .string(let s): s.isEmpty ? [] : [s]
        default: []
        }
    }

    /// True when there's nothing to show (an empty text, no options).
    public var isEmpty: Bool {
        switch value {
        case .null: true
        case .string(let s): s.isEmpty
        case .array(let a): a.isEmpty
        case .bool(let b): !b
        default: false
        }
    }

    /// The value read as `type` (a schema's type wins over the stored one,
    /// so changing a column's type never rewrites rows).
    public func coerced(to type: PropType) -> PropValue {
        guard type != self.type else { return self }
        switch type {
        case .number: return number.map { .number($0) } ?? .init(type: .number, value: .null)
        case .checkbox:
            switch value {
            case .bool: return .init(type: .checkbox, value: value)
            case .string(let s): return .checkbox(["true", "yes", "1", "x", "✓"].contains(s.lowercased()))
            case .number(let n): return .checkbox(n != 0)
            default: return .checkbox(false)
            }
        case .multiSelect:
            if self.type == .page { return .multi(pageRefs.map(\.title)) }
            return .multi(strings.isEmpty ? display.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : strings)
        case .page:
            // Only what is already a link reads as one (titles resolve at import, M6-7).
            let refs = strings.flatMap(PageRef.all(in:))
            return refs.isEmpty ? .init(type: .page, value: .null) : .pages(refs)
        case .select, .text, .url, .date:
            if type == .select, strings.count > 1 { return .select(strings[0]) }
            return .init(type: type, value: .string(display))
        }
    }

    /// Plain text, as in lists, front matter and share pages.
    public var display: String {
        if type == .page { return pageRefs.map(\.title).joined(separator: ", ") }
        switch value {
        case .null: return ""
        case .string(let s): return s
        case .bool(let b): return b ? "Yes" : "No"
        case .number(let n): return PropValue.format(n)
        case .array: return strings.joined(separator: ", ")
        case .object: return ""
        }
    }

    /// For reading (share pages, lists, cards): numbers grouped (1,800,000).
    public var formatted: String {
        guard type == .number, let n = number else { return display }
        return n.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
    }

    public static func format(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        return String(n)
    }

    /// A property of `type` with nothing in it (a new loose property, an emptied one).
    public static func empty(_ type: PropType) -> PropValue { .init(type: type, value: type == .checkbox ? .bool(false) : .null) }

    /// What clearing a value stores (Q-E): a loose page keeps the property,
    /// typed and empty, since it's still in its grid; a row drops the value.
    public static func cleared(_ type: PropType, onLoosePage: Bool) -> PropValue? { onLoosePage ? .empty(type) : nil }

    /// Text typed into a value's field.
    public enum Parsed: Sendable, Equatable {
        case value(PropValue)
        /// Nothing typed: the value is cleared.
        case empty
        /// Not a number: the field goes back to the old value.
        case invalid
    }

    /// Text typed into a value's field, read as `type`: NFC, trimmed; a
    /// number may have grouping commas; a multi-select's options are comma
    /// separated.
    public static func parse(_ text: String, as type: PropType) -> Parsed {
        let t = PageText.nfc(text).trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .number:
            guard !t.isEmpty else { return .empty }
            return PropValue.text(t).number.map { .value(.number($0)) } ?? .invalid
        case .multiSelect:
            let options = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return options.isEmpty ? .empty : .value(.multi(options))
        case .page:
            guard !t.isEmpty else { return .empty }
            let refs = PageRef.all(in: t)
            return refs.isEmpty ? .invalid : .value(.pages(refs))
        default:
            return t.isEmpty ? .empty : .value(PropValue(type: type, value: .string(t)))
        }
    }

    // Op encoding: `{type, value}` (JSONValue.object).
    public var json: JSONValue { .object(["type": .string(type.rawValue), "value": value]) }

    public init?(json: JSONValue) {
        guard case .object(let o) = json, case .string(let t)? = o["type"], let type = PropType(rawValue: t) else { return nil }
        self.init(type: type, value: o["value"] ?? .null)
    }
}

/// One column of a collection's schema. `key` is stable (rows store values
/// under it), so renaming a property or changing its type never touches rows.
public struct PropDef: Codable, Sendable, Hashable, Identifiable {
    public var key: String
    public var name: String
    public var type: PropType
    /// Choices for select / multi-select, in order.
    public var options: [String]

    public var id: String { key }

    public init(key: String = PropDef.newKey(), name: String, type: PropType, options: [String] = []) {
        self.key = key
        self.name = name
        self.type = type
        self.options = options
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decode(String.self, forKey: .name)
        type = (try? c.decode(PropType.self, forKey: .type)) ?? .text
        options = (try? c.decodeIfPresent([String].self, forKey: .options)) ?? []
    }

    /// A short random key (`k` + 6 base-36 characters).
    public static func newKey() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return "k" + String((0..<6).map { _ in chars.randomElement()! })
    }

    /// A select's or multi-select's menu: its options, then the values it has that aren't options.
    public func choices(_ value: PropValue?) -> [String] {
        var options = self.options
        for v in value?.strings ?? [] where !options.contains(v) { options.append(v) }
        return options
    }

    /// The value after picking `option` from that menu: a multi-select
    /// toggles it (kept in menu order); a select takes it, or clears (nil)
    /// when it was the one chosen.
    public func choosing(_ option: String, in value: PropValue?) -> PropValue? {
        var chosen = Set(value?.strings ?? [])
        guard type == .multiSelect else { return chosen.contains(option) ? nil : .select(option) }
        if chosen.contains(option) { chosen.remove(option) } else { chosen.insert(option) }
        let ordered = choices(value).filter(chosen.contains)
        return ordered.isEmpty ? nil : .multi(ordered)
    }

    /// The value after New Option… adds `option`: a multi-select adds it, a select takes it.
    public func adding(_ option: String, to value: PropValue?) -> PropValue {
        guard type == .multiSelect else { return .select(option) }
        let chosen = Set(value?.strings ?? [])
        return .multi(choices(value).filter(chosen.contains) + [option])
    }
}

/// A row of a collection: one child page, with what the views show.
public struct CollectionRow: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var icon: String?
    public var iconColor: String?
    public var props: [String: PropValue]
    /// The first lines of the body after the title, as plain text.
    public var preview: String
    /// The first image's `blob:` source in the body, for gallery cards.
    public var firstImage: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var sortKey: String

    public var displayTitle: String { title.isEmpty ? PageText.untitled : title }
    /// Rows show the note symbol by default, collections among them too.
    public var symbol: String { icon ?? PageKind.note.defaultSymbol }

    public init(id: String, title: String, icon: String? = nil, iconColor: String? = nil, props: [String: PropValue] = [:], preview: String = "",
                firstImage: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date(), sortKey: String = "") {
        self.id = id; self.title = title; self.icon = icon; self.iconColor = iconColor; self.props = props
        self.preview = preview; self.firstImage = firstImage; self.createdAt = createdAt; self.updatedAt = updatedAt; self.sortKey = sortKey
    }

    /// The value under `def`, read as the schema's type.
    public func value(_ def: PropDef) -> PropValue? { props[def.key]?.coerced(to: def.type) }
}

// MARK: - Share links (M4, D12)

/// A page's share link: `snapshot:<slug>` or `live:<slug>` in the synced
/// `share` field; nil = off.
public struct ShareSetting: Sendable, Hashable {
    public enum Mode: String, Sendable, CaseIterable { case snapshot, live }
    public var mode: Mode
    public var slug: String

    public init(mode: Mode, slug: String) { self.mode = mode; self.slug = slug }

    public init?(_ field: String?) {
        guard let field, let colon = field.firstIndex(of: ":"), let mode = Mode(rawValue: String(field[..<colon])) else { return nil }
        let slug = String(field[field.index(after: colon)...])
        guard Self.isValid(slug) else { return nil }
        self.init(mode: mode, slug: slug)
    }

    public var field: String { "\(mode.rawValue):\(slug)" }

    /// 22 random base-62 characters (~131 bits): unguessable.
    public static func randomSlug() -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        var g = SystemRandomNumberGenerator()
        return String((0..<22).map { _ in chars[Int(g.next(upperBound: UInt64(chars.count)))] })
    }

    /// A slug you set yourself: 3–64 of letters, digits and `-` (M4-n).
    public static func isValid(_ slug: String) -> Bool {
        (3...64).contains(slug.count) && slug.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            && !slug.hasPrefix("-") && !slug.hasSuffix("-")
    }
}

extension Page {
    /// Values for the page's properties grid: with a schema (the parent
    /// collection's), its columns in order, each read as its type (keys the
    /// schema dropped are not shown). A loose page: its own order (3-2), then names.
    public func propertyRows(schema: [PropDef]?) -> [(def: PropDef, value: PropValue?)] {
        if let schema {
            return schema.map { ($0, props[$0.key]?.coerced(to: $0.type)) }
        }
        return orderedPropKeys().map { key in
            (PropDef(key: key, name: key, type: props[key]!.type), props[key])
        }
    }
}
