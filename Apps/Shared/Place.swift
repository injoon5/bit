import Foundation

/// Where a window (Mac) or the navigation stack (iPhone) can be: a page, the
/// journal stream or Tasks (M5).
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

    /// Today's note, as the sidebar, the Library, menus and quick actions name it.
    static let todayTitle = "Today"
    static let todaySymbol = "sun.max"
}
