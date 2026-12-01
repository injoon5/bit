import Foundation
import BitKit

/// Tasks' groups as both platforms show them (5-3): a task checked here stays
/// where it was, checked, for a moment after the store has it done, so a tap
/// isn't jarring. A repeating task moves to its next date instead (M5-1): once
/// the store shows it there, it shows there only, never twice.
@MainActor
final class TaskLinger {
    /// (A `var` for screenshots of the ticked state, `-BitShow tasks:tick`.)
    static var duration: Duration = .seconds(1)

    /// The groups to show, in order, without the empty ones.
    private(set) var shown: [(group: TaskGroups.Group, items: [TaskItem])] = []
    /// A checked task left.
    var onChange: (() -> Void)?

    /// A checked task as it was observed, and where it was.
    private struct Entry {
        var item: TaskItem
        var group: TaskGroups.Group
        var index: Int
    }

    private var groups = TaskGroups()
    private var entries: [String: Entry] = [:]

    func update(_ groups: TaskGroups) {
        self.groups = groups
        rebuild()
    }

    func contains(_ id: String) -> Bool { entries[id] != nil }

    /// Checks a task (`Store.toggle`) and keeps it in place a moment.
    func check(_ item: TaskItem) {
        guard entries[item.id] == nil else { return }
        let group = shown.first { $0.items.contains { $0.id == item.id } }
        entries[item.id] = Entry(item: item, group: group?.group ?? TaskGroups.Group(due: item.due, today: DailyNotes.today()),
                                 index: group?.items.firstIndex { $0.id == item.id } ?? 0)
        rebuild()
        Task {
            try? await App.store.toggle(item)
            try? await Task.sleep(for: Self.duration)
            entries[item.id] = nil
            rebuild()
            onChange?()
        }
    }

    func reset() {
        entries = [:]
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
        shown = []
        for g in TaskGroups.Group.allCases {
            // Until the store has it, the observed task is the one checked here.
            var items = groups[g].map { entries[$0.id]?.item == $0 ? checked($0) : $0 }
            // Once the store has it done, its checked copy stays where it was;
            // a repeating one the store moved shows where it moved to.
            for (id, entry) in entries.sorted(by: { $0.value.index < $1.value.index }) where entry.group == g && !observed.contains(id) {
                items.insert(checked(entry.item), at: min(entry.index, items.count))
            }
            if !items.isEmpty { shown.append((g, items)) }
        }
    }
}
