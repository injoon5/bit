import Foundation
import GRDB

// M5, the daily driver (PLAN §21): the journal stream, the Tasks view,
// the property registry and order, unlinked mentions.

// MARK: - Models

/// One day in the journal stream (5-1).
public struct JournalDay: Sendable, Hashable, Identifiable {
    public var iso: String
    /// The daily page, if that day has one.
    public var pageId: String?
    /// True when the note has nothing past its title and the template's text.
    public var isBlank: Bool
    public var id: String { iso }

    public init(iso: String, pageId: String?, isBlank: Bool) {
        self.iso = iso; self.pageId = pageId; self.isBlank = isBlank
    }
}

/// Open tasks and dated collection rows, grouped (5-3).
public struct TaskGroups: Sendable, Equatable {
    public enum Group: String, Sendable, CaseIterable {
        case overdue, today, upcoming, noDate
        public var title: String {
            switch self {
            case .overdue: "Overdue"
            case .today: "Today"
            case .upcoming: "Upcoming"
            case .noDate: "No Date"
            }
        }
    }

    public var overdue: [TaskItem] = []
    public var today: [TaskItem] = []
    public var upcoming: [TaskItem] = []
    public var noDate: [TaskItem] = []

    public init() {}

    public subscript(group: Group) -> [TaskItem] {
        switch group {
        case .overdue: overdue
        case .today: today
        case .upcoming: upcoming
        case .noDate: noDate
        }
    }

    public var count: Int { overdue.count + today.count + upcoming.count + noDate.count }
    public var isEmpty: Bool { count == 0 }
}

/// A property name used somewhere in the vault (3-1).
public struct PropertyInfo: Sendable, Hashable, Identifiable {
    public var name: String
    public var type: PropType
    /// For select and multi-select: the schema's options first, then values in use.
    public var options: [String]
    /// Pages and collections using it.
    public var uses: Int
    public var id: String { name.lowercased() }
}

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
    public var id: String { "\(source.id):\(line):\(range.lowerBound)" }
}

// MARK: - Journal

extension Store {

    /// Every day with a daily note, newest first; today is always there.
    static func journal(today: String, db: Database) throws -> [JournalDay] {
        let template = try String.fetchOne(db, sql: "SELECT body FROM page WHERE id = ?", arguments: [PageID.dailyTemplate])
            ?? DailyNotes.defaultTemplate
        let templateRest = Self.afterTitle(template)
        let rows = try Row.fetchAll(db, sql: """
            SELECT id, dailyDate, body FROM page
            WHERE kind = 'daily' AND trashedAt IS NULL AND dailyDate IS NOT NULL
            ORDER BY dailyDate DESC
            """)
        var days = rows.map { row -> JournalDay in
            let rest = Self.afterTitle(row["body"])
            return JournalDay(iso: row["dailyDate"], pageId: row["id"], isBlank: rest.isEmpty || rest == templateRest)
        }
        if !days.contains(where: { $0.iso == today }) {
            let i = days.firstIndex { $0.iso < today } ?? days.count
            days.insert(JournalDay(iso: today, pageId: nil, isBlank: true), at: i)
        }
        return days
    }

