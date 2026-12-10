import Foundation
import Testing
@testable import BitKit

/// `@` date completion, on Thursday 2026-12-10.
@Suite struct DateQueryTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()
    var today: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))! }

    func rows(_ q: String) -> [DateQuery.Suggestion] {
        DateQuery.suggestions(for: q, today: today, calendar: calendar, locale: Locale(identifier: "en_US"))
    }
    func first(_ q: String) -> String? { rows(q).first?.iso }
    func labels(_ q: String) -> [String] { rows(q).map(\.label) }

    @Test func empty() {
        let r = rows("")
        // Next week is Monday here: one row per day.
        #expect(r.map(\.label) == ["Today", "Tomorrow", "Saturday", "Sunday", "Monday", "Tuesday", "Wednesday"])
        #expect(r[0].detail == "Thu, Dec 10")
        #expect(r.last?.iso == "2026-12-16")
    }

    @Test func keywords() {
        #expect(labels("t") == ["Today", "Tomorrow"])
        #expect(first("tmrw") == "2026-12-11")
        #expect(first("내일") == "2026-12-11")
        #expect(first("모레") == "2026-12-12")
        #expect(first("yesterday") == "2026-12-09")
    }

    @Test func weekdays() {
        #expect(labels("fri") == ["Friday", "Next Friday", "Last Friday"])
        #expect(rows("fri").map(\.iso) == ["2026-12-11", "2026-12-18", "2026-12-04"])
        // Half typed, with words before it.
        #expect(first("next fr") == "2026-12-18")
        #expect(first("this sun") == "2026-12-13")
        #expect(first("last mon") == "2026-12-07")
        // Korean, with or without spaces, and one syllable.
        #expect(first("다음 주 금요일") == "2026-12-18")
        #expect(first("다음주 금") == "2026-12-18")
        #expect(first("이번 주 금요일") == "2026-12-11")
        #expect(first("금") == "2026-12-11")
        // Today's own weekday: a week from now.
        #expect(first("thursday") == "2026-12-17")
    }

    @Test func periods() {
        #expect(first("next week") == "2026-12-14")
        #expect(first("weekend") == "2026-12-12")
        #expect(first("end of month") == "2026-12-31")
        #expect(first("next month") == "2027-01-01")
        #expect(first("다음 달") == "2027-01-01")
        #expect(first("내년") == "2027-01-01")
    }

    @Test func offsets() {
        #expect(rows("in 3 days").first.map { [$0.label, $0.iso, $0.detail] } == ["In 3 days", "2026-12-13", "Sun, Dec 13"])
        #expect(first("in 3 da") == "2026-12-13")
        #expect(first("+3") == "2026-12-13")
        #expect(first("2w") == "2026-12-24")
        #expect(first("in 2 weeks") == "2026-12-24")
        #expect(first("3 months") == "2027-03-10")
        #expect(first("3 days ago") == "2026-12-07")
        #expect(first("3일 후") == "2026-12-13")
        #expect(first("2주 뒤") == "2026-12-24")
        #expect(first("한 달 후") == "2027-01-10")
        #expect(first("3일 전") == "2026-12-07")
    }

    @Test func dates() {
        // A date typed as a date: the date, then how far away.
        let dec24 = rows("dec 24")
        #expect(dec24.first.map { [$0.label, $0.iso, $0.detail] } == ["Thu, Dec 24", "2026-12-24", "In 2 weeks"])
        // Past this year: next year's, with the year shown.
        #expect(rows("dec 3").first.map { [$0.label, $0.iso] } == ["Fri, Dec 3, 2027", "2027-12-03"])
        #expect(first("3 jan") == "2027-01-03")
        #expect(first("12/25") == "2026-12-25")
        #expect(first("12월 25일") == "2026-12-25")
        #expect(first("dec 3 2025") == "2025-12-03")
        #expect(first("2027/3/1") == "2027-03-01")
        #expect(first("2026-12-31") == "2026-12-31")
        #expect(first("feb 30") == nil)
        #expect(first("december 3rd") == "2027-12-03")
        // A day of the month alone: this month's when it's ahead, else next month's; `15` is also in 15 days.
        #expect(rows("15").map(\.iso) == ["2026-12-15", "2026-12-25"])
        #expect(first("3rd") == "2027-01-03")
        #expect(first("3일") == "2027-01-03")
    }

    @Test func nothing() {
        #expect(rows("alice").isEmpty)
        #expect(rows("x").isEmpty)
    }

    /// What a fresh review found (2026-12-10).
    @Test func reviewFindings() {
        // End of week on a weekend: the coming Friday, not yesterday's.
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9))!
        let onSaturday = DateQuery.suggestions(for: "eow", today: saturday, calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(onSaturday.first?.iso == "2026-12-18")
        #expect(first("eow") == "2026-12-11")
        // `next mon` is Monday, not the start of "next month"; `next w` the nearest phrase.
        #expect(labels("next mon").first == "Next Monday")
        #expect(Set(labels("next mo").prefix(2)) == ["Next Monday", "Next month"])
        #expect(labels("next w").first == "Next week")
        // "ago" / "later" half typed keeps the row.
        #expect(first("3 days a") == "2026-12-07")
        #expect(first("3 days ag") == "2026-12-07")
        #expect(first("in 3 days l") == "2026-12-13")
        // Korean syllables mid-composition (marked text).
        #expect(first("다음 주 ㄱ") == "2026-12-18")
        #expect(first("다음 주 그") == "2026-12-18")
        #expect(first("내") == "2026-12-11")
        #expect(DateQuery.distance(from: "2026-12-10", to: "2028-01-15", calendar: calendar) == "In 1 year")
    }

    /// The `@` trigger takes the longer phrases: up to three spaces, `+` and `,`.
    @Test func trigger() {
        func query(_ text: String) -> String? {
            let ns = text as NSString
            guard case .date(_, let q)? = EditCommands.completionTrigger(text: ns, document: MarkdownDocument(text), caret: ns.length)
            else { return nil }
            return q
        }
        #expect(query("# T\nDue @day after tomorrow") == "day after tomorrow")
        #expect(query("# T\n@다음 주 금요일") == "다음 주 금요일")
        #expect(query("# T\n@+3") == "+3")
        #expect(query("# T\n@dec 3, 2027") == "dec 3, 2027")
        #expect(query("# T\n@one two three four five") == nil)
        #expect(query("# T\nmail@x") == nil)
    }

    @Test func distance() {
        func d(_ iso: String) -> String { DateQuery.distance(from: "2026-12-10", to: iso, calendar: calendar) }
        #expect(d("2026-12-10") == "Today")
        #expect(d("2026-12-11") == "Tomorrow")
        #expect(d("2026-12-15") == "In 5 days")
        #expect(d("2027-02-10") == "In 2 months")
        #expect(d("2026-12-01") == "9 days ago")
    }
}
