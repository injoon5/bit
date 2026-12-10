import Foundation
import BitKit

/// Recently opened pages on this device (local only, like a browser history).
enum RecentPages {
    private static let key = "BitRecentPages"

    static var ids: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    static func touch(_ id: String) {
        var list = ids.filter { $0 != id }
        list.insert(id, at: 0)
        UserDefaults.standard.set(Array(list.prefix(40)), forKey: key)
        Frecencies.pages.bump(id)
    }
}

/// Frecency on this device (frequency and recency, halved every 28 days): pages opened
/// or linked from `[[`, tags picked in `#`. Completion's tie-break after the fuzzy score.
struct Frecencies {
    private let key: String
    static let pages = Frecencies(key: "BitPageFrecency")
    static let tags = Frecencies(key: "BitTagFrecency")

    var current: Frecency { Frecency(data: UserDefaults.standard.data(forKey: key)) }

    func bump(_ id: String) {
        var f = current
        f.bump(id)
        UserDefaults.standard.set(f.data, forKey: key)
    }
}

/// The slash commands used last on this device, newest first: an empty `/` lists them first.
enum RecentSlash {
    private static let key = "BitRecentSlash"

    static var commands: [SlashCommand] {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(SlashCommand.init(rawValue:))
    }

    static func touch(_ command: SlashCommand) {
        var list = commands.filter { $0 != command }
        list.insert(command, at: 0)
        UserDefaults.standard.set(list.prefix(8).map(\.rawValue), forKey: key)
    }
}
