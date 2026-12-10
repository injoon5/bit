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

extension TodayNote {
    /// The page a day opens to: today's note, made if it isn't there yet (there is always
    /// a place to write today); any other day as it is or, with no page yet, unsaved
    /// (`Store.dailyDraft`): its first edit makes it, so stepping through days writes nothing.
    static func page(for iso: String) async -> Page? {
        iso == DailyNotes.today() ? try? await App.store.dailyPage(iso) : App.store.dailyDraft(iso)
    }
}
