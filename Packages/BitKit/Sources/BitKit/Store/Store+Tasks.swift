import Foundation
import GRDB

// Tasks (5-3, M5-2): task lines anywhere, and collection rows with a date,
// in the Tasks view, the "Due today" footer and the Today ring.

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

        /// Where a task due on `due` goes on `today`.
        public init(due: String?, today: String) {
            guard let due else { self = .noDate; return }
            self = due < today ? .overdue : due == today ? .today : .upcoming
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

    mutating func add(_ item: TaskItem, today: String) {
        switch Group(due: item.due, today: today) {
        case .overdue: overdue.append(item)
        case .today: self.today.append(item)
        case .upcoming: upcoming.append(item)
        case .noDate: noDate.append(item)
        }
    }
}

extension TaskItem {
    /// Unchecked and due before `today`.
    public func isOverdue(today: String) -> Bool {
        !checked && due.map { $0 < today } == true
    }

    /// A repeating task's rule as a label: "Every week".
    public var repeatsLabel: String? { repeats.map { $0.prefix(1).capitalized + $0.dropFirst() } }
}

extension Store {

    // MARK: - Tasks view

    /// Every open task and dated row (5-3): unchecked task lines anywhere,
    /// and rows of collections with a date column that aren't done.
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
        for (item, mayBeLate) in try datedRows(db) where !item.checked {
            if !mayBeLate, let due = item.due, due < today { continue }
            groups.add(item, today: today)
        }
        for g in [\TaskGroups.overdue, \.today, \.upcoming] {
            groups[keyPath: g].sort { ($0.due ?? "", $0.isRow ? 1 : 0) < ($1.due ?? "", $1.isRow ? 1 : 0) }
        }
        return groups
    }

    /// The Tasks view's groups, kept current (also across midnight).
    @MainActor
    public func observeTasks(_ onChange: @escaping @MainActor (TaskGroups) -> Void) -> StoreObservation {
        observeDaily(reading: [.page, .task], { db, today in try Store.openTasks(today: today, db: db) }, onChange: onChange)
    }

    nonisolated func taskGroups(today: String = DailyNotes.today()) -> TaskGroups {
        (try? pool.read { db in try Self.openTasks(today: today, db: db) }) ?? TaskGroups()
    }

    // MARK: - Agenda

    /// The agenda for a day: tasks due that day anywhere, plus the tasks
    /// written in that day's own note (the Today ring, the "Due today" mirror).
    /// Kept current, also across midnight. With `immediately` false the first
    /// agenda arrives a moment later, fetched off the main thread (a page's
    /// footer: the page draws first).
    @MainActor
    public func observeAgenda(_ iso: String, immediately: Bool = true,
                              _ onChange: @escaping @MainActor ([TaskItem]) -> Void) -> StoreObservation {
        observeDaily(reading: [.page, .task], { db, today in try Store.agenda(iso, today: today, db: db) }, immediately: immediately, onChange: onChange)
    }

    /// Today's agenda (the Today ring and count), the new day's after midnight.
    @MainActor
    public func observeTodaysAgenda(_ onChange: @escaping @MainActor ([TaskItem]) -> Void) -> StoreObservation {
        observeDaily(reading: [.page, .task], { db, today in try Store.agenda(today, today: today, db: db) }, onChange: onChange)
    }

    nonisolated func agenda(_ iso: String, today: String) -> [TaskItem] {
        (try? pool.read { db in try Self.agenda(iso, today: today, db: db) }) ?? []
    }

    /// The agenda (M4 additions): task lines due that day or written in that
    /// day's note; on today, unchecked tasks from earlier days too (overdue);
    /// and collection rows whose date property falls on that day (or, on
    /// today, earlier and not done). Rows come as `TaskItem`s with `line == -1`.
    static func agenda(_ iso: String, today: String, db: Database) throws -> [TaskItem] {
        let dailyId = PageID.daily(iso)
        let isToday = iso == today
        let rows = try Row.fetchAll(db, sql: """
            SELECT \(Self.summaryColumns("p")),
                   t.line, t.text, t.due, t.checked, t.repeats
            FROM task t JOIN page p ON p.id = t.pageId
            WHERE p.trashedAt IS NULL AND p.kind != 'template'
              AND (t.due = ? OR p.id = ? OR (? AND t.due < ? AND t.checked = 0))
            ORDER BY p.id = ? DESC, t.due < ? DESC, p.updatedAt DESC, t.line
            """, arguments: [iso, dailyId, isToday, iso, dailyId, iso])
        var items = try rows.map { row in
            TaskItem(page: try PageSummary(row: row), line: row["line"], text: row["text"], due: row["due"], checked: row["checked"],
                     repeats: row["repeats"])
        }
        // Collection rows with a date (2-10, your call).
        for (item, mayBeLate) in try datedRows(db) {
            guard let d = item.due, d == iso || (isToday && mayBeLate && d < iso && !item.checked) else { continue }
            items.append(item)
        }
        return items
    }

    // MARK: - Collection rows as tasks

    /// Collection rows with a date (the first date column that has a value),
    /// and whether they may be late: only where their collection can mark a
    /// row done. A log's rows (no checkbox, no Done option) never go overdue (M5-2).
    static func datedRows(_ db: Database) throws -> [(TaskItem, mayBeLate: Bool)] {
        var out: [(TaskItem, Bool)] = []
        let collections = try Page.fetchAll(db, sql: "SELECT * FROM page WHERE kind = 'collection' AND trashedAt IS NULL AND schema IS NOT NULL")
        for c in collections {
            let schema = c.schema ?? []
            let dates = schema.filter { $0.type == .date }
            guard !dates.isEmpty else { continue }
            let canBeDone = Self.canMarkDone(schema)
            // A row's summary and properties only (perf audit): decoding whole pages (body, lineage,
            // clocks) cost ~50 µs a row, and the Tasks and agenda observations run this on every write.
            var reader = PropsReader()
            let rows = try Row.fetchCursor(db, sql: """
                SELECT \(PageSummary.columns), props FROM page WHERE parentId = ? AND trashedAt IS NULL AND kind IN ('note', 'collection')
                  AND props != '{}'
                """, arguments: [c.id])
            while let row = try rows.next() {
                // The properties first (decoded once per change, `PropsReader`): most rows of a big collection have no date.
                let props = try reader.read(row["id"], json: row["props"])
                guard let d = dates.lazy.compactMap({ props[$0.key]?.coerced(to: .date).string }).first(where: { LineParser.isISODate($0) }) else { continue }
                let summary = try PageSummary(row: row)
                out.append((TaskItem(page: summary, line: -1, text: summary.displayTitle, due: d, checked: isDone(props, schema: schema),
                                     collection: c.displayTitle), canBeDone))
            }
            reader.keep()
        }
        return out
    }

    static let doneWords: Set<String> = ["done", "completed", "complete", "finished", "완료", "끝"]

    static func isDoneWord(_ s: String) -> Bool { doneWords.contains(s.lowercased()) }

    /// The first select column with a Done-like option, and that option.
    static func doneOption(_ schema: [PropDef]) -> (column: PropDef, option: String)? {
        for def in schema where def.type == .select {
            if let option = def.options.first(where: isDoneWord) { return (def, option) }
        }
        return nil
    }

    /// A checkbox column, or a select with a Done-like option.
    static func canMarkDone(_ schema: [PropDef]) -> Bool {
        schema.contains { $0.type == .checkbox } || doneOption(schema) != nil
    }

    /// A row is done if a checkbox of it is checked, or a select says Done.
    static func isDone(_ row: Page, schema: [PropDef]) -> Bool { isDone(row.props, schema: schema) }

    /// The same, for a row's values (a view's Overdue filter, M6-3).
    static func isDone(_ props: [String: PropValue], schema: [PropDef]) -> Bool {
        for def in schema {
            guard let v = props[def.key]?.coerced(to: def.type) else { continue }
            if def.type == .checkbox, v.bool { return true }
            if def.type == .select, isDoneWord(v.display) { return true }
        }
        return false
    }

    /// Marks a collection row done (the Tasks view's checkbox on a row): its
    /// first checkbox column, else a select's Done option. Unchecking clears it.
    public func setRowDone(_ id: String, _ done: Bool) async throws {
        guard let schema = schema(forRow: id) else { return }
        try await modify(id) { page, _ in
            if let box = schema.first(where: { $0.type == .checkbox }) {
                page.props[box.key] = .checkbox(done)
            } else if let (sel, doneOption) = Self.doneOption(schema) {
                if done { page.props[sel.key] = .select(doneOption) }
                else if page.props[sel.key]?.display == doneOption { page.props[sel.key] = .select(sel.options.first { $0 != doneOption } ?? "") }
            }
        }
    }

    /// Moves a task to another day (Tasks ▸ Reschedule): a line's date is
    /// rewritten in its text (`EditCommands.setTaskDate`), a collection row's
    /// date property set (the one it shows by, else its collection's first date column).
    public func reschedule(_ item: TaskItem, to iso: String) async throws {
        if item.isRow {
            guard let schema = schema(forRow: item.page.id) else { return }
            let dates = schema.filter { $0.type == .date }
            try await modify(item.page.id) { page, _ in
                let key = dates.first { page.props[$0.key]?.coerced(to: .date).string.map(LineParser.isISODate) == true }?.key ?? dates.first?.key
                if let key { page.props[key] = .date(iso) }
            }
        } else {
            let line = item.line
            try await modify(item.page.id) { page, tx in
                guard let body = EditCommands.setTaskDate(in: page.body, line: line, to: iso) else { return }
                page.setBody(body, now: tx.now)
            }
        }
    }

    /// Checks a task wherever it lives, or unchecks a checked one: a line is
    /// toggled (a repeating one moves to its next date), a row is marked done
    /// or not.
    /// A task written from Tasks' New Task row: a `- [ ] text` line at the end of a day's note.
    /// Due that day unless the text carries a date of its own (`@2026-12-04`), so it shows under
    /// Today, right where it was typed, and not at the far end under No Date.
    @discardableResult
    public func addTask(_ text: String, on iso: String = DailyNotes.today()) async throws -> Page {
        let text = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let units = Array(("- [ ] " + text).utf16)
        let dated = LineParser.parse(units, state: .normal, isFirstLine: false).0.runs.contains { $0.style.contains(.date) }
        let line = "- [ ] " + text + (dated ? "" : " @\(iso)")
        let day = try await dailyPage(iso)
        return try await modify(day.id) { page, tx in page.setBody(AgentTools.appending(line, to: page.body), now: tx.now) }
    }

    public func toggle(_ item: TaskItem) async throws {
        if item.isRow {
            try await setRowDone(item.page.id, !item.checked)
        } else {
            try await toggleTask(item.page.id, line: item.line)
        }
    }
}
