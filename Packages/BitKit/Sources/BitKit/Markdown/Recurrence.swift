import Foundation

/// A repeating task (5-4): `- [ ] Water the plants @2026-12-01 every week`.
/// The rule follows the date: `every day`, `every 2 weeks`, `every month`,
/// `every year`, `every mon`, `every mon, thu`, `every weekday`, and the
/// Korean `매일`, `매주`, `격주`, `매달` / `매월`, `매년`. Checking such a task
/// writes the next date into the same line and leaves it unchecked.
public struct Recurrence: Sendable, Hashable {
    public enum Unit: String, Sendable { case day, week, month, year }

    public var interval: Int
    public var unit: Unit
    /// `Calendar` weekdays (1 = Sunday … 7 = Saturday) for `every mon, thu`; empty otherwise.
    public var weekdays: [Int]

    public init(interval: Int = 1, unit: Unit, weekdays: [Int] = []) {
        self.interval = max(1, interval)
        self.unit = unit
        self.weekdays = weekdays.sorted()
    }

    /// Parses a rule at the start of `text` (after the date), which must begin
    /// with a space. Returns the rule and how many UTF-16 units it covers
    /// (from the space before it), or nil.
    public static func parse(after text: some StringProtocol) -> (Recurrence, length: Int)? {
        let s = String(text)
        guard let first = s.first, first == " " || first == "\t" else { return nil }
        let lead = s.prefix { $0 == " " || $0 == "\t" }.count
        let rest = s.dropFirst(lead)
        let lower = rest.lowercased()

        // Korean: one word.
        let korean: [(String, Recurrence)] = [
            ("매일", .init(unit: .day)), ("매주", .init(unit: .week)), ("격주", .init(interval: 2, unit: .week)),
            ("매달", .init(unit: .month)), ("매월", .init(unit: .month)), ("매년", .init(unit: .year)),
        ]
        for (word, rule) in korean where lower.hasPrefix(word) {
            let after = lower.dropFirst(word.count).first
            if after == nil || !(after!.isLetter || after!.isNumber) {
                return (rule, (String(s.prefix(lead)) + word).utf16.count)
            }
        }

        guard lower.hasPrefix("every ") else { return nil }
        // Tokens after "every": words, numbers, commas.
        var i = lower.index(lower.startIndex, offsetBy: 6)
        var consumed = i          // end of the last token that belongs to the rule
        var number: Int?
        var unit: Unit?
        var days: [Int] = []

        func skipSpaces() { while i < lower.endIndex, lower[i] == " " { i = lower.index(after: i) } }
        func word() -> String {
            let start = i
            while i < lower.endIndex, lower[i].isLetter || lower[i].isNumber { i = lower.index(after: i) }
            return String(lower[start..<i])
        }

        skipSpaces()
        var w = word()
        if let n = Int(w), n > 0, n < 1000 {
            number = n
            skipSpaces()
            w = word()
        }
        if let u = Self.unit(w) {
            unit = u
            consumed = i
        } else if w == "weekday" || w == "weekdays" {
            guard number == nil else { return nil }
            days = [2, 3, 4, 5, 6]
            consumed = i
        } else if let d = Self.weekday(w), number == nil {
            days = [d]
            consumed = i
            // More days: `, thu`, ` and thu`, ` thu`.
            while true {
                let save = i
                skipSpaces()
                if i < lower.endIndex, lower[i] == "," { i = lower.index(after: i); skipSpaces() }
                var next = word()
                if next == "and" { skipSpaces(); next = word() }
                guard let d = Self.weekday(next) else { i = save; break }
                if !days.contains(d) { days.append(d) }
                consumed = i
            }
        } else {
            return nil
        }
        let rule = days.isEmpty ? Recurrence(interval: number ?? 1, unit: unit!) : Recurrence(unit: .week, weekdays: days)
        let length = lead + lower[lower.startIndex..<consumed].utf16.count
        return (rule, length)
    }

    private static func unit(_ w: String) -> Unit? {
        switch w {
        case "day", "days": .day
        case "week", "weeks": .week
        case "month", "months": .month
        case "year", "years": .year
        default: nil
        }
    }

    private static func weekday(_ w: String) -> Int? {
        let names = [["sun", "sunday", "sundays"], ["mon", "monday", "mondays"], ["tue", "tues", "tuesday", "tuesdays"],
                     ["wed", "wednesday", "wednesdays"], ["thu", "thur", "thurs", "thursday", "thursdays"],
                     ["fri", "friday", "fridays"], ["sat", "saturday", "saturdays"]]
        return names.firstIndex { $0.contains(w) }.map { $0 + 1 }
    }

    /// The date after `iso` by this rule, stepping on until it's after `today`
    /// (a weekly task checked three weeks late comes back next week, not
    /// three times in a row).
    public func next(after iso: String, today: String, calendar: Calendar = DailyNotes.calendar) -> String {
        guard var date = DailyNotes.date(fromISO: iso, calendar: calendar) else { return iso }
        var result = iso
        var guardCount = 0
        repeat {
            date = step(date, calendar: calendar)
            result = DailyNotes.isoDate(date, calendar: calendar)
            guardCount += 1
        } while result <= today && guardCount < 10_000
        return result
    }

    private func step(_ date: Date, calendar: Calendar) -> Date {
        if !weekdays.isEmpty {
            var d = date
            for _ in 0..<7 {
                d = calendar.date(byAdding: .day, value: 1, to: d) ?? d
                if weekdays.contains(calendar.component(.weekday, from: d)) { return d }
            }
            return d
        }
        let component: Calendar.Component = switch unit {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year: .year
        }
        return calendar.date(byAdding: component, value: interval, to: date) ?? date
    }

    /// "every week", "every 2 months", "every Mon, Thu" (for lists).
    public var label: String {
        if !weekdays.isEmpty {
            if weekdays == [2, 3, 4, 5, 6] { return "every weekday" }
            let short = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            return "every " + weekdays.map { short[$0 - 1] }.joined(separator: ", ")
        }
        return interval == 1 ? "every \(unit.rawValue)" : "every \(interval) \(unit.rawValue)s"
    }
}
