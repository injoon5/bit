import Foundation

/// Journal preferences (your answers): the week starts on Monday unless you
/// pick Sunday; the daily template is one click away here too.
enum JournalSettings {
    static let weekStartKey = "BitWeekStart"
    /// `Calendar.firstWeekday`: 2 = Monday (the default), 1 = Sunday.
    static var firstWeekday: Int {
        let v = UserDefaults.standard.integer(forKey: weekStartKey)
        return v == 1 ? 1 : 2
    }
    static let openTemplate = Notification.Name("bit.openDailyTemplate")
}
