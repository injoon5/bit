import Foundation

/// The calendar view (2-3): a month grid, the days of a month with leading blanks for the first week.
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
