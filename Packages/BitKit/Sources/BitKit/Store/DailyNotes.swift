import Foundation

/// Daily notes (PLAN §2, D17): one page per day, titled in the system
/// language, created from the editable template.
public enum DailyNotes {

    /// `2026-11-29` in the user's current calendar day.
    public static func isoDate(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(fromISO iso: String, calendar: Calendar = .current) -> Date? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    public static func today(calendar: Calendar = .current) -> String { isoDate(Date(), calendar: calendar) }

    public static func adding(days: Int, to iso: String, calendar: Calendar = .current) -> String {
        guard let d = date(fromISO: iso, calendar: calendar),
              let n = calendar.date(byAdding: .day, value: days, to: d) else { return iso }
        return isoDate(n, calendar: calendar)
    }

    /// "Saturday, November 29" / "11월 29일 토요일" (Q-H: system language).
    public static func title(for iso: String, locale: Locale = .current, calendar: Calendar = .current) -> String {
        guard let d = date(fromISO: iso, calendar: calendar) else { return iso }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        return f.string(from: d)
    }

    /// "Sat, Nov 29" for chips' secondary labels.
    public static func shortLabel(for iso: String, locale: Locale = .current, calendar: Calendar = .current) -> String {
        guard let d = date(fromISO: iso, calendar: calendar) else { return iso }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f.string(from: d)
    }

    /// The template a new vault starts with. The first line is the template's
    /// own title; a daily note takes everything after it.
    public static let defaultTemplate = "# Daily template\n\n"

    /// The body of a new daily note.
    public static func body(for iso: String, template: String?, locale: Locale = .current) -> String {
        let rest = template.flatMap { t in t.firstIndex(of: "\n").map { String(t[t.index(after: $0)...]) } } ?? "\n"
        return "# \(title(for: iso, locale: locale))\n" + rest
    }
}