    /// The text after the first line, trimmed.
    static func afterTitle(_ body: String) -> String {
        guard let nl = body.firstIndex(of: "\n") else { return "" }
        return body[body.index(after: nl)...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The journal stream's days (5-1), kept current. Cheap: one indexed query,
    /// no parsing, so it can follow every save.
    @MainActor
    public func observeJournal(_ onChange: @escaping @MainActor ([JournalDay]) -> Void) -> StoreObservation {
        let observation = ValueObservation.tracking { db in try Store.journal(today: DailyNotes.today(), db: db) }.removeDuplicates()
        let c = observation.start(in: pool, scheduling: .immediate, onError: { print("bit: observation failed: \($0)") }, onChange: onChange)
        return StoreObservation(c)
    }

    /// Characters and lines per day, for height guesses before a day is laid out.
    public nonisolated func journalSizes() -> [String: (chars: Int, lines: Int)] {
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT dailyDate, length(body) AS chars, length(body) - length(replace(body, char(10), '')) AS lines
                FROM page WHERE kind = 'daily' AND trashedAt IS NULL AND dailyDate IS NOT NULL
                """).map { ($0["dailyDate"] as String, $0["chars"] as Int, $0["lines"] as Int) }
        }) ?? []
        return Dictionary(rows.map { ($0.0, (chars: $0.1, lines: $0.2)) }, uniquingKeysWith: { a, _ in a })
    }

    public nonisolated func journalDays(today: String = DailyNotes.today()) -> [JournalDay] {
        (try? pool.read { db in try Self.journal(today: today, db: db) }) ?? []
    }
}

// MARK: - Tasks

extension Store {

    /// Every open task and dated row (5-3): unchecked task lines anywhere,
    /// and rows of collections with a date column that aren't done. Rows of a
    /// collection that can't be marked done (no checkbox, no Done option: a
    /// reading log) only count on and after their day, never as overdue.
    static func openTasks(today: String, db: Database) throws -> TaskGroups {
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(Self.summaryColumns("p")), t.line, t.text, t.due, t.repeats
            FROM task t JOIN page p ON p.id = t.pageId
            WHERE p.trashedAt IS NULL AND p.kind != 'template' AND t.checked = 0
            ORDER BY t.due IS NULL, t.due, p.updatedAt DESC, t.line
            """)
        var groups = TaskGroups()
        for row in rows {
            let item = TaskItem(page: try PageSummary(row: row), line: row["line"], text: row["text"], due: row["due"],
                                checked: false, repeats: row["repeats"])
            groups.add(item, today: today)
        }
        for (item, canBeDone) in try datedRows(db) where !item.checked {
            if !canBeDone, let due = item.due, due < today { continue }
            groups.add(item, today: today)
        }
        for g in [\TaskGroups.overdue, \.today, \.upcoming] {
            groups[keyPath: g].sort { ($0.due ?? "", $0.isRow ? 1 : 0) < ($1.due ?? "", $1.isRow ? 1 : 0) }
        }
        return groups
    }

    /// Collection rows with a date (the first date column that has a value),
    /// and whether their collection can mark a row done.
    static func datedRows(_ db: Database) throws -> [(TaskItem, canBeDone: Bool)] {
        var out: [(TaskItem, Bool)] = []
        let collections = try Page.fetchAll(db, sql: "SELECT * FROM page WHERE kind = 'collection' AND trashedAt IS NULL AND schema IS NOT NULL")
        for c in collections {
            let schema = c.schema ?? []
            let dates = schema.filter { $0.type == .date }
            guard !dates.isEmpty else { continue }
            let canBeDone = Self.canMarkDone(schema)
            for row in try Page.fetchAll(db, sql: "SELECT * FROM page WHERE parentId = ? AND trashedAt IS NULL", arguments: [c.id]) {
                guard let d = dates.lazy.compactMap({ row.props[$0.key]?.coerced(to: .date).string }).first(where: { $0.count == 10 }) else { continue }
                let summary = PageSummary(id: row.id, parentId: row.parentId, sortKey: row.sortKey, kind: row.kind, title: row.title,
                                          icon: row.icon, iconColor: row.iconColor, pinned: row.pinned, dailyDate: row.dailyDate)
                out.append((TaskItem(page: summary, line: -1, text: row.displayTitle, due: d, checked: isDone(row, schema: schema),
                                     collection: c.displayTitle), canBeDone))
            }
        }
        return out
    }

    static let doneWords: Set<String> = ["done", "completed", "complete", "finished", "완료", "끝"]

    /// A checkbox column, or a select with a Done-like option.
    static func canMarkDone(_ schema: [PropDef]) -> Bool {
        schema.contains { $0.type == .checkbox || ($0.type == .select && $0.options.contains { doneWords.contains($0.lowercased()) }) }
    }

    static func summaryColumns(_ alias: String) -> String {
        PageSummary.columns.split(separator: ",").map { "\(alias)." + $0.trimmingCharacters(in: .whitespaces) }.joined(separator: ", ")
    }

    /// The Tasks view's groups, kept current.
    @MainActor
    public func observeTasks(_ onChange: @escaping @MainActor (TaskGroups) -> Void) -> StoreObservation {
        let observation = ValueObservation.tracking { db in try Store.openTasks(today: DailyNotes.today(), db: db) }.removeDuplicates()
        let c = observation.start(in: pool, scheduling: .immediate, onError: { print("bit: observation failed: \($0)") }, onChange: onChange)
        return StoreObservation(c)
    }

    public nonisolated func taskGroups(today: String = DailyNotes.today()) -> TaskGroups {
        (try? pool.read { db in try Self.openTasks(today: today, db: db) }) ?? TaskGroups()
    }

    /// Marks a collection row done (the Tasks view's checkbox on a row): its
    /// first checkbox column, else a select's Done option. Unchecking clears it.
    public func setRowDone(_ id: String, _ done: Bool) async throws {
        guard let schema = schema(forRow: id) else { return }
        try await modify(id) { page, _ in
            if let box = schema.first(where: { $0.type == .checkbox }) {
                page.props[box.key] = .checkbox(done)
            } else if let sel = schema.first(where: { $0.type == .select && $0.options.contains { Self.doneWords.contains($0.lowercased()) } }) {
                let doneOption = sel.options.first { Self.doneWords.contains($0.lowercased()) }!
                if done { page.props[sel.key] = .select(doneOption) }
                else if page.props[sel.key]?.display == doneOption { page.props[sel.key] = .select(sel.options.first { $0 != doneOption } ?? "") }
            }
        }
    }
}

extension TaskGroups {
    mutating func add(_ item: TaskItem, today: String) {
        guard let due = item.due else { noDate.append(item); return }
        if due < today { overdue.append(item) } else if due == today { self.today.append(item) } else { upcoming.append(item) }
    }
}

// MARK: - Property registry and order

extension Store {

