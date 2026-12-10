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
