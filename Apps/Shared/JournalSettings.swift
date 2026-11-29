import Foundation

/// Journal preferences (your answers): the week starts on Monday unless you
/// pick Sunday; the daily template is one click away in Settings too.
enum JournalSettings {
    static let weekStartKey = "BitWeekStart"
    /// `Calendar.firstWeekday` values: Monday (the default) or Sunday.
    static let monday = 2, sunday = 1

    static var firstWeekday: Int {
        UserDefaults.standard.integer(forKey: weekStartKey) == sunday ? sunday : monday
    }

    /// The current calendar with that week start (date pickers).
    static var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        return calendar
    }
}
