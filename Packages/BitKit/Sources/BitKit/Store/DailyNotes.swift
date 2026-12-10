import Foundation

/// Daily notes: one page per day, titled in the system
/// language, created from the editable template. Also the app's words for
/// days (titles, labels, due dates, journal gaps).
public enum DailyNotes {

    /// The calendar of ISO dates (`2026-11-29`): Gregorian by definition,
    /// whatever calendar the system uses (a Buddhist or Japanese system
    /// calendar would otherwise write another year), with days that begin and
    /// end in the user's time zone. Names of days are shown in the user's
    /// own calendar and language.
    public static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = .current
        c.timeZone = .current
        return c
    }

    /// `2026-11-29`: the day `date` falls on.
    public static func isoDate(_ date: Date, calendar: Calendar = DailyNotes.calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return iso(year: c.year ?? 0, month: c.month ?? 0, day: c.day ?? 0)
    }

    public static func iso(year: Int, month: Int, day: Int) -> String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// The numbers of an ISO day (not checked against the calendar).
    public static func parts(ofISO iso: String) -> (year: Int, month: Int, day: Int)? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    /// Noon of an ISO day.
    public static func date(fromISO iso: String, calendar: Calendar = DailyNotes.calendar) -> Date? {
        guard let p = parts(ofISO: iso) else { return nil }
        return calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12))
    }

    public static func today(calendar: Calendar = DailyNotes.calendar) -> String { isoDate(Date(), calendar: calendar) }

    public static func adding(days: Int, to iso: String, calendar: Calendar = DailyNotes.calendar) -> String {
        guard let d = date(fromISO: iso, calendar: calendar),
              let n = calendar.date(byAdding: .day, value: days, to: d) else { return iso }
        return isoDate(n, calendar: calendar)
    }

    // MARK: - Words

    /// A day in words for menus and labels: "Saturday, November 29" / "11월 29일 토요일" (the
    /// system language). A daily note's own title is its date, "2026-11-29" (`body(for:template:)`).
    public static func title(for iso: String, locale: Locale = .current, calendar: Calendar = .current) -> String {
        format(iso, locale, calendar) { $0.weekday(.wide).month(.wide).day() }
    }

    /// The titles daily notes were given before they were titled by their date: the day in
    /// words in English, Korean or the system language ("Saturday, November 29"). Only these
    /// are renamed (`Store.retitleDailyNotes`); a title written by hand stays.
    static func wordTitles(for iso: String) -> Set<String> {
        Set([Locale(identifier: "en_US"), Locale(identifier: "ko_KR"), .current].map { title(for: iso, locale: $0) })
    }

    /// "Sat, Nov 29" for chips' secondary labels.
    public static func shortLabel(for iso: String, locale: Locale = .current, calendar: Calendar = .current) -> String {
        format(iso, locale, calendar) { $0.weekday(.abbreviated).month(.abbreviated).day() }
    }

    /// "Sat, Nov 29", with the year when it isn't `today`'s ("Wed, Dec 24, 2025").
    public static func dayLabel(for iso: String, today: String = DailyNotes.today(), locale: Locale = .current) -> String {
        guard iso.prefix(4) != today.prefix(4) else { return shortLabel(for: iso, locale: locale) }
        return format(iso, locale, .current) { $0.weekday(.abbreviated).month(.abbreviated).day().year() }
    }

    /// A task's date in words: Today, Tomorrow, Yesterday, else a short date
    /// (the weekday within the coming week, the year when it isn't this one).
    /// `midSentence`: after other words ("due yesterday"), the relative ones
    /// in lower case.
    public static func dueWords(_ iso: String, today: String = DailyNotes.today(), locale: Locale = .current,
                                midSentence: Bool = false) -> String {
        if iso == today { return midSentence ? "today" : "Today" }
        if iso == adding(days: 1, to: today) { return midSentence ? "tomorrow" : "Tomorrow" }
        if iso == adding(days: -1, to: today) { return midSentence ? "yesterday" : "Yesterday" }
        if iso > today, iso <= adding(days: 6, to: today) { return format(iso, locale, .current) { $0.weekday(.wide) } }
        if iso.prefix(4) == today.prefix(4) { return format(iso, locale, .current) { $0.month(.abbreviated).day() } }
        return format(iso, locale, .current) { $0.month(.abbreviated).day().year() }
    }

    /// The journal's marker for days skipped between two shown days:
    /// "3 days", or the one day's label.
    public static func gapLabel(_ skipped: [String], today: String = DailyNotes.today(), locale: Locale = .current) -> String {
        skipped.count == 1 ? dayLabel(for: skipped[0], today: today, locale: locale) : "\(skipped.count) days"
    }

    private static func format(_ iso: String, _ locale: Locale, _ calendar: Calendar,
                               _ fields: (Date.FormatStyle) -> Date.FormatStyle) -> String {
        guard let d = date(fromISO: iso) else { return iso }
        return d.formatted(fields(Date.FormatStyle(locale: locale, calendar: calendar)))
    }

    // MARK: - Notes

    /// The template a new vault starts with. The first line is the template's
    /// own title; a daily note takes everything after it.
    public static let defaultTemplate = "# Daily template\n\n"

    /// A new daily note: titled by its date ("# 2026-11-29"), then the template after its own title.
    public static func body(for iso: String, template: String?) -> String {
        let rest = template.map { PageText.splitTitle($0).rest } ?? ""
        return "# \(iso)\n" + (rest.isEmpty ? "\n" : rest.dropFirst())
    }
}
