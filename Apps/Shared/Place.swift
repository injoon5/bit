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
}