    /// Every property name in the vault (3-1): loose pages' properties and
    /// collections' columns, grouped by name (any case). The type is the one
    /// most used; select options are the columns' options, then values in use.
    public nonisolated func propertyRegistry() -> [PropertyInfo] {
        (try? pool.read { db in try Self.registry(db) }) ?? []
    }

    static func registry(_ db: Database) throws -> [PropertyInfo] {
        struct Acc { var name: String; var types: [PropType: Int] = [:]; var options: [String] = []; var uses = 0 }
        var acc: [String: Acc] = [:]
        func note(_ name: String, _ type: PropType, weight: Int = 1, options: [String] = []) {
            let k = name.lowercased()
            var a = acc[k] ?? Acc(name: name)
            a.types[type, default: 0] += weight
            a.uses += 1
            for o in options where !o.isEmpty && !a.options.contains(o) { a.options.append(o) }
            acc[k] = a
        }
        let collections = try Page.fetchAll(db, sql: "SELECT * FROM page WHERE kind = 'collection' AND trashedAt IS NULL")
        var columns: [String: [PropDef]] = [:]
        for c in collections {
            columns[c.id] = c.schema ?? []
            for def in c.schema ?? [] { note(def.name, def.type, weight: 2, options: def.options) }
        }
        let rows = try Row.fetchAll(db, sql: "SELECT parentId, props FROM page WHERE trashedAt IS NULL AND kind != 'template' AND props != '{}'")
        for row in rows {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data((row["props"] as String).utf8)) else { continue }
            if let parent: String = row["parentId"], let schema = columns[parent] {
                // A row: values in use add options to its columns' names.
                for def in schema where def.type == .select || def.type == .multiSelect {
                    guard let v = props[def.key], var a = acc[def.name.lowercased()] else { continue }
                    for o in v.strings where !o.isEmpty && !a.options.contains(o) { a.options.append(o) }
                    acc[def.name.lowercased()] = a
                }
                continue
            }
            for (name, v) in props {
                note(name, v.type, options: v.type == .select || v.type == .multiSelect ? v.strings : [])
            }
        }
        return acc.values.map { a in
            let type = a.types.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .text
            return PropertyInfo(name: a.name, type: type, options: type == .select || type == .multiSelect ? a.options : [], uses: a.uses)
        }.sorted { ($1.uses, $0.name.lowercased()) < ($0.uses, $1.name.lowercased()) }
    }

    /// A loose page's property order (3-2). Keys not in `keys` keep name order after it.
    public func setPropOrder(_ id: String, _ keys: [String]) async throws {
        try await modify(id) { page, _ in
            var seen = Set<String>()
            page.propOrder = keys.filter { page.props[$0] != nil && seen.insert($0).inserted }
        }
    }

    /// Adds a property to a loose page at the end (registry type and options
    /// apply in the UI); a key that exists keeps its value.
    public func addProp(_ id: String, name: String, _ value: PropValue) async throws {
        try await modify(id) { page, _ in
            guard page.props[name] == nil else { return }
            let order = page.orderedPropKeys()
            page.props[name] = value
            page.propOrder = order + [name]
        }
    }
}

