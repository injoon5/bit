import Foundation

/// One view of a collection (table, list, gallery or calendar), with its
/// name, sort, filters and grouping. Stored as part of the collection's
/// `views` field (one JSON array, M4-6); decoding is lenient per element.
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

    /// Whether a row must match every filter or any one of them (M6-3).
    public enum Match: String, Codable, Sendable, CaseIterable {
        case all, any
    }

    /// A filter on one property (or `title`). Which ops fit which type:
    /// `Op.ops(for:)`. A page-link filter's value is a `[[Title|p:id]]`
    /// string; a date's an ISO day.
    public struct Filter: Codable, Sendable, Hashable {
        public enum Op: String, Codable, Sendable, CaseIterable {
            // M4: `is` (for a multi-select: contains), `isNot`, empty, checkbox.
            case `is`, isNot, isEmpty, isNotEmpty, checked, unchecked
            // M6-3.
            case contains, doesNotContain
            case lessThan, greaterThan, lessOrEqual, greaterOrEqual
            case before, after, today, thisWeek, past, next7Days, overdue
        }
        public var key: String
        public var op: Op
        public var value: String?
        public init(key: String, op: Op, value: String? = nil) { self.key = key; self.op = op; self.value = value }
    }

    public var id: String
    /// The view's name (M6-1). A stored list whose views have names is
    /// authoritative; one without (M4, M5) is completed with a view per kind.
    public var name: String?
    public var kind: Kind
    public var sort: Sort?
    public var filters: [Filter]
    public var match: Match
    /// The property key rows are grouped by (a select, multi-select or checkbox; M6-2).
    public var group: String?
    /// Property keys shown (in order); nil = all.
    public var visible: [String]?
    /// A calendar view's date column (2-3); nil = the first date column.
    public var dateKey: String?

    public init(id: String = PropDef.newKey(), name: String? = nil, kind: Kind, sort: Sort? = nil, filters: [Filter] = [],
                match: Match = .all, group: String? = nil, visible: [String]? = nil, dateKey: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sort = sort
        self.filters = filters
        self.match = match
        self.group = group
        self.visible = visible
        self.dateKey = dateKey
    }

    enum CodingKeys: String, CodingKey { case id, name, kind, sort, filters, match, group, visible, dateKey }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .table
        sort = try? c.decodeIfPresent(Sort.self, forKey: .sort)
        // Per filter: one with an op this build doesn't know is skipped on its own.
        filters = ((try? c.decodeIfPresent([Lenient<Filter>].self, forKey: .filters)) ?? []).compactMap(\.value)
        match = (try? c.decodeIfPresent(Match.self, forKey: .match)) ?? .all
        group = try? c.decodeIfPresent(String.self, forKey: .group)
        visible = try? c.decodeIfPresent([String].self, forKey: .visible)
        dateKey = try? c.decodeIfPresent(String.self, forKey: .dateKey)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(sort, forKey: .sort)
        try c.encode(filters, forKey: .filters)
        if match != .all { try c.encode(match, forKey: .match) }
        try c.encodeIfPresent(group, forKey: .group)
        try c.encodeIfPresent(visible, forKey: .visible)
        try c.encodeIfPresent(dateKey, forKey: .dateKey)
    }

    /// What the switcher shows: the name, or the kind's (an M4/M5 view).
    public var title: String { name ?? kind.title }

    /// The default views of a new collection, one of each kind. A default
    /// view's id is its kind's name, so a collection without stored views
    /// (`views` nil, or a kind added later) shows the same ids every time.
    public static var defaults: [CollectionView] {
        Kind.allCases.map { .init(id: $0.rawValue, kind: $0) }
    }

    /// A collection's views. A list with names (M6-1) is as stored: a view
    /// you deleted stays deleted. A list without names (M4, M5) gets one view
    /// of every kind it lacks (the calendar, M5-7), not stored until changed.
    public static func complete(_ views: [CollectionView]?) -> [CollectionView] {
        guard var views, !views.isEmpty else { return defaults }
        if views.contains(where: { $0.name != nil }) { return views }
        for kind in Kind.allCases where !views.contains(where: { $0.kind == kind }) {
            views.append(.init(id: kind.rawValue, kind: kind))
        }
        return views
    }

    /// The view a `bit-view` block names (`view=`): by id, else the first
    /// view of that kind. No name, or one nothing matches: the first table
    /// view, else the first view.
    public static func resolve(_ name: String?, in views: [CollectionView]) -> CollectionView {
        if let name, let v = views.first(where: { $0.id == name }) ?? views.first(where: { $0.kind.rawValue == name }) { return v }
        return views.first { $0.kind == .table } ?? views.first ?? .init(id: Kind.table.rawValue, kind: .table)
    }

    /// The columns this view shows, in schema order (the share page and the apps alike).
    public func columns(_ schema: [PropDef]) -> [PropDef] {
        guard let visible else { return schema }
        return schema.filter { visible.contains($0.key) }
    }

    /// Sorts by `key`; the key it already sorts by again flips the direction.
    public mutating func toggleSort(_ key: String) {
        sort = .init(key: key, descending: sort.map { $0.key == key && !$0.descending } ?? false)
    }
}

