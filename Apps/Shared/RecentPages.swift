import Foundation

/// Recently opened pages on this device (local only, like a browser history).
enum RecentPages {
    private static let key = "BitRecentPages"

    static var ids: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func touch(_ id: String) {
        var list = ids.filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(40)), forKey: key)
    }
}