extension Page {
    /// A loose page's keys: `propOrder` first, then the rest by name.
    public func orderedPropKeys() -> [String] {
        let order = (propOrder ?? []).filter { props[$0] != nil }
        let rest = props.keys.filter { !order.contains($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return order + rest
    }
}

// MARK: - Unlinked mentions

extension Store {

    /// Where this page's title or aliases appear in other pages as plain text
    /// (4-1): not inside a link, code, math or a date; not on a title line.
    /// Latin names match whole words; Korean names may take a particle after
    /// them (도쿄에서 mentions 도쿄).
    public nonisolated func unlinkedMentions(of id: String, limit: Int = 50) -> [Mention] {
        guard let page = page(id), page.trashedAt == nil, page.kind != .daily, page.kind != .template else { return [] }
        var names = [page.title.trimmingCharacters(in: .whitespaces)]
        names += aliases()[id] ?? []
        names = names.filter { $0.count >= 2 }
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

    static func mentions(of names: [String], in body: String, source: PageSummary) -> [Mention] {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        var out: [Mention] = []
        for (n, line) in doc.lines.enumerated() where !line.style.isTitle && n > 0 {
            switch line.style.block {
            case .code, .codeFence, .math, .mathFence, .mathLine, .image, .tableDelimiter, .tableAttributes, .blank: continue
            default: break
            }
            let lineUnits = Array(units[line.start..<line.end])
            let ns = String(decoding: lineUnits, as: UTF16.self) as NSString
            var blocked = line.style.runs.filter { !$0.style.intersection([.link, .code, .math, .embed, .date, .tag]).isEmpty }.map(\.range)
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
                    let context = PageText.plain(lineUnits, line.style).trimmingCharacters(in: .whitespaces)
                    out.append(Mention(source: source, line: n, context: context, text: ns.substring(with: r), range: range))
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
            let link = Array("[[\(found)|p:\(targetId)]]".utf16)
            let body = String(decoding: units[..<r.lowerBound] + link + units[r.upperBound...], as: UTF16.self)
            page.body = body
            page.title = PageText.title(fromBody: body)
            page.updatedAt = tx.now
        }
    }
}

// MARK: - Calendar view (2-3)

/// A month grid: the days of a month with leading blanks for the first week.
public struct MonthGrid: Sendable, Hashable {
    public var year: Int
    public var month: Int
    /// `nil` for the blanks before the 1st; ISO dates after.
    public var cells: [String?]

    public init(year: Int, month: Int, firstWeekday: Int, calendar base: Calendar = .current) {
        self.year = year
        self.month = month
        var calendar = base
        calendar.firstWeekday = firstWeekday
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)) ?? Date()
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let lead = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        cells = Array(repeating: nil, count: lead) + (1...count).map { String(format: "%04d-%02d-%02d", year, month, $0) }
    }

    /// The month after (or before, with -1).
    public func adding(months: Int, firstWeekday: Int) -> MonthGrid {
        let total = year * 12 + (month - 1) + months
        return MonthGrid(year: total / 12, month: total % 12 + 1, firstWeekday: firstWeekday)
    }

    public static func containing(_ iso: String, firstWeekday: Int) -> MonthGrid {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return MonthGrid(year: parts.first ?? 2026, month: parts.count > 1 ? parts[1] : 1, firstWeekday: firstWeekday)
    }
}

extension CollectionQuery {
    /// The date column a calendar view places rows by: its own, or the first.
    public static func calendarDate(_ view: CollectionView, schema: [PropDef]) -> PropDef? {
        let dates = schema.filter { $0.type == .date }
        return dates.first { $0.key == view.dateKey } ?? dates.first
    }

    /// Rows by day for a calendar view, after the view's filters (and sort, within a day).
    public static func byDay(_ view: CollectionView, schema: [PropDef], rows: [CollectionRow]) -> [String: [CollectionRow]] {
        guard let def = calendarDate(view, schema: schema) else { return [:] }
        var out: [String: [CollectionRow]] = [:]
        for row in apply(view, schema: schema, rows: rows) {
            guard let d = row.value(def)?.string, d.count == 10 else { continue }
            out[d, default: []].append(row)
        }
        return out
    }
}