/// Decodes an element, or nil when it can't (one bad filter isn't the whole list).
struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

// MARK: - Named views (M6-1)

/// Edits of a collection's view list. Each returns the whole list to store:
/// every view named, so the stored list is authoritative from then on.
public enum CollectionViews {
    /// Every view with a name (its kind's, when it had none).
    public static func named(_ views: [CollectionView]) -> [CollectionView] {
        views.map { v in var v = v; if v.name == nil { v.name = v.kind.title }; return v }
    }

    /// `base`, or `base 2`, `base 3` … whichever no view has (any case).
    public static func uniqueName(_ base: String, in views: [CollectionView]) -> String {
        let taken = Set(views.map { $0.title.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)".lowercased()) { n += 1 }
        return "\(base) \(n)"
    }

    /// New View: one of `kind`, at the end, named after the kind.
    public static func adding(_ kind: CollectionView.Kind, to views: [CollectionView]) -> (views: [CollectionView], view: CollectionView) {
        var all = named(views)
        let view = CollectionView(name: uniqueName(kind.title, in: all), kind: kind)
        all.append(view)
        return (all, view)
    }

    /// Duplicate: a copy right after it, "<name> copy".
    public static func duplicating(_ id: String, in views: [CollectionView]) -> (views: [CollectionView], view: CollectionView)? {
        var all = named(views)
        guard let i = all.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = all[i]
        copy.id = PropDef.newKey()
        copy.name = uniqueName(all[i].title + " copy", in: all)
        all.insert(copy, at: i + 1)
        return (all, copy)
    }

    public static func renaming(_ id: String, to name: String, in views: [CollectionView]) -> [CollectionView] {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = named(views)
        guard !n.isEmpty, let i = all.firstIndex(where: { $0.id == id }) else { return all }
        all[i].name = n
        return all
    }

    /// Delete: never the last view (nil).
    public static func deleting(_ id: String, in views: [CollectionView]) -> [CollectionView]? {
        guard views.count > 1, views.contains(where: { $0.id == id }) else { return nil }
        return named(views).filter { $0.id != id }
    }

    /// Reorder: the view at `from` moves to `to` (an index in the list without it).
    public static func moving(from: Int, to: Int, in views: [CollectionView]) -> [CollectionView] {
        var all = named(views)
        guard all.indices.contains(from) else { return all }
        let v = all.remove(at: from)
        all.insert(v, at: max(0, min(to, all.count)))
        return all
    }
}

// MARK: - Sorting, filtering and grouping (pure; tested)

/// A group of rows in a grouped view (M6-2).
public struct CollectionGroup: Sendable, Hashable, Identifiable {
    /// Stable for folding (per device): `o:<option>`, `none`, `checked`, `unchecked`.
    public var id: String
    /// "In progress", "No Status", "Checked".
    public var title: String
    /// What New in this group starts a row with under the group's key; nil:
    /// no value (the "No …" group, Unchecked).
    public var value: PropValue?
    public var rows: [CollectionRow]
}

public enum CollectionQuery {
    /// What filters evaluate against: today and the week's first day
    /// (Settings ▸ Journal; `Calendar.firstWeekday`, 2 = Monday).
    public struct Day: Sendable, Hashable {
        public var today: String
        public var firstWeekday: Int
        public init(today: String = DailyNotes.today(), firstWeekday: Int = 2) { self.today = today; self.firstWeekday = firstWeekday }
    }

    /// A new row's starting values (M4-6): the filters' values, so it stays
    /// visible (an `is` value, a checked box, today), only when the view
    /// matches all of them; from a calendar day (`dated`), that date in the
    /// calendar's date column; in a group (M6-2), the group's value.
    public static func newRowProps(_ view: CollectionView, schema: [PropDef], dated iso: String?, group: CollectionGroup? = nil,
                                   day: Day = Day()) -> [String: PropValue] {
        var props: [String: PropValue] = [:]
        if view.match == .all {
            for f in view.filters {
                guard let def = schema.first(where: { $0.key == f.key }) else { continue }
                switch (f.op, def.type) {
                case (.checked, _): props[def.key] = .checkbox(true)
                case (.today, .date): props[def.key] = .date(day.today)
                case (.is, .multiSelect), (.contains, .multiSelect):
                    if let v = f.value { props[def.key] = .multi((props[def.key]?.strings ?? []) + [v]) }
                case (.contains, .page):
                    if let v = f.value, let ref = PageRef(markdown: v) { props[def.key] = .pages((props[def.key]?.pageRefs ?? []) + [ref]) }
                case (.is, .text), (.is, .url), (.is, .select), (.is, .date):
                    if let v = f.value { props[def.key] = PropValue(type: def.type, value: .string(v)) }
                case (.is, .number):
                    if let n = f.value.flatMap({ PropValue.text($0).number }) { props[def.key] = .number(n) }
                default: break
                }
            }
        }
        if let iso, let def = calendarDate(view, schema: schema) { props[def.key] = .date(iso) }
        if let group, let key = view.group {
            if let v = group.value { props[key] = v } else { props.removeValue(forKey: key) }
        }
        return props
    }

