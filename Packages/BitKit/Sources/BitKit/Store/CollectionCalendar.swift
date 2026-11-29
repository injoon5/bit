import Foundation
import CoreGraphics

/// The calendar view's month (2-3, M5-13): always six full weeks from the
/// week the 1st falls in, the days of the months around included, so the
/// grid never changes height. Days are ISO dates on the Gregorian calendar
/// (`DailyNotes.calendar`), whatever calendar the system uses.
public struct MonthGrid: Sendable, Hashable {
    public struct Day: Sendable, Hashable {
        public var iso: String
        public var inMonth: Bool
    }

    public let year: Int
    public let month: Int
    /// The week's first day (`Calendar.firstWeekday`: 1 = Sunday, 2 = Monday).
    public let firstWeekday: Int
    /// The 42 days shown, week by week.
    public let days: [Day]

    public init(year: Int, month: Int, firstWeekday: Int) {
        self.year = year
        self.month = month
        self.firstWeekday = firstWeekday
        let calendar = DailyNotes.calendar
        let first = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)) ?? Date()
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let before = calendar.date(byAdding: .month, value: -1, to: first).flatMap { calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
        let lead = (calendar.component(.weekday, from: first) - firstWeekday + 7) % 7
        let previous = month == 1 ? (year - 1, 12) : (year, month - 1)
        let next = month == 12 ? (year + 1, 1) : (year, month + 1)
        days = (0..<42).map { i in
            let d = i - lead + 1
            if d < 1 { return Day(iso: Self.iso(previous.0, previous.1, before + d), inMonth: false) }
            if d > count { return Day(iso: Self.iso(next.0, next.1, d - count), inMonth: false) }
            return Day(iso: Self.iso(year, month, d), inMonth: true)
        }
    }

    private static func iso(_ y: Int, _ m: Int, _ d: Int) -> String { String(format: "%04d-%02d-%02d", y, m, d) }

    /// The month after (or before, with -1).
    public func adding(months: Int) -> MonthGrid {
        let total = year * 12 + (month - 1) + months
        return MonthGrid(year: total / 12, month: total % 12 + 1, firstWeekday: firstWeekday)
    }

    public static func containing(_ iso: String, firstWeekday: Int) -> MonthGrid {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        return MonthGrid(year: parts.first ?? 2026, month: parts.count > 1 ? parts[1] : 1, firstWeekday: firstWeekday)
    }

    /// The month's 1st.
    public var firstDay: String { Self.iso(year, month, 1) }

    /// Whether `iso` is a day of this month (not of the weeks around it).
    public func contains(_ iso: String) -> Bool { iso.hasPrefix(firstDay.prefix(8)) }

    /// The day a month starts on when it's shown: today if it's in the month, else the 1st.
    public func defaultDay(today: String) -> String { contains(today) ? today : firstDay }

    /// "November 2026", in the system's language.
    public var title: String {
        (DailyNotes.date(fromISO: firstDay) ?? Date()).formatted(.dateTime.month(.wide).year())
    }

    /// A week's day names in column order, from `symbols` (Sunday first, as
    /// `Calendar` gives them; each platform picks its length).
    public func weekdays(_ symbols: [String]) -> [String] {
        (0..<7).map { symbols[($0 + firstWeekday - 1) % 7] }
    }

    /// The grid's one column model (M5-13): column `i`'s leading edge (`i` = 7
    /// is the trailing edge) when seven equal columns share `width`, on a
    /// whole pixel at `scale`.
    public static func columnEdge(_ i: Int, width: CGFloat, scale: CGFloat) -> CGFloat {
        (CGFloat(i) * width / 7 * scale).rounded() / scale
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

    /// A calendar view read as a dated list (a page's calendar block on
    /// iPhone, share pages): the rows by day, earliest first, from the day
    /// `from` on, at most `limit`.
    public static func datedList(_ view: CollectionView, schema: [PropDef], rows: [CollectionRow], from: String? = nil,
                                 limit: Int = .max) -> [(day: String, row: CollectionRow)] {
        let byDay = byDay(view, schema: schema, rows: rows)
        var out: [(day: String, row: CollectionRow)] = []
        for day in byDay.keys.sorted() where from.map({ day >= $0 }) ?? true {
            for row in byDay[day]! {
                guard out.count < limit else { return out }
                out.append((day, row))
            }
        }
        return out
    }
}
