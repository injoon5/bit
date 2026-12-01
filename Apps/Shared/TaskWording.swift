import Foundation
import BitKit

/// Tasks' words, one rule for both apps (the second pass's S-4 and S-6: the
/// Mac and the iPhone each had their own).
enum TaskWording {
    static let emptyDetail = "Tasks you write in any page (- [ ]) and dated rows of your collections show up here."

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
