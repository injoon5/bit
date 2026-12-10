import Foundation
import BitKit
import BitTextKit

/// The vault's own words for spelling (3.13, `VaultWords`): counted off the main thread each
/// time a page opens (only the pages changed since the last count are read again), then handed
/// to every editor, which stop marking them. Memory only: derived data, never synced.
@MainActor
enum VaultWordsService {
    private static var vault: VaultWords?
    private static var running = false
    private static var again = false

    static func refresh() {
        guard App.isOpen else { return }
        guard !running else { again = true; return }
        running = true
        let counter = vault ?? VaultWords(store: App.store)
        vault = counter
        Task {
            let words = await counter.refresh()
            BitTextView.vaultWords = words
            running = false
            if again {
                again = false
                refresh()
            }
        }
    }
}
