import Foundation
import GRDB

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

/// The journal stream as both apps show it: the days with writing,
/// today, and the days opened this session, newest first; where days are
/// skipped between two shown days, one gap item.
public struct JournalStream: Sendable, Equatable {
    public enum Item: Hashable, Sendable {
        case day(String)
        /// The days strictly between `newer` and `older` (both shown) were skipped.
        case gap(newer: String, older: String)
    }

    /// A gap lists its days to pick from up to a month; past that, a date picker.
    public static let menuLimit = 31

    public private(set) var items: [Item]

    /// `days` newest first, as `Store.observeJournal` gives them. A day opened
    /// with no page yet shows too (an unsaved day, `Store.dailyDraft`).
    public init(days: [JournalDay], today: String, opened: Set<String>) {
        var shown = days.filter { Self.isShown($0, today: today, opened: opened) }.map(\.iso)
        let unsaved = opened.subtracting(days.map(\.iso))
        if !unsaved.isEmpty { shown = (shown + unsaved).sorted(by: >) }
        var items: [Item] = []
        for (i, iso) in shown.enumerated() {
            if i > 0, DailyNotes.adding(days: -1, to: shown[i - 1]) != iso {
                items.append(.gap(newer: shown[i - 1], older: iso))
            }
            items.append(.day(iso))
        }
        self.items = items
    }

    /// Days with nothing written are folded away; today always
    /// stays, and so does a day opened this session.
    public static func isShown(_ day: JournalDay, today: String, opened: Set<String>) -> Bool {
        !day.isBlank || day.iso == today || opened.contains(day.iso)
    }

    /// The days strictly between two days, newest first.
    public static func skipped(newer: String, older: String) -> [String] {
        var out: [String] = []
        var d = DailyNotes.adding(days: -1, to: newer)
        while d > older, out.count < 4000 {
            out.append(d)
            d = DailyNotes.adding(days: -1, to: d)
        }
        return out
    }

    /// A gap marker draws its own hairlines: the day above it has no rule.
    public func isFollowedByGap(_ index: Int) -> Bool {
        guard index + 1 < items.count, case .gap = items[index + 1] else { return false }
        return true
    }
}

extension Store {

    private static let liveDays = "kind = 'daily' AND trashedAt IS NULL AND dailyDate IS NOT NULL"

    /// Every day with a daily note, newest first; today is always there.
    static func journal(today: String, db: Database) throws -> [JournalDay] {
        let templateRest = Self.afterTitle(try templateBody(db) ?? DailyNotes.defaultTemplate)
        let rows = try Row.fetchAll(db, sql: "SELECT id, dailyDate, body FROM page WHERE \(liveDays) ORDER BY dailyDate DESC")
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

    static func afterTitle(_ body: String) -> String {
        PageText.splitTitle(body).rest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The journal stream's days (5-1), kept current (also across midnight).
    /// Cheap: one indexed query, no parsing, so it can follow every save.
    @MainActor
    public func observeJournal(_ onChange: @escaping @MainActor ([JournalDay]) -> Void) -> StoreObservation {
        observeDaily(reading: [.page], { db, today in try Store.journal(today: today, db: db) }, onChange: onChange)
    }

    /// Characters and lines per day, for height guesses before a day is laid out.
    public nonisolated func journalSizes() -> [String: (chars: Int, lines: Int)] {
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT dailyDate, length(body) AS chars, length(body) - length(replace(body, char(10), '')) AS lines
                FROM page WHERE \(Self.liveDays)
                """).map { ($0["dailyDate"] as String, $0["chars"] as Int, $0["lines"] as Int) }
        }) ?? []
        return Dictionary(rows.map { ($0.0, (chars: $0.1, lines: $0.2)) }, uniquingKeysWith: { a, _ in a })
    }

    public nonisolated func journalDays(today: String = DailyNotes.today()) -> [JournalDay] {
        (try? pool.read { db in try Self.journal(today: today, db: db) }) ?? []
    }
}
