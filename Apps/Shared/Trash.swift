import Foundation

/// The Trash (Q26): pages are deleted this many days after they are trashed
/// (the launch purge, and what both Trash screens say).
enum Trash {
    static let retentionDays = 30

    static var note: String { "Pages are deleted after \(retentionDays) days." }

    static func daysLeft(trashedAt: Date) -> Int {
        max(0, retentionDays - (Calendar.current.dateComponents([.day], from: trashedAt, to: Date()).day ?? 0))
    }
}
