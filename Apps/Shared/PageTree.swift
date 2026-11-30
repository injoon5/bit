import Foundation
import BitKit

/// The tree as both apps show it: pages nest by `parentId` (Q-Q, no folders).
struct PageTree {
    struct Node: Hashable {
        var summary: PageSummary
        var children: [Node]
        var id: String { summary.id }
    }

    let all: [String: PageSummary]
    let roots: [Node]
    let pinned: [PageSummary]
    /// Daily notes, newest first.
    let journal: [PageSummary]
    private let parents: [String: String]
    private let nodes: [String: Node]
    /// Rows per collection (they aren't nodes).
    private let rowCounts: [String: Int]

    init(_ summaries: [PageSummary]) {
        let all = Dictionary(summaries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.all = all
        var kids: [String?: [PageSummary]] = [:]
        var parents: [String: String] = [:]
        for s in summaries where s.kind == .note || s.kind == .collection {
            // A child of a missing or non-page parent shows at the top level.
            let parent = s.parentId.flatMap { all[$0] != nil ? $0 : nil }
            kids[parent, default: []].append(s)
            if let parent { parents[s.id] = parent }
        }
        // A collection's rows stay out of the tree (2-1): the collection shows them,
        // and a big one would bury the sidebar. Its row count still shows.
        var nodes: [String: Node] = [:]
        func build(_ parent: String?, depth: Int) -> [Node] {
            guard depth < 64 else { return [] }
            return (kids[parent] ?? []).map {
                let node = Node(summary: $0, children: $0.kind == .collection ? [] : build($0.id, depth: depth + 1))
                nodes[node.id] = node
                return node
            }
        }
        roots = build(nil, depth: 0)
        self.nodes = nodes
        rowCounts = Dictionary(uniqueKeysWithValues: summaries.filter { $0.kind == .collection }.map { ($0.id, kids[$0.id]?.count ?? 0) })
        pinned = summaries.filter(\.pinned)
        journal = summaries.filter { $0.kind == .daily }.sorted { ($0.dailyDate ?? "") > ($1.dailyDate ?? "") }
        self.parents = parents
    }

    func ancestors(of id: String) -> [PageSummary] {
        var result: [PageSummary] = []
        var current = parents[id]
        while let p = current, let s = all[p], result.count < 64 {
            result.insert(s, at: 0)
            current = parents[p]
        }
        return result
    }

    /// Where a page lives, as lists show it under its title.
    func locationLabel(of s: PageSummary) -> String {
        Self.locationLabel(kind: s.kind, ancestors: ancestors(of: s.id))
    }

    /// "Journal" for a daily note, else the path of its parents. (Trashed
    /// pages aren't in a tree: their ancestors come from the store.)
    static func locationLabel(kind: PageKind, ancestors: @autoclosure () -> [PageSummary]) -> String {
        kind == .daily ? "Journal" : ancestors().map(\.displayTitle).joined(separator: " › ")
    }

    func node(_ id: String) -> Node? { nodes[id] }

    /// A collection's rows, a page's subpages.
    func childCount(of id: String) -> Int {
        rowCounts[id] ?? nodes[id]?.children.count ?? 0
    }

    /// One row of the subpages under a page's text (M5-11, both apps).
    struct SubpageRow: Equatable {
        var summary: PageSummary
        var depth: Int
        /// Its own subpages (a collection: its rows).
        var count: Int
        /// It opens in place: a page with subpages (a collection's rows stay in the collection).
        var expandable: Bool
    }

    /// The subpages under a note's text, in sidebar order; an expanded row's
    /// subpages follow it one level in. Other kinds (daily notes, templates,
    /// collections, saved searches) list none. Read straight from the pages
    /// (no tree is built), and a page without subpages costs one pass.
    static func subpages(of id: String, in summaries: [PageSummary], expanded: Set<String>) -> [SubpageRow] {
        guard summaries.contains(where: { $0.parentId == id }) else { return [] }
        var kids: [String: [PageSummary]] = [:]
        var kind: PageKind?
        for s in summaries {
            if s.id == id { kind = s.kind }
            if let p = s.parentId, s.kind == .note || s.kind == .collection { kids[p, default: []].append(s) }
        }
        guard kind == .note else { return [] }
        var rows: [SubpageRow] = []
        func add(_ parent: String, depth: Int) {
            guard depth < 64 else { return }
            for s in kids[parent] ?? [] {
                let n = kids[s.id]?.count ?? 0
                let expandable = s.kind == .note && n > 0
                rows.append(SubpageRow(summary: s, depth: depth, count: n, expandable: expandable))
                if expandable, expanded.contains(s.id) { add(s.id, depth: depth + 1) }
            }
        }
        add(id, depth: 0)
        return rows
    }
}

/// Every live page's summary and the tree, from one store observation the
/// whole app shares: the Library (iPhone) or the sidebar (Mac), search and
/// the `[[` completion read it instead of each fetching every summary (perf
/// audit). It starts on first use and runs for the app's life.
@MainActor
final class PageFeed {
    static let shared = PageFeed()

