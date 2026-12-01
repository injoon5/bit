import Foundation
import BitKit

/// Reschedule's choices, as both Tasks screens offer them: Today, Tomorrow and
/// Next Week (the next week's first day, as Settings ▸ Journal sets it). The
/// move itself is `Store.reschedule`; the platforms only render.
enum Reschedule {
    struct Choice: Equatable {
        var title: String
        var symbol: String
        var iso: String
    }

    static func choices(today: String = DailyNotes.today()) -> [Choice] {
        let cal = JournalSettings.calendar
        var nextWeek = DailyNotes.adding(days: 7, to: today)
        if let d = DailyNotes.date(fromISO: today, calendar: cal),
           let start = cal.dateInterval(of: .weekOfYear, for: d)?.start,
           let next = cal.date(byAdding: .day, value: 7, to: start) {
            nextWeek = DailyNotes.isoDate(next, calendar: cal)
        }
        return [Choice(title: Place.todayTitle, symbol: "star", iso: today),
                Choice(title: "Tomorrow", symbol: "sunrise", iso: DailyNotes.adding(days: 1, to: today)),
                Choice(title: "Next Week", symbol: "calendar.badge.clock", iso: nextWeek)]
    }
}
