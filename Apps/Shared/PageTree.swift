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

/// Open Quickly (Mac) and the Library's search (iPhone): fuzzy title matches
/// first (they also catch 초성 and partial words), then full-text hits from
/// FTS5. An empty query shows the app's own list.
enum PageSearch {
    static func results(query q: String, tree: PageTree, whenEmpty: () -> [PageSummary]) -> [SearchResult] {
        guard !q.isEmpty else { return whenEmpty().map { SearchResult(summary: $0, snippet: "", titleMatch: true) } }
        let fuzzy = tree.all.values.compactMap { s in FuzzyMatch.score(q, s.displayTitle).map { (s, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(10).map { SearchResult(summary: $0.0, snippet: "", titleMatch: true) }
        var seen = Set(fuzzy.map(\.id))
        return fuzzy + App.store.search(q).filter { seen.insert($0.id).inserted }
    }
}