    /// As `Store.summaries()`, current as of the last commit.
    var summaries: [PageSummary] { start(); return current }

    /// The tree of `summaries`, built once per change.
    var tree: PageTree {
        start()
        if let built { return built }
        let t = PageTree(current)
        built = t
        return t
    }

    /// Calls `onChange` with the tree now and after every change to the pages.
    func subscribe(_ onChange: @escaping @MainActor (PageTree) -> Void) -> Subscription {
        start()
        let id = UUID()
        subscribers[id] = onChange
        onChange(tree)
        return Subscription { [weak self] in self?.subscribers[id] = nil }
    }

    /// Ends a subscription when cancelled or let go.
    @MainActor
    final class Subscription {
        private var stop: (@MainActor () -> Void)?
        init(_ stop: @escaping @MainActor () -> Void) { self.stop = stop }
        func cancel() { stop?(); stop = nil }
        isolated deinit { cancel() }
    }

    private var current: [PageSummary] = []
    private var built: PageTree?
    private var observation: StoreObservation?
    private var subscribers: [UUID: @MainActor (PageTree) -> Void] = [:]

    private var started = false

    private func start() {
        // Set first: the store delivers the first summaries during the call below.
        guard !started else { return }
        started = true
        observation = App.store.observeSummaries { [weak self] summaries in
            guard let self else { return }
            current = summaries
            built = nil
            guard !subscribers.isEmpty else { return }
            let tree = self.tree
            for onChange in subscribers.values { onChange(tree) }
        }
    }
}

/// Open Quickly (Mac) and the Library's search (iPhone): fuzzy title matches
/// first (they also catch 초성 and partial words), then full-text hits from
/// FTS5. An empty query shows the app's own list.
enum PageSearch {
    static func results(query q: String, tree: PageTree, whenEmpty: () -> [PageSummary]) -> [SearchResult] {
        guard !q.isEmpty else { return whenEmpty().map { SearchResult(summary: $0, snippet: "", titleMatch: true) } }
        return merged(titleMatches(q, tree: tree), App.store.search(q))
    }

    /// The ten best fuzzy title matches.
    static func titleMatches(_ q: String, tree: PageTree) -> [SearchResult] {
        tree.all.values.compactMap { s in FuzzyMatch.score(q, s.displayTitle).map { (s, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(10).map { SearchResult(summary: $0.0, snippet: "", titleMatch: true) }
    }

    /// Title matches, then the full-text hits not among them.
    static func merged(_ fuzzy: [SearchResult], _ full: [SearchResult]) -> [SearchResult] {
        var seen = Set(fuzzy.map(\.id))
        return fuzzy + full.filter { seen.insert($0.id).inserted }
    }

    /// Runs searches as a field changes: the title matches at once on the main
    /// thread (the top hits), the store's full-text search off it, and only
    /// the latest query's results arrive (perf audit: the store search held
    /// the main thread 8–40 ms per query on 5,000 pages). The title matches
    /// show on their own only if the full results take longer than a frame,
    /// so a quick search draws once.
    @MainActor
    final class Runner {
        private var latest = 0
        private var pending: Task<Void, Never>?
        private var early: Task<Void, Never>?

        /// How long the full results may take before the title matches show alone.
        static let grace: Duration = .milliseconds(16)

        /// `deliver` gets the title matches (`complete` false) if the store's
        /// search takes longer than `grace`, then all results (`complete` true)
        /// unless a later query came first. An empty query delivers `whenEmpty` once.
        func run(_ q: String, tree: PageTree, whenEmpty: () -> [PageSummary],
                 deliver: @escaping @MainActor (_ results: [SearchResult], _ complete: Bool) -> Void) {
            cancel()
            guard !q.isEmpty else {
                deliver(whenEmpty().map { SearchResult(summary: $0, snippet: "", titleMatch: true) }, true)
                return
            }
            let fuzzy = titleMatches(q, tree: tree)
            let id = latest
            let store = App.store
            early = Task { [weak self] in
                try? await Task.sleep(for: Self.grace)
                guard let self, !Task.isCancelled, id == latest else { return }
                early = nil
                deliver(fuzzy, false)
            }
            pending = Task { [weak self] in
                let full = await Task.detached(priority: .userInitiated) { store.search(q) }.value
                guard let self, !Task.isCancelled, id == latest else { return }
                early?.cancel()
                early = nil
                pending = nil
                deliver(merged(fuzzy, full), true)
            }
        }

        /// Drops a search still running (the field closed).
        func cancel() {
            latest += 1
            pending?.cancel()
            pending = nil
            early?.cancel()
            early = nil
        }
    }
}
