import BitKit
import Foundation

/// Keeps the journal days (and anything under one) and every page titled
/// exactly "English" with its descendants; moves everything else to the Trash
/// the way the app does (a trashed parent takes its subtree with it, nothing is
/// deleted for good). A kept page under a page that goes is moved to the top
/// level first, so it doesn't go with its parent.
enum VaultReset {
    static let keptTitle = "English"

    struct Plan {
        var keep: [PageSummary] = []
        /// Kept pages whose parent goes: moved to the top level first.
        var moves: [PageSummary] = []
        /// The tops of what goes (each trashed with its subtree).
        var trashRoots: [PageSummary] = []
        var trashed: [PageSummary] = []
    }

    static func plan(_ store: Store) -> Plan {
        let all = store.summaries()   // every live page but templates: notes, collections, rows, days, searches
        let live = Set(all.map(\.id))
        var children: [String: [PageSummary]] = [:]
        for p in all { if let parent = p.parentId { children[parent, default: []].append(p) } }
        func subtree(_ p: PageSummary) -> [PageSummary] {
            var out = [p]
            var i = 0
            while i < out.count { out += children[out[i].id] ?? []; i += 1 }
            return out
        }

        let roots = all.filter { $0.kind == .daily || (($0.kind == .note || $0.kind == .collection) && $0.title == keptTitle) }
        var keepIds = Set<String>()
        for r in roots { for p in subtree(r) { keepIds.insert(p.id) } }

        var plan = Plan()
        plan.keep = all.filter { keepIds.contains($0.id) }
        plan.moves = roots.filter { r in r.kind != .daily && r.parentId.map { !keepIds.contains($0) } ?? false }
        plan.trashed = all.filter { !keepIds.contains($0.id) }
        plan.trashRoots = plan.trashed.filter { p in
            guard let parent = p.parentId, live.contains(parent) else { return true }
            return keepIds.contains(parent)   // under a kept page: never, since a kept page keeps its subtree
        }
        return plan
    }

    static func run(_ store: Store, dryRun: Bool) async throws {
        let plan = plan(store)
        let byId = Dictionary(store.summaries().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func path(_ p: PageSummary) -> String {
            var parts = [p.displayTitle]
            var cur = p.parentId
            while let id = cur, let s = byId[id] { parts.insert(s.displayTitle, at: 0); cur = s.parentId }
            return parts.joined(separator: " › ")
        }
        func kinds(_ pages: [PageSummary]) -> String {
            let rows = pages.filter { p in p.parentId.flatMap { byId[$0] }?.kind == .collection }.count
            var counts: [String: Int] = [:]
            for p in pages { counts[p.kind.rawValue, default: 0] += 1 }
            return counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") + " (of them collection rows: \(rows))"
        }

        let days = plan.keep.filter { $0.kind == .daily }.compactMap(\.dailyDate).sorted()
        print("KEEP \(plan.keep.count): \(kinds(plan.keep))")
        print("  journal days: \(days.count)" + (days.isEmpty ? "" : " (\(days.first!) … \(days.last!))"))
        for p in plan.keep where p.kind != .daily { print("  \(path(p))  [\(p.kind.rawValue)]") }
        print("MOVE TO TOP LEVEL \(plan.moves.count):")
        for p in plan.moves { print("  \(path(p))") }
        print("TRASH \(plan.trashed.count) pages: \(kinds(plan.trashed))")
        print("  as \(plan.trashRoots.count) top-down trash calls:")
        let trashedIds = Set(plan.trashed.map(\.id))
        for r in plan.trashRoots {
            let n = plan.trashed.filter { p in
                var cur: String? = p.id
                while let id = cur { if id == r.id { return true }; cur = byId[id]?.parentId }
                return false
            }.count
            print("  \(path(r))  [\(r.kind.rawValue)]" + (n > 1 ? "  +\(n - 1) under it" : ""))
        }
        precondition(plan.trashed.allSatisfy { trashedIds.contains($0.id) })

        if dryRun { print("(dry run: nothing changed)"); return }

        for p in plan.moves { try await store.move(p.id, toParent: nil, index: 0) }
        for r in plan.trashRoots { try await store.trash(r.id) }
        let after = store.summaries()
        print("DONE: \(after.count) live pages left (\(after.filter { $0.kind == .daily }.count) journal days)")
    }
}

/// The page tree as the sidebar shows it, with collection rows and saved searches.
enum Tree {
    static func print(_ store: Store) {
        let all = store.summaries()
        var children: [String?: [PageSummary]] = [:]
        for p in all where p.kind != .daily && p.kind != .search { children[p.parentId, default: []].append(p) }
        func walk(_ parent: String?, _ depth: Int) {
            for p in children[parent] ?? [] {
                let rows = p.kind == .collection ? "  (\(store.collectionRows(p.id).count) rows)" : ""
                Swift.print(String(repeating: "  ", count: depth) + p.displayTitle + (p.kind == .collection ? " [collection]" : "") + rows)
                if p.kind != .collection { walk(p.id, depth + 1) }
            }
        }
        Swift.print("TREE")
        walk(nil, 1)
        Swift.print("SAVED SEARCHES: " + store.savedSearches().map { "\($0.name) (\($0.query))" }.joined(separator: ", "))
        Swift.print("JOURNAL DAYS: \(all.filter { $0.kind == .daily }.count)")
    }
}
