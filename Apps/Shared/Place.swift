import Foundation

/// Where a window (Mac) or the navigation stack (iPhone) can be: a page, the
/// journal stream or Tasks.
nonisolated enum Place: Hashable, Sendable {
    case page(String)
    case journal
    case tasks

    /// The stored form (window restoration, history): a page id, or
    /// `:journal` / `:tasks`. Unknown `:` ids are nil.
    init?(id: String) {
        switch id {
        case Self.journalId: self = .journal
        case Self.tasksId: self = .tasks
        case _ where id.hasPrefix(":") || id.isEmpty: return nil
        default: self = .page(id)
        }
    }

    var id: String {
        switch self {
        case .page(let id): id
        case .journal: Self.journalId
        case .tasks: Self.tasksId
        }
    }

    var pageId: String? {
        if case .page(let id) = self { id } else { nil }
    }

    private static let journalId = ":journal"
    private static let tasksId = ":tasks"

    /// The journal's and Tasks' name and symbol wherever they are listed or
    /// open (a page has its own title and icon).
    var title: String? {
        switch self {
        case .page: nil
        case .journal: "Journal"
        case .tasks: "Tasks"
        }
    }

    var symbol: String? {
        switch self {
        case .page: nil
        case .journal: "calendar"
        case .tasks: "checklist"
        }
    }

    /// The day a place shows (a daily note, made or unsaved). Handoff and window restoration
    /// send it with the id: a day with no page yet has an id the other side can't open.
    var day: String? {
        guard let id = pageId, let page = App.store.pageOrUnsavedDay(id), page.kind == .daily else { return nil }
        return page.dailyDate
    }

    /// The day `iso` as a place here: its page, or the page it would be, unsaved (`Store.dailyDraft`).
    static func day(_ iso: String) -> Place {
        .page(App.store.dailyDraft(iso).id)
    }

    /// Today's note, as the sidebar, the Library, menus and quick actions name it.
    static let todayTitle = "Today"
    static let todaySymbol = "sun.max"
}
