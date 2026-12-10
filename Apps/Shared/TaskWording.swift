import Foundation
import BitKit

/// Tasks' words, one rule for both apps (the second pass's S-4 and S-6: the
/// Mac and the iPhone each had their own).
enum TaskWording {
    static let emptyDetail = "Tasks you write in any page (- [ ]) and dated rows of your collections show up here."

    /// A section's header: "Overdue", "Today", "Tomorrow", "Friday", "Later", "No Date".
    static func title(_ section: TaskSection, today: String = DailyNotes.today()) -> String {
        switch section {
        case .overdue: TaskGroups.Group.overdue.title
        case .today: TaskGroups.Group.today.title
        case .day(let iso): DailyNotes.dueWords(iso, today: today)
        case .later: "Later"
        case .noDate: TaskGroups.Group.noDate.title
        }
    }

    /// The day a day's header stands for, quietly after its name: "Dec 12".
    static func detail(_ section: TaskSection, today: String = DailyNotes.today()) -> String? {
        guard let iso = section.day(today: today), let date = DailyNotes.date(fromISO: iso) else { return nil }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Whether a section's rows say their date: a day's header says it for them.
    static func rowsShowDate(_ section: TaskSection) -> Bool { !section.isDay }

    /// Where a task is written, as its row says it: a row's collection, a
    /// page's title. A task in a daily note says nothing when it is due that
    /// very day (its date says it), "Journal" when it is due another day, and
    /// the day itself when it has no date.
    static func source(of task: TaskItem, today: String = DailyNotes.today()) -> String {
        if task.isRow { return task.collection ?? "" }
        guard task.page.kind == .daily, let day = task.page.dailyDate else { return task.page.displayTitle }
        guard let due = task.due else { return DailyNotes.dueWords(day, today: today) }
        return due == day ? "" : Place.journal.title ?? "Journal"
    }
}
