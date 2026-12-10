import Foundation

/// Natural dates for `@` completion: `@today`, `@fri`, `@next fri`,
/// `@in 3 days`, `@2w`, `@dec 3`, `@15`, `@내일`, `@다음 주 금요일`, `@3일 후`.
/// Whatever is picked is written out as ISO.
///
/// Phrases match while they're being typed (`@next fr`, `@다음 주 금`), and
/// Korean matches with or without spaces (`다음주` = `다음 주`). One row per
/// day: the first phrase that names a day wins.
public enum DateQuery {

    public struct Suggestion: Sendable, Hashable {
        /// What the row says: the phrase ("Next Friday") or, for a date typed
        /// as a date, the date ("Wed, Dec 24").
        public var label: String
        public var iso: String
        /// The other half: the date for a phrase, how far away for a date ("In 2 weeks").
        public var detail: String
    }

    public static func suggestions(for raw: String, today: Date = Date(), calendar: Calendar = DailyNotes.calendar,
                                   locale: Locale = .current) -> [Suggestion] {
        let q = raw.lowercased().trimmingCharacters(in: .whitespaces)
        let ctx = Context(today: today, calendar: calendar, locale: locale)
        var out: [Suggestion] = []
        if q.isEmpty {
            out = [ctx.phrase("Today", 0), ctx.phrase("Tomorrow", 1)]
            for d in 2...6 { out.append(ctx.phrase(ctx.weekdayName(ctx.weekday(ofOffset: d)), d)) }
            out.append(ctx.phrase("Next week", ctx.nextWeek(weekday: 2)))
            return unique(out)
        }
        // Typed as a date (`dec 3`, `12/3`, `15`, `2026-12-24`): the date leads.
        out += explicitDates(q, ctx)
        out += offsets(q, ctx)
        out += phrases(q, ctx)
        if out.isEmpty, let iso = detected(q, ctx) { out.append(ctx.date(iso)) }
        return unique(out)
    }

    /// Whatever the system's date detector reads in a whole phrase the rows
    /// above don't know (`@noon tomorrow`, `@december 3rd`): only as a last
    /// resort, since it reads nothing half typed and puts `dec 3` in the past.
    /// Days are what `@` writes, so a time in it is dropped.
    private static func detected(_ q: String, _ c: Context) -> String? {
        // A month named (`feb 30`): monthDay already said no; the detector would roll it over to March.
        let words = q.split(whereSeparator: { !$0.isLetter }).map(String.init)
        if words.contains(where: { w in w.count >= 3 && (months + c.calendar.monthSymbols.map { $0.lowercased() }).contains { $0.hasPrefix(w) } }) { return nil }
        guard q.count >= 3, let detector,
              let match = detector.firstMatch(in: q, range: NSRange(q.startIndex..., in: q)),
              // The phrase as a whole, not a date somewhere in other words.
              match.range.length >= (q as NSString).length - 1, let date = match.date else { return nil }
        return DailyNotes.isoDate(date, calendar: c.calendar)
    }