    /// The rows a view shows, filtered and sorted.
    public static func apply(_ view: CollectionView, schema: [PropDef], rows: [CollectionRow], day: Day = Day()) -> [CollectionRow] {
        let defs = Dictionary(schema.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        // Filters on a column that's gone, or with an op that doesn't fit its type, don't count.
        let filters = view.filters.filter { f in
            f.key == "title" ? Filter.ops(for: nil).contains(f.op) : defs[f.key].map { Filter.ops(for: $0.type).contains(f.op) || legacy(f.op, $0.type) } ?? false
        }
        let canBeDone = Store.canMarkDone(schema)
        let filtered = filters.isEmpty ? rows : rows.filter { row in
            let hit = { (f: CollectionView.Filter) in matches(f, row: row, def: defs[f.key], schema: schema, canBeDone: canBeDone, day: day) }
            return view.match == .all ? filters.allSatisfy(hit) : filters.contains(where: hit)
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

    typealias Filter = CollectionView.Filter

    /// M4's ops on types M6 gives other names (a multi-select's `is` = contains).
    private static func legacy(_ op: Filter.Op, _ type: PropType) -> Bool {
        type == .multiSelect && (op == .is || op == .isNot)
    }

    static func matches(_ f: Filter, row: CollectionRow, def: PropDef?, schema: [PropDef], canBeDone: Bool, day: Day) -> Bool {
        let v: PropValue? = def.map { row.value($0) } ?? (f.key == "title" ? .text(row.title) : nil)
        let type = def?.type ?? .text
        let empty = v?.isEmpty ?? true
        let want = (f.value ?? "").lowercased()
        switch f.op {
        case .isEmpty: return empty
        case .isNotEmpty: return !empty
        case .checked: return v?.bool ?? false
        case .unchecked: return !(v?.bool ?? false)
        default: break
        }
        switch type {
        case .number:
            guard let n = v?.number else { return f.op == .isNot }
            guard let x = f.value.flatMap({ PropValue.text($0).number }) else { return true }
            switch f.op {
            case .is: return n == x
            case .isNot: return n != x
            case .lessThan: return n < x
            case .greaterThan: return n > x
            case .lessOrEqual: return n <= x
            case .greaterOrEqual: return n >= x
            default: return true
            }
        case .date:
            let d = v?.string.map { String($0.prefix(10)) }.flatMap { LineParser.isISODate($0) ? $0 : nil }
            guard let d else { return f.op == .isNot }
            let today = day.today
            switch f.op {
            case .is: return d == f.value
            case .isNot: return d != f.value
            case .before: return f.value.map { d < $0 } ?? true
            case .after: return f.value.map { d > $0 } ?? true
            case .today: return d == today
            case .past: return d < today
            case .next7Days: return d >= today && d <= DailyNotes.adding(days: 7, to: today)
            case .thisWeek:
                let start = weekStart(today, firstWeekday: day.firstWeekday)
                return d >= start && d < DailyNotes.adding(days: 7, to: start)
            case .overdue:
                // M5-2: only where a row can be marked done, and this one isn't.
                return d < today && canBeDone && !Store.isDone(row.props, schema: schema)
            default: return true
            }
        case .multiSelect:
            let has = v?.strings.contains { $0.lowercased() == want } ?? false
            return f.op == .is || f.op == .contains ? has : !has
        case .page:
            let id = f.value.flatMap(PageRef.init(markdown:))?.id ?? f.value ?? ""
            return v?.pageRefs.contains { $0.id == id } ?? false
        default:
            // Text, URL, Title, select (by its shown text, any case).
            let s = (v?.display ?? "").lowercased()
            switch f.op {
            case .is: return s == want
            case .isNot: return s != want
            case .contains: return want.isEmpty || s.contains(want)
            case .doesNotContain: return want.isEmpty || !s.contains(want)
            default: return true
            }
        }
    }

    /// The first day of the week `iso` falls in.
    static func weekStart(_ iso: String, firstWeekday: Int) -> String {
        guard let date = DailyNotes.date(fromISO: iso) else { return iso }
        let weekday = DailyNotes.calendar.component(.weekday, from: date)
        return DailyNotes.adding(days: -((weekday - firstWeekday + 7) % 7), to: iso)
    }

    // MARK: Grouping (M6-2)

    /// Whether rows can be grouped by `def`.
    public static func canGroup(by def: PropDef) -> Bool { def.type.hasOptions || def.type == .checkbox }

    /// The view's group column, if it has one that can group.
    public static func groupDef(_ view: CollectionView, schema: [PropDef]) -> PropDef? {
        guard let key = view.group, let def = schema.first(where: { $0.key == key }), canGroup(by: def) else { return nil }
        return def
    }

    /// `rows` (filtered and sorted) in groups, or nil when the view isn't
    /// grouped. A select's options in order, then values that aren't options,
    /// then "No <Property>"; a multi-select row is in each of its groups; a
    /// checkbox gives Checked, Unchecked. Empty groups are left out. Order
    /// within a group is the rows' order. The calendar ignores grouping.
    public static func groups(_ view: CollectionView, schema: [PropDef], rows: [CollectionRow]) -> [CollectionGroup]? {
        guard view.kind != .calendar, let def = groupDef(view, schema: schema) else { return nil }
        if def.type == .checkbox {
            let checked = rows.filter { $0.value(def)?.bool ?? false }
            let unchecked = rows.filter { !($0.value(def)?.bool ?? false) }
            return [CollectionGroup(id: "checked", title: "Checked", value: .checkbox(true), rows: checked),
                    CollectionGroup(id: "unchecked", title: "Unchecked", value: nil, rows: unchecked)].filter { !$0.rows.isEmpty }
        }
        var byValue: [String: [CollectionRow]] = [:]
        var none: [CollectionRow] = []
        for row in rows {
            let values = row.value(def)?.strings.filter { !$0.isEmpty } ?? []
            if values.isEmpty { none.append(row) }
            for v in Set(values) { byValue[v, default: []].append(row) }
        }
        let extra = byValue.keys.filter { !def.options.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var groups = (def.options + extra).compactMap { option -> CollectionGroup? in
            guard let rows = byValue[option] else { return nil }
            return CollectionGroup(id: "o:" + option, title: option, value: def.type == .multiSelect ? .multi([option]) : .select(option), rows: rows)
        }
        if !none.isEmpty { groups.append(CollectionGroup(id: "none", title: "No \(def.name)", value: nil, rows: none)) }
        return groups
    }

    // MARK: Sorting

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

// MARK: - Filter ops by type (M6-3)

extension CollectionView.Filter.Op {
    /// Whether the op takes a value (`is`, `before` …) or stands alone (`is empty`, `today`).
    public var takesValue: Bool {
        switch self {
        case .isEmpty, .isNotEmpty, .checked, .unchecked, .today, .thisWeek, .past, .next7Days, .overdue: false
        default: true
        }
    }

    /// How the op reads after the property's name ("Status is", "Date is before").
    public func title(for type: PropType?) -> String {
        switch self {
        case .is: type == .number ? "=" : "is"
        case .isNot: type == .number ? "≠" : "is not"
        case .isEmpty: "is empty"
        case .isNotEmpty: "is not empty"
        case .checked: "is checked"
        case .unchecked: "is unchecked"
        case .contains: "contains"
        case .doesNotContain: "does not contain"
        case .lessThan: "<"
        case .greaterThan: ">"
        case .lessOrEqual: "≤"
        case .greaterOrEqual: "≥"
        case .before: "is before"
        case .after: "is after"
        case .today: "is today"
        case .thisWeek: "is this week"
        case .past: "is in the past"
        case .next7Days: "is in the next 7 days"
        case .overdue: "is overdue"
        }
    }
}

extension CollectionView.Filter {
    /// The ops a property of `type` offers (nil: the title), in menu order.
    public static func ops(for type: PropType?) -> [Op] {
        switch type {
        case nil, .text?, .url?: [.contains, .doesNotContain, .is, .isNot, .isEmpty, .isNotEmpty]
        case .number?: [.is, .isNot, .lessThan, .greaterThan, .lessOrEqual, .greaterOrEqual, .isEmpty, .isNotEmpty]
        case .date?: [.is, .before, .after, .today, .thisWeek, .past, .next7Days, .overdue, .isEmpty, .isNotEmpty]
        case .select?: [.is, .isNot, .isEmpty, .isNotEmpty]
        case .multiSelect?: [.contains, .doesNotContain, .isEmpty, .isNotEmpty]
        case .checkbox?: [.checked, .unchecked]
        case .page?: [.contains, .isEmpty, .isNotEmpty]
        }
    }
}
