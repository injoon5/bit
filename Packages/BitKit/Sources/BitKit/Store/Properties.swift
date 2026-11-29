import Foundation

// MARK: - Properties (M4, D5, Q-E)

/// The seven property types (PLAN §2).
public enum PropType: String, Codable, Sendable, CaseIterable {
    case text, number, date, select, multiSelect = "multi", checkbox, url

    public var title: String {
        switch self {
        case .text: "Text"
        case .number: "Number"
        case .date: "Date"
        case .select: "Select"
        case .multiSelect: "Multi-select"
        case .checkbox: "Checkbox"
        case .url: "URL"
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
        }
    }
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
        case .multiSelect: return .multi(strings.isEmpty ? display.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : strings)
        case .select, .text, .url, .date:
            if type == .select, strings.count > 1 { return .select(strings[0]) }
            return .init(type: type, value: .string(display))
        }
    }

    /// Plain text, as in lists, front matter and share pages.
    public var display: String {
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
}

/// One view of a collection (table, list or gallery), with its sort and filter.
public struct CollectionView: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case table, list, gallery, calendar
        public var title: String { rawValue.capitalized }
        public var symbol: String {
            switch self {
            case .table: "tablecells"
            case .list: "list.bullet"
            case .gallery: "square.grid.2x2"
            case .calendar: "calendar"
            }
        }
    }

    public struct Sort: Codable, Sendable, Hashable {
        /// A property key, or `title` / `created` / `updated`.
        public var key: String
        public var descending: Bool
        public init(key: String, descending: Bool) { self.key = key; self.descending = descending }
    }

    /// A filter on one property: `is` (equals / contains for multi-select),
    /// `isNot`, `isEmpty`, `isNotEmpty`, `checked`, `unchecked`.
    public struct Filter: Codable, Sendable, Hashable {
        public enum Op: String, Codable, Sendable { case `is`, isNot, isEmpty, isNotEmpty, checked, unchecked }
        public var key: String
        public var op: Op
        public var value: String?
        public init(key: String, op: Op, value: String? = nil) { self.key = key; self.op = op; self.value = value }
    }

    public var id: String
    public var kind: Kind
    public var sort: Sort?
    public var filters: [Filter]
    /// Property keys shown (in order); nil = all.
    public var visible: [String]?
    /// A calendar view's date column (2-3); nil = the first date column.
    public var dateKey: String?

    public init(id: String = PropDef.newKey(), kind: Kind, sort: Sort? = nil, filters: [Filter] = [], visible: [String]? = nil,
                dateKey: String? = nil) {
        self.id = id
        self.kind = kind
        self.sort = sort
        self.filters = filters
        self.visible = visible
        self.dateKey = dateKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .table
        sort = try? c.decodeIfPresent(Sort.self, forKey: .sort)
        filters = (try? c.decodeIfPresent([Filter].self, forKey: .filters)) ?? []
        visible = try? c.decodeIfPresent([String].self, forKey: .visible)
        dateKey = try? c.decodeIfPresent(String.self, forKey: .dateKey)
    }

    /// The default views of a new collection.
    public static var defaults: [CollectionView] {
        [.init(kind: .table), .init(kind: .list), .init(kind: .gallery), .init(id: "calendar", kind: .calendar)]
    }

    /// A collection's views with one of every kind: collections made before
    /// a kind existed (the calendar, M5) get a default one, not stored until changed.
    public static func complete(_ views: [CollectionView]?) -> [CollectionView] {
        guard var views, !views.isEmpty else { return defaults }
        for kind in Kind.allCases where !views.contains(where: { $0.kind == kind }) {
            views.append(kind == .calendar ? .init(id: "calendar", kind: .calendar) : .init(id: kind.rawValue, kind: kind))
        }
        return views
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

    public init(id: String, title: String, icon: String? = nil, iconColor: String? = nil, props: [String: PropValue] = [:], preview: String = "",
                firstImage: String? = nil, createdAt: Date = Date(), updatedAt: Date = Date(), sortKey: String = "") {
        self.id = id; self.title = title; self.icon = icon; self.iconColor = iconColor; self.props = props
        self.preview = preview; self.firstImage = firstImage; self.createdAt = createdAt; self.updatedAt = updatedAt; self.sortKey = sortKey
    }

    /// The value under `def`, read as the schema's type.
    public func value(_ def: PropDef) -> PropValue? { props[def.key]?.coerced(to: def.type) }
}

