import BitKit
import Foundation

/// A date value as people read it (D-26): "Oct 2" in this year, "Oct 2, 2025"
/// otherwise, in the user's language and order (`Date.FormatStyle`). Only what
/// is shown: storage, editing, sorting, filtering and export keep ISO. Both
/// apps' tables, lists, gallery lines and properties grids show dates through it.
public enum ValueDates {
    /// `iso` in words; text that isn't an ISO day comes back as it is.
    public static func words(_ iso: String) -> String {
        let now = Date()
        if now.timeIntervalSince(checked) > 60 {
            checked = now
            let year = DailyNotes.calendar.component(.year, from: now)
            if year != cacheYear { cache.removeAll(); cacheYear = year }
        }
        let year = cacheYear
        if let hit = cache[iso] { return hit }
        guard iso.utf8.count == 10, let p = DailyNotes.parts(ofISO: iso), (1...12).contains(p.month), (1...31).contains(p.day),
              let date = DailyNotes.date(fromISO: iso) else { return iso }
        let style: Date.FormatStyle = p.year == year
            ? .dateTime.month(.abbreviated).day()
            : .dateTime.month(.abbreviated).day().year()
        let text = date.formatted(style)
        if cache.count > 2_000 { cache.removeAll() }
        cache[iso] = text
        return text
    }

    /// A table of thousands of rows shows the same few hundred days again and again.
    private static var cache: [String: String] = [:]
    private static var cacheYear = 0
    /// When the year was last read (a new year empties the cache).
    private static var checked = Date.distantPast
}
