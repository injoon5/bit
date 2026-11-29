import Foundation

/// Natural dates for `@` completion (PLAN §16.3): `@today`, `@fri`, `@dec 3`,
/// `@내일`. Whatever is picked is written out as ISO (Q-N).
public enum DateQuery {

    public struct Suggestion: Sendable, Hashable {
        public var label: String
        public var iso: String
        public var detail: String
    }

    public static func suggestions(for raw: String, today: Date = Date(), calendar: Calendar = DailyNotes.calendar,
                                   locale: Locale = .current) -> [Suggestion] {
        let q = raw.lowercased().trimmingCharacters(in: .whitespaces)
        let todayISO = DailyNotes.isoDate(today, calendar: calendar)
        func iso(_ days: Int) -> String { DailyNotes.adding(days: days, to: todayISO, calendar: calendar) }
        func make(_ label: String, _ iso: String) -> Suggestion {
            Suggestion(label: label, iso: iso, detail: DailyNotes.shortLabel(for: iso, locale: locale, calendar: calendar))
        }
        let weekdayToday = calendar.component(.weekday, from: today)   // 1 = Sunday
        func next(_ weekday: Int, skip: Int = 0) -> String {
            var delta = (weekday - weekdayToday + 7) % 7
            if delta == 0 { delta = 7 }
            return iso(delta + 7 * skip)
        }
        func last(_ weekday: Int) -> String {
            var delta = (weekdayToday - weekday + 7) % 7
            if delta == 0 { delta = 7 }
            return iso(-delta)
        }

        let symbols = calendar.weekdaySymbols.map { $0.lowercased() }      // localized
        let english = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let korean = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"]

        if q.isEmpty {
            var out = [make("Today", iso(0)), make("Tomorrow", iso(1)), make("Next week", next(2))]
            for d in 2...6 where !out.contains(where: { $0.iso == iso(d) }) {
                out.append(make(symbols[(weekdayToday - 1 + d) % 7].capitalized, iso(d)))
            }
            return out
        }

        var out: [Suggestion] = []
        let keywords: [(names: [String], label: String, days: Int)] = [
            (["today", "오늘"], "Today", 0), (["tomorrow", "내일"], "Tomorrow", 1),
            (["yesterday", "어제"], "Yesterday", -1), (["모레"], "In 2 days", 2),
        ]
        for k in keywords where k.names.contains(where: { $0.hasPrefix(q) }) {
            out.append(make(k.label, iso(k.days)))
        }
        if "next week".hasPrefix(q) || "다음 주".hasPrefix(q) { out.append(make("Next week", next(2))) }

        for i in 0..<7 {
            let names = [english[i], korean[i], symbols[i]]
            let hit = names.contains { name in
                name.hasPrefix(q) && (q.count >= 2 || name.unicodeScalars.first.map { $0.value > 0x7F } == true)
            }
            guard hit else { continue }
            let label = symbols[i].capitalized
            out.append(make(label, next(i + 1)))
            out.append(make("\(label) after", next(i + 1, skip: 1)))
            out.append(make("Last \(label)", last(i + 1)))
        }

        if let iso = monthDay(q, today: today, calendar: calendar) { out.append(make(DailyNotes.shortLabel(for: iso, locale: locale), iso)) }
        if q.count == 10, DailyNotes.date(fromISO: q, calendar: calendar) != nil, q.split(separator: "-").count == 3 {
            out.append(make(q, q))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.label + $0.iso).inserted }
    }

    /// `dec 3`, `december 3`, `3 dec`, `12/3`, `12월 3일`: the next such day (today counts).
    static func monthDay(_ q: String, today: Date, calendar: Calendar) -> String? {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        var month: Int?
        var day: Int?
        let cleaned = q.replacingOccurrences(of: "월", with: " ").replacingOccurrences(of: "일", with: " ")
            .replacingOccurrences(of: "/", with: " ")
        let tokens = cleaned.split(separator: " ").map(String.init)
        guard tokens.count == 2 else { return nil }
        for t in tokens {
            if let n = Int(t) {
                if q.contains("/") || q.contains("월") {
                    if month == nil { month = n } else { day = n }
                } else { day = n }
            } else if t.count >= 3, let m = months.firstIndex(where: { t.hasPrefix($0) }) {
                month = m + 1
            }
        }
        guard let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        let year = calendar.component(.year, from: today)
        for y in [year, year + 1] {
            guard let d = calendar.date(from: DateComponents(year: y, month: month, day: day, hour: 12)),
                  calendar.component(.day, from: d) == day else { continue }
            let iso = DailyNotes.isoDate(d, calendar: calendar)
            if iso >= DailyNotes.isoDate(today, calendar: calendar) { return iso }
        }
        return nil
    }
}