/// Sorting and filtering rows for a view (pure; tested).
public enum CollectionQuery {
    public static func apply(_ view: CollectionView, schema: [PropDef], rows: [CollectionRow]) -> [CollectionRow] {
        let defs = Dictionary(schema.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let filtered = rows.filter { row in
            view.filters.allSatisfy { f in
                guard let def = defs[f.key] else { return true }
                let v = row.value(def)
                switch f.op {
                case .isEmpty: return v?.isEmpty ?? true
                case .isNotEmpty: return !(v?.isEmpty ?? true)
                case .checked: return v?.bool ?? false
                case .unchecked: return !(v?.bool ?? false)
                case .is, .isNot:
                    let want = (f.value ?? "").lowercased()
                    let hit = def.type == .multiSelect ? (v?.strings.contains { $0.lowercased() == want } ?? false)
                                                       : (v?.display.lowercased() ?? "") == want
                    return f.op == .is ? hit : !hit
                }
            }
        }
        guard let sort = view.sort else { return filtered.sorted { ($0.sortKey, $0.id) < ($1.sortKey, $1.id) } }
        return filtered.sorted { a, b in
            let order = compare(a, b, key: sort.key, def: defs[sort.key])
            if order == .orderedSame { return (a.sortKey, a.id) < (b.sortKey, b.id) }
            // Empty values last, both ways.
            if let ea = emptyFirst(a, b, key: sort.key, def: defs[sort.key]) { return ea }
            return sort.descending ? order == .orderedDescending : order == .orderedAscending
        }
    }

    private static func emptyFirst(_ a: CollectionRow, _ b: CollectionRow, key: String, def: PropDef?) -> Bool? {
        guard let def else { return nil }
        let ea = a.value(def)?.isEmpty ?? true, eb = b.value(def)?.isEmpty ?? true
        guard ea != eb, def.type != .checkbox else { return nil }
        return !ea
    }

    static func compare(_ a: CollectionRow, _ b: CollectionRow, key: String, def: PropDef?) -> ComparisonResult {
        switch key {
        case "title": return a.displayTitle.localizedStandardCompare(b.displayTitle)
        case "created": return a.createdAt == b.createdAt ? .orderedSame : a.createdAt < b.createdAt ? .orderedAscending : .orderedDescending
        case "updated": return a.updatedAt == b.updatedAt ? .orderedSame : a.updatedAt < b.updatedAt ? .orderedAscending : .orderedDescending
        default: break
        }
        guard let def else { return .orderedSame }
        let x = a.value(def), y = b.value(def)
        switch def.type {
        case .number:
            let p = x?.number ?? -.infinity, q = y?.number ?? -.infinity
            return p == q ? .orderedSame : p < q ? .orderedAscending : .orderedDescending
        case .checkbox:
            let p = x?.bool ?? false, q = y?.bool ?? false
            return p == q ? .orderedSame : !p ? .orderedAscending : .orderedDescending
        case .select:
            // Option order, like Notion; unknown values after the options.
            let i = def.options.firstIndex(of: x?.display ?? "") ?? Int.max, j = def.options.firstIndex(of: y?.display ?? "") ?? Int.max
            if i != j { return i < j ? .orderedAscending : .orderedDescending }
            return (x?.display ?? "").localizedStandardCompare(y?.display ?? "")
        default:
            return (x?.display ?? "").localizedStandardCompare(y?.display ?? "")
        }
    }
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
