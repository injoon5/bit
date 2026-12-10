import Foundation
import BitKit

/// Tasks' sections as both platforms show them: a task checked here stays
/// where it was, checked, while you keep ticking: every tick or untick starts
/// one shared pause over, and when it ends every ticked task leaves together
/// (one animated removal). An untick during the pause keeps the task, open.
/// The store has each tick at once. A repeating task moves to its next date
/// instead: once the store shows it there, it shows there only, never twice.
/// Each tick is undoable ("Complete Task").
@MainActor
final class TaskLinger {
    /// The pause after the last tick or untick. (A `var` for screenshots of the ticked state, `-BitShow tasks:tick`.)
    static var duration: Duration = .seconds(2)

    /// Where "Undo Complete Task" goes (the window's on the Mac, `PageUndo.manager` on iPhone).
    var undoManager: (() -> UndoManager?)?

    /// The sections to show, in order, without the empty ones (but see `showsEmptyDays`).
    private(set) var shown: [(section: TaskSection, items: [TaskItem])] = []
    /// While a task is dragged: Today and the coming days show even when empty, as places to drop it.
    var showsEmptyDays = false {
        didSet { if showsEmptyDays != oldValue { rebuild() } }
    }
    /// A checked task left.
    var onChange: (() -> Void)?

    /// A checked task as it was observed, and where it was.
    private struct Entry {
        var item: TaskItem
        var section: TaskSection
        var index: Int
    }

    private var groups = TaskGroups()
    private var entries: [String: Entry] = [:]
    /// Unticked during the pause: shown open where it was until the store has it open again.
    private var reopened: [String: Entry] = [:]
    /// The shared pause; restarted by every tick and untick.
    private var pause: Task<Void, Never>?
    /// Store writes in tap order (an untick never lands before its tick).
    private var lastWrite: Task<Void, Never>?

    func update(_ groups: TaskGroups) {
        self.groups = groups
        var observed = Set<String>()
        for g in TaskGroups.Group.allCases { observed.formUnion(groups[g].map(\.id)) }
        reopened = reopened.filter { !observed.contains($0.key) }
        rebuild()
    }

    func contains(_ id: String) -> Bool { entries[id] != nil }

    /// A tap on a box: ticks an open task, unticks one still lingering.
    func toggle(_ item: TaskItem) {
        if entries[item.id] != nil { uncheck(item.id) } else if !item.checked { check(item) }
    }

    /// Checks a task (`Store.toggle`) and keeps it in place until the pause ends.
    func check(_ item: TaskItem) {
        guard entries[item.id] == nil else { return }
        let section = shown.first { $0.items.contains { $0.id == item.id } }
        var open = item
        open.checked = false
        entries[item.id] = Entry(item: open, section: section?.section ?? TaskSection(due: item.due, today: DailyNotes.today()),
                                 index: section?.items.firstIndex { $0.id == item.id } ?? 0)
        reopened[item.id] = nil
        rebuild()
        write { try await App.store.toggle(open) }
        registerUndo(item.id, name: "Complete Task") { linger in linger.undoCheck(open) }
        restartPause()
    }

    /// Unticks a task during the pause: it stays, open. A repeating one has moved on: it stays done.
    func uncheck(_ id: String) {
        guard let entry = entries[id], entry.item.repeats == nil else { return }
        entries[id] = nil
        reopened[id] = entry
        rebuild()
        var done = entry.item
        done.checked = true
        write { try await App.store.toggle(done) }
        restartPause()
    }

    /// Undo of a tick: unticks it if it still lingers, else opens it again in the store.
    private func undoCheck(_ item: TaskItem) {
        if entries[item.id] != nil {
            uncheck(item.id)
        } else if item.repeats == nil {
            var done = item
            done.checked = true
            write { try await App.store.toggle(done) }
        }
        registerUndo(item.id, name: "Complete Task") { linger in linger.check(item) }
    }

    private func registerUndo(_ id: String, name: String, _ handler: @escaping @MainActor (TaskLinger) -> Void) {
        guard let um = undoManager?() else { return }
        um.registerUndo(withTarget: self) { linger in MainActor.assumeIsolated { handler(linger) } }
        um.setActionName(name)
    }

    private func write(_ change: @escaping @MainActor () async throws -> Void) {
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            try? await change()
        }
    }

    private func restartPause() {
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: Self.duration)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    /// The pause is over (or the screen closed): every ticked task leaves at once.
    private func leave() {
        pause?.cancel()
        pause = nil
        guard !entries.isEmpty else { return }
        entries = [:]
        rebuild()
        onChange?()
    }

    /// Leaving the screen: ticked tasks leave now, not after the pause.
    func flush() { leave() }

    func reset() {
        pause?.cancel()
        pause = nil
        entries = [:]
        reopened = [:]
        rebuild()
    }

    private func rebuild() {
        var observed = Set<String>()
        for g in TaskGroups.Group.allCases { observed.formUnion(groups[g].map(\.id)) }
        func checked(_ item: TaskItem) -> TaskItem {
            var item = item
            item.checked = true
            return item
        }
        let today = DailyNotes.today()
        let bySection = groups.bySection(today: today)
        shown = []
        for s in TaskSection.all(today: today) {
            // Until the store has it, the observed task is the one checked here.
            var items = (bySection[s] ?? []).map { entries[$0.id]?.item == $0 ? checked($0) : $0 }
            // Unticked, before the store has it open again: open, where it was.
            for (id, entry) in reopened.sorted(by: { $0.value.index < $1.value.index }) where entry.section == s && !observed.contains(id) {
                items.insert(entry.item, at: min(entry.index, items.count))
            }
            // Once the store has it done, its checked copy stays where it was;
            // a repeating one the store moved shows where it moved to.
            for (id, entry) in entries.sorted(by: { $0.value.index < $1.value.index }) where entry.section == s && !observed.contains(id) {
                items.insert(checked(entry.item), at: min(entry.index, items.count))
            }
            if !items.isEmpty || (showsEmptyDays && s.isDay) { shown.append((s, items)) }
        }
    }
}
