import UIKit
import BitKit

/// Reschedule (TOP 30 item 13, iPhone): a task line gets a new `@date` in
/// its own text (the first ISO date after `@`, the repeat rule after it
/// kept; added at the end when it has none); a collection row gets the new
/// value in the date column that dates it. Storage stays plain markdown and
/// page fields. Kept in the iPhone app (a Mac counterpart may add its own;
/// fold them into one store method later).
@MainActor
enum TaskReschedule {
    struct Choice {
        var title: String
        var symbol: String
        var iso: String
    }

    /// Today, Tomorrow, Next Week (the next week's first day, as Settings set it).
    static func choices(today: String = DailyNotes.today()) -> [Choice] {
        let cal = JournalSettings.calendar
        var nextWeek = DailyNotes.adding(days: 7, to: today)
        if let d = DailyNotes.date(fromISO: today, calendar: cal),
           let start = cal.dateInterval(of: .weekOfYear, for: d)?.start,
           let next = cal.date(byAdding: .day, value: 7, to: start) {
            nextWeek = DailyNotes.isoDate(next, calendar: cal)
        }
        return [Choice(title: "Today", symbol: "star", iso: today),
                Choice(title: "Tomorrow", symbol: "sunrise", iso: DailyNotes.adding(days: 1, to: today)),
                Choice(title: "Next Week", symbol: "calendar.badge.clock", iso: nextWeek)]
    }

    static func reschedule(_ task: TaskItem, to iso: String) async {
        do {
            if task.isRow {
                guard let schema = App.store.schema(forRow: task.page.id), let page = App.store.page(task.page.id) else { return }
                let dates = schema.filter { $0.type == .date }
                guard let def = dates.first(where: { page.props[$0.key]?.coerced(to: .date).string.flatMap { DailyNotes.date(fromISO: $0) } != nil })
                        ?? dates.first else { return }
                try await App.store.setProp(task.page.id, key: def.key, .date(iso))
            } else {
                guard let body = App.store.page(task.page.id)?.body,
                      let edited = redated(body, line: task.line, to: iso) else { return }
                try await App.store.updateBody(task.page.id, body: edited)
            }
        } catch {
            Haptics.error()
        }
    }

    /// The body with line `n`'s first `@YYYY-MM-DD` set to `iso` (or ` @iso` added at its end).
    static func redated(_ body: String, line n: Int, to iso: String) -> String? {
        var lines = body.components(separatedBy: "\n")
        guard n >= 0, n < lines.count else { return nil }
        let line = lines[n] as NSString
        let pattern = try! NSRegularExpression(pattern: "@(\\d{4}-\\d{2}-\\d{2})")
        if let m = pattern.matches(in: lines[n], range: NSRange(location: 0, length: line.length))
            .first(where: { DailyNotes.date(fromISO: line.substring(with: $0.range(at: 1))) != nil }) {
            lines[n] = line.replacingCharacters(in: m.range(at: 1), with: iso)
        } else {
            let trimmed = lines[n].replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            lines[n] = trimmed + " @" + iso
        }
        return lines.joined(separator: "\n")
    }

    /// The Reschedule submenu (Tasks rows): Today, Tomorrow, Next Week, Pick Date….
    static func menu(for task: TaskItem, from vc: UIViewController) -> UIMenu {
        let today = DailyNotes.today()
        var items: [UIMenuElement] = choices(today: today).filter { $0.iso != task.due }.map { c in
            UIAction(title: c.title, image: UIImage(systemName: c.symbol)) { _ in Task { await reschedule(task, to: c.iso) } }
        }
        items.append(UIAction(title: "Pick Date…", image: UIImage(systemName: "calendar")) { [weak vc] _ in
            pickDate(for: task, from: vc)
        })
        return UIMenu(title: "Reschedule", image: UIImage(systemName: "calendar.badge.clock"), children: items)
    }

    static func pickDate(for task: TaskItem, from vc: UIViewController?) {
        let sheet = DateSheet(iso: task.due) { iso in
            guard let iso else { return }
            Task { await reschedule(task, to: iso) }
        }
        sheet.title = "Reschedule"
        sheet.clearsValue = false
        vc?.presentFitting(sheet)
    }
}
