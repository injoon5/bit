import BitKit

/// Both journals make today's note when they start and when the day changes,
/// so there is always a place to write.
struct TodayNote {
    private var made: String?

    /// Called on every journal update.
    mutating func ensure() {
        let today = DailyNotes.today()
        guard made != today else { return }
        made = today
        Task { _ = try? await App.store.dailyPage(today) }
    }

    /// The journal stopped observing: its next start makes sure again.
    mutating func reset() { made = nil }
}