    /// Made once (it compiles its patterns); immutable and Sendable, so one serves every editor.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    private static func unique(_ list: [Suggestion]) -> [Suggestion] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.iso).inserted }
    }

    // MARK: - Context

    struct Context {
        let today: Date
        let calendar: Calendar
        let locale: Locale
        let todayISO: String
        /// 1 = Sunday … 7 = Saturday.
        let weekdayToday: Int

        init(today: Date, calendar: Calendar, locale: Locale) {
            self.today = today
            self.calendar = calendar
            self.locale = locale
            todayISO = DailyNotes.isoDate(today, calendar: calendar)
            weekdayToday = calendar.component(.weekday, from: today)
        }

        func iso(_ days: Int) -> String { DailyNotes.adding(days: days, to: todayISO, calendar: calendar) }
        func weekday(ofOffset days: Int) -> Int { (weekdayToday - 1 + days % 7 + 7) % 7 + 1 }

        /// English weekday names: the rows are English, like the rest of the app.
        func weekdayName(_ weekday: Int) -> String { DateQuery.english[weekday - 1].capitalized }

        /// The next `weekday` after today (a week from today when it is today).
        func next(_ weekday: Int) -> Int {
            let delta = (weekday - weekdayToday + 7) % 7
            return delta == 0 ? 7 : delta
        }
        /// The last `weekday` before today.
        func last(_ weekday: Int) -> Int {
            let delta = (weekdayToday - weekday + 7) % 7
            return -(delta == 0 ? 7 : delta)
        }
        /// `weekday` in this Monday-to-Sunday week (so "this Sunday" is ahead, wherever the week starts).
        func thisWeek(weekday: Int) -> Int { mondayIndex(weekday) - mondayIndex(weekdayToday) }
        func nextWeek(weekday: Int) -> Int { thisWeek(weekday: weekday) + 7 }
        private func mondayIndex(_ weekday: Int) -> Int { (weekday + 5) % 7 }   // Monday 0 … Sunday 6

        /// A phrase row: the phrase, then the date.
        func phrase(_ label: String, _ days: Int) -> Suggestion { phrase(label, iso: iso(days)) }
        func phrase(_ label: String, iso: String) -> Suggestion {
            Suggestion(label: label, iso: iso, detail: DailyNotes.dayLabel(for: iso, today: todayISO, locale: locale))
        }
        /// A date row: the date, then how far away it is.
        func date(_ iso: String) -> Suggestion {
            Suggestion(label: DailyNotes.dayLabel(for: iso, today: todayISO, locale: locale), iso: iso,
                       detail: DateQuery.distance(from: todayISO, to: iso, calendar: calendar))
        }
        func adding(_ component: Calendar.Component, _ n: Int) -> String? {
            guard let base = DailyNotes.date(fromISO: todayISO, calendar: calendar),
                  let d = calendar.date(byAdding: component, value: n, to: base) else { return nil }
            return DailyNotes.isoDate(d, calendar: calendar)
        }
    }

    static let english = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    static let korean = ["일요일", "월요일", "화요일", "수요일", "목요일", "금요일", "토요일"]
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                         "september", "october", "november", "december"]

    /// "Today", "Tomorrow", "In 3 days", "In 2 weeks", "5 days ago": a date's distance, for its row's second line.
    static func distance(from today: String, to iso: String, calendar: Calendar) -> String {
        guard let a = DailyNotes.date(fromISO: today, calendar: calendar), let b = DailyNotes.date(fromISO: iso, calendar: calendar),
              let days = calendar.dateComponents([.day], from: a, to: b).day else { return "" }
        switch days {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default: break
        }
        let n = abs(days)
        let (count, unit): (Int, String) = switch n {
        case ..<14: (n, "day")
        case ..<60: (Int((Double(n) / 7).rounded()), "week")
        case ..<365: (Int((Double(n) / 30.44).rounded()), "month")
        default: (Int((Double(n) / 365.25).rounded()), "year")
        }
        let words = "\(count) \(unit)\(count == 1 ? "" : "s")"
        return days > 0 ? "In \(words)" : "\(words) ago"
    }

    // MARK: - Phrases

    /// A phrase and the words that name it. A word matches when the query,
    /// spaces left out, is the start of it; `short` lets one Latin letter do
    /// (`@t` → Today, Tomorrow).
    private struct Phrase {
        var label: String
        var iso: String?
        var words: [String]
        var short = false
    }

    private static func squash(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }

    private static func phrases(_ q: String, _ c: Context) -> [Suggestion] {
        let (exact, hits) = phraseHits(q, c)
        return (exact + hits).compactMap { p in p.iso.map { c.phrase(p.label, iso: $0) } }
    }

    /// The phrases `q` names: those whose word it is in full, and all it begins (best first).
    private static func phraseHits(_ q: String, _ c: Context) -> (exact: [Phrase], hits: [Phrase]) {
        let key = squash(q)
        guard !key.isEmpty else { return ([], []) }
        // One Latin letter is too little to mean a weekday or a month.
        let oneLetter = key.count == 1 && key.unicodeScalars.allSatisfy { $0.isASCII }
        var list: [Phrase] = [
            Phrase(label: "Today", iso: c.iso(0), words: ["today", "tod", "now", "오늘"], short: true),
            Phrase(label: "Tomorrow", iso: c.iso(1), words: ["tomorrow", "tmr", "tmrw", "내일"], short: true),
            Phrase(label: "Yesterday", iso: c.iso(-1), words: ["yesterday", "어제"], short: true),
            Phrase(label: "In 2 days", iso: c.iso(2), words: ["day after tomorrow", "overmorrow", "모레"]),
            Phrase(label: "In 3 days", iso: c.iso(3), words: ["글피"]),
            Phrase(label: "2 days ago", iso: c.iso(-2), words: ["day before yesterday", "그저께", "그제"]),
            Phrase(label: "Next week", iso: c.iso(c.nextWeek(weekday: 2)), words: ["next week", "다음 주", "담주", "다음 주 월요일"]),
            Phrase(label: "This weekend", iso: c.iso(c.weekdayToday == 1 ? 0 : c.thisWeek(weekday: 7)),
                   words: ["this weekend", "weekend", "이번 주말", "주말"]),
            Phrase(label: "Next weekend", iso: c.iso(c.nextWeek(weekday: 7)), words: ["next weekend", "다음 주말"]),
            Phrase(label: "Last week", iso: c.iso(c.thisWeek(weekday: 2) - 7), words: ["last week", "지난주", "저번 주"]),
            // On a weekend this week's Friday is gone: the coming one.
            Phrase(label: "End of week", iso: c.iso(c.thisWeek(weekday: 6) < 0 ? c.next(6) : c.thisWeek(weekday: 6)),
                   words: ["end of week", "eow", "이번 주 금요일"]),
            Phrase(label: "Next month", iso: firstOfMonth(c, plus: 1), words: ["next month", "다음 달", "다음 달 1일"]),
            Phrase(label: "End of month", iso: endOfMonth(c), words: ["end of month", "eom", "월말", "이번 달 말"]),
            Phrase(label: "Next year", iso: firstOfYear(c, plus: 1), words: ["next year", "내년"]),
        ]
        // Weekdays. A bare name also offers next week's and last week's (`@fri` → Friday, Next Friday, Last Friday).
        var bareWeekday: [Phrase] = []
        for i in 0..<7 {
            let wd = i + 1
            let en = english[i], ko = korean[i], local = c.calendar.weekdaySymbols[i].lowercased()
            let abbrev = String(ko.prefix(1))
            let short = String(en.prefix(3))   // `next mon` names Monday in full, not the start of "next month"
            let name = c.weekdayName(wd)
            let plain = Phrase(label: name, iso: c.iso(c.next(wd)), words: [en, local, ko, abbrev, short])
            let this = Phrase(label: "This \(name)", iso: c.iso(c.thisWeek(weekday: wd)),
                              words: ["this \(en)", "this \(short)", "이번 주 \(ko)", "이번 \(ko)", "이번 주 \(abbrev)"])
            let next = Phrase(label: "Next \(name)", iso: c.iso(c.nextWeek(weekday: wd)),
                              words: ["next \(en)", "next \(short)", "다음 주 \(ko)", "담주 \(ko)", "다음 \(ko)", "다음 주 \(abbrev)"])
            let last = Phrase(label: "Last \(name)", iso: c.iso(c.last(wd)),
                              words: ["last \(en)", "last \(short)", "지난주 \(ko)", "지난 \(ko)", "저번 주 \(ko)", "저번 \(ko)", "지난주 \(abbrev)"])
            list += [this, next, last]
            if matches(key, plain, oneLetter: oneLetter) { bareWeekday += [plain, next, last] }
        }
        // Among phrases only begun, the one closest to done first (`@next w` → Next week, then Next weekend).
        // Measured on a phrase's full first word when that matches, so `next wed` doesn't put Wednesday before week.
        func rest(_ p: Phrase) -> Int {
            let words = p.words.map(squash)
            if let full = words.first, prefix(key, of: full) { return full.count }
            return words.filter { prefix(key, of: $0) }.map(\.count).min() ?? .max
        }
        let begun = list.filter { matches(key, $0, oneLetter: oneLetter) }.enumerated()
            .sorted { (rest($0.element), $0.offset) < (rest($1.element), $1.offset) }.map(\.element)
        let hits = bareWeekday + begun
        // A word typed in full outranks one only begun (`@next mon` → Next Monday, not Next month).
        let exact = hits.filter { p in p.words.contains { squash($0) == key } }
        return (exact, hits)
    }

    /// The day a whole query names, for the journal row in `[[` (`[[today`, `[[fri`, `[[내일`,
    /// `[[dec 18`, `[[3일 후`): a phrase typed in full (a weekday's first three letters do), a
    /// date with its month, or a count with its unit. A word only begun (`[[to`) stays a
    /// title search, and so does a bare number.
    public static func journalDay(for raw: String, today: Date = Date(), calendar: Calendar = DailyNotes.calendar,
                                  locale: Locale = .current) -> Suggestion? {
        let q = raw.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return nil }
        let ctx = Context(today: today, calendar: calendar, locale: locale)
        if LineParser.isISODate(q) || monthDay(q, today: today, calendar: calendar) != nil, let d = explicitDates(q, ctx).first { return d }
        let units = ["day", "days", "week", "weeks", "month", "months", "year", "years", "ago", "later", "후", "뒤", "전"]
        if q.contains(where: { $0.isNumber || "한두세네".contains($0) }), units.contains(where: { q.hasSuffix($0) }), let o = offsets(q, ctx).first {
            return o
        }
        guard let p = phraseHits(q, ctx).exact.first, let iso = p.iso else { return nil }
        // Three Latin letters name a weekday (`fri`), not much else (`tod` may be "Todo").
        let key = squash(q)
        if key.count <= 3, key.unicodeScalars.allSatisfy(\.isASCII), !english.contains(p.label.lowercased()) { return nil }
        return ctx.phrase(p.label, iso: iso)
    }

    private static func matches(_ key: String, _ p: Phrase, oneLetter: Bool) -> Bool {
        guard !oneLetter || p.short else { return false }
        return p.words.contains { prefix(key, of: squash($0)) }
    }

    /// `key` begins `word`, with a Korean syllable still being typed at its
    /// end (marked text): `다음주ㄱ` and `다음주그` both begin `다음주금요일`.
    static func prefix(_ key: String, of word: String) -> Bool {
        if word.hasPrefix(key) { return true }
        let k = Array(key.unicodeScalars), w = Array(word.unicodeScalars)
        guard let last = k.last, w.count >= k.count, w.starts(with: k.dropLast()) else { return false }
        let c = w[k.count - 1]
        if Hangul.initials.contains(last) { return Hangul.choseong(of: c) == last }
        if Hangul.coda(last.value) == 0, let coda = Hangul.coda(c.value) { return c.value - UInt32(coda) == last.value }
        return false
    }

    private static func firstOfMonth(_ c: Context, plus n: Int) -> String? {
        guard let p = DailyNotes.parts(ofISO: c.todayISO) else { return nil }
        let total = p.year * 12 + (p.month - 1) + n
        return DailyNotes.iso(year: total / 12, month: total % 12 + 1, day: 1)
    }

    private static func endOfMonth(_ c: Context) -> String? {
        firstOfMonth(c, plus: 1).map { DailyNotes.adding(days: -1, to: $0, calendar: c.calendar) }
    }

    private static func firstOfYear(_ c: Context, plus n: Int) -> String? {
        DailyNotes.parts(ofISO: c.todayISO).map { DailyNotes.iso(year: $0.year + n, month: 1, day: 1) }
    }

    // MARK: - Offsets

    /// `in 3 days`, `3d`, `+3`, `2w`, `in 2 weeks`, `3 months`, `1y`, `3 days ago`,
    /// `3일 후`, `2주 뒤`, `한 달 후`… A unit can be half typed (`in 3 da`). A bare
    /// number is days.
    static func offsets(_ q: String, _ c: Context) -> [Suggestion] {
        var s = q
        var sign = 1
        if s.hasPrefix("in ") { s.removeFirst(3) }
        if s.hasPrefix("+") { s.removeFirst() }
        if s.hasPrefix("-") { s.removeFirst(); sign = -1 }
        for (suffix, sg) in [("ago", -1), ("전", -1), ("후", 1), ("뒤", 1), ("later", 1)] where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
            sign = sg
            break
        }
        // `3 days a`, `in 3 days l`: "ago" or "later" half typed after the unit.
        if let space = s.lastIndex(of: " ") {
            let word = s[s.index(after: space)...]
            if let sg = [("ago", -1), ("later", 1)].first(where: { $0.0.hasPrefix(word) && !word.isEmpty })?.1,
               s[..<space].contains(where: \.isLetter) {
                s = String(s[..<space])
                sign = sg
            }
        }
        // Korean counted with words: 한 달 후, 두 주 뒤.
        let koreanNumbers = ["한": 1, "두": 2, "세": 3, "네": 4]
        var digits = String(s.prefix { $0.isASCII && $0.isNumber })
        if digits.isEmpty, let (word, n) = koreanNumbers.first(where: { s.hasPrefix($0.key) }) {
            digits = String(n)
            s = String(s.dropFirst(word.count))
        } else {
            s = String(s.dropFirst(digits.count))
        }
        guard let n = Int(digits), n > 0, n <= 999 else { return [] }
        let unitText = s.trimmingCharacters(in: .whitespaces)
        let units: [(Calendar.Component, String, [String])] = [
            (.day, "day", ["days", "일"]),
            (.weekOfYear, "week", ["weeks", "wks", "주", "주일"]),
            (.month, "month", ["months", "mos", "달", "개월"]),
            (.year, "year", ["years", "yrs", "년"]),
        ]
        // A Korean `3일` alone is the 3rd (explicitDates), not in 3 days.
        if !q.contains(where: { "후뒤전".contains($0) }), ["일", "년", "달", "개월"].contains(unitText) { return [] }
        var out: [Suggestion] = []
        for (component, name, words) in units {
            let hit = unitText.isEmpty ? component == .day : words.contains { $0.hasPrefix(unitText) } || unitText == String(name.prefix(1))
            guard hit, let iso = c.adding(component, sign * n) else { continue }
            let words = "\(n) \(name)\(n == 1 ? "" : "s")"
            out.append(c.phrase(sign > 0 ? "In \(words)" : "\(words) ago", iso: iso))
        }
        return out
    }

    // MARK: - Dates

    /// `dec 3`, `december 3 2027`, `3 dec`, `12/3`, `2027/12/3`, `12월 3일`, `15`, `15일`,
    /// `2026-12-24`: the next such day (today counts) unless the year is given.
    static func explicitDates(_ q: String, _ c: Context) -> [Suggestion] {
        if LineParser.isISODate(q), DailyNotes.date(fromISO: q, calendar: c.calendar) != nil { return [c.date(q)] }
        if let iso = monthDay(q, today: c.today, calendar: c.calendar) { return [c.date(iso)] }
        // A day of the month alone: `15`, `15일`, `15th`.
        var s = q
        for suffix in ["일", "st", "nd", "rd", "th"] where s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)); break }
        guard (1...2).contains(s.count), s.allSatisfy({ $0.isASCII && $0.isNumber }), let day = Int(s), (1...31).contains(day),
              let p = DailyNotes.parts(ofISO: c.todayISO) else { return [] }
        for k in 0..<12 {
            let total = p.year * 12 + (p.month - 1) + k
            let iso = DailyNotes.iso(year: total / 12, month: total % 12 + 1, day: day)
            guard DailyNotes.date(fromISO: iso, calendar: c.calendar).map({ DailyNotes.isoDate($0, calendar: c.calendar) }) == iso,
                  iso >= c.todayISO else { continue }
            return [c.date(iso)]
        }
        return []
    }

    /// `dec 3`, `december 3`, `3 dec`, `dec 3 2027`, `12/3`, `2027/12/3`, `12월 3일`, `2027년 12월 3일`:
    /// the next such day (today counts), or that year's when one is given.
    static func monthDay(_ q: String, today: Date, calendar: Calendar) -> String? {
        var month: Int?
        var day: Int?
        var year: Int?
        let numeric = q.contains("/") || q.contains("월")
        let cleaned = q.replacingOccurrences(of: "년", with: " ").replacingOccurrences(of: "월", with: " ")
            .replacingOccurrences(of: "일", with: " ").replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: ",", with: " ")
        let tokens = cleaned.split(separator: " ").map(String.init)
        guard (2...3).contains(tokens.count) else { return nil }
        var numbers: [Int] = []
        let localMonths = calendar.monthSymbols.map { $0.lowercased() }
        for t in tokens {
            var t = t
            for suffix in ["st", "nd", "rd", "th"] where t.count > 2 && t.hasSuffix(suffix) && Int(t.dropLast(2)) != nil { t.removeLast(2) }
            if let n = Int(t) {
                if t.count == 4 { year = n } else { numbers.append(n) }
            } else if t.count >= 3, let m = (months + localMonths).firstIndex(where: { $0.hasPrefix(t) }) {
                guard month == nil else { return nil }
                month = m % 12 + 1
            } else {
                return nil
            }
        }
        if month == nil {
            guard numeric, numbers.count == 2 else { return nil }
            month = numbers[0]
            day = numbers[1]
        } else {
            guard numbers.count == 1 else { return nil }
            day = numbers[0]
        }
        guard let month, let day, (1...12).contains(month), (1...31).contains(day) else { return nil }
        let todayISO = DailyNotes.isoDate(today, calendar: calendar)
        let thisYear = calendar.component(.year, from: today)
        for y in year.map({ [$0] }) ?? [thisYear, thisYear + 1] {
            let iso = DailyNotes.iso(year: y, month: month, day: day)
            // A real day (not Feb 30), and ahead unless the year was given.
            guard let d = DailyNotes.date(fromISO: iso, calendar: calendar), DailyNotes.isoDate(d, calendar: calendar) == iso else { continue }
            if year != nil || iso >= todayISO { return iso }
        }
        return nil
    }
}
