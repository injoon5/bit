import Foundation
import BitKit
import BitTextKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum App {
    /// Nonisolated: the store is an actor with synchronous WAL reads, safe from any thread.
    nonisolated static let store: Store = {
        let url = LaunchOptions.current.databaseURL ?? Store.defaultURL
        do {
            return try Store(url: url)
        } catch {
            fatalError("bit: can't open the database at \(url.path): \(error)")
        }
    }() as Store

    /// Seeds (if asked), purges old trash. Call once at launch.
    static func prepare() async {
        let store = App.store
        let options = LaunchOptions.current
        if options.seed { try? await store.seedSamples() }
        let extra = options.seedExtra
        if extra > 0, store.summaries().count < extra {
            for i in 1...extra { _ = try? await store.createPage(title: "Extra page \(i)") }
        }
        // A feature tour in your own vault (`-BitDemo YES [-BitDemoPhotos <dir>] [-BitDemoPDF <file>]`).
        if options.demo {
            let dir = options.demoPhotos.map { URL(fileURLWithPath: $0) }
            let files = (dir.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? [])
                .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
            let photos = files.compactMap { url in
                (try? Data(contentsOf: url)).map { Store.DemoFile(data: $0, mime: AttachmentServices.mime(for: url), name: url.lastPathComponent) }
            }
            let pdf = options.demoPDF.flatMap { path in
                (try? Data(contentsOf: URL(fileURLWithPath: path))).map { Store.DemoFile(data: $0, mime: "application/pdf", name: (path as NSString).lastPathComponent) }
            }
            let made = (try? await store.seedDemo(photos: photos, pdf: pdf)) ?? false
            print("BITDEMO \(made ? "created" : "skipped (Start here exists)")")
        }
        // A big collection for the M4 benchmark (`-BitSeedCollection 500`).
        let big = options.seedCollection
        if big > 0, !store.summaries().contains(where: { $0.title == SampleDocuments.Titles.bigCollection }) {
            _ = try? await store.seedCollection(title: SampleDocuments.Titles.bigCollection, rows: SampleBooks.shelf, extra: max(0, big - SampleBooks.shelf.count))
        }
        // A year of journal for the M5 benchmark (`-BitSeedJournal 365`).
        let journal = options.seedJournal
        if journal > 0, store.journalDays().count < journal {
            try? await store.seedJournal(days: journal)
        }
        try? await store.purgeTrash(olderThan: Trash.retentionDays)
    }

    /// The place a `-BitPage` argument names (a title prefix, `sample`, `long`, `today`, `journal`, `tasks`).
    static func launchPage() async -> Place? {
        guard let name = LaunchOptions.current.page else { return nil }
        let aliases = ["sample": SampleDocuments.Titles.sample, "long": SampleDocuments.Titles.long]
        if name == "today" { return (try? await store.dailyPage(DailyNotes.today()).id).map(Place.page) }
        if name == "journal" { return .journal }
        if name == "tasks" { return .tasks }
        return page(matching: aliases[name] ?? name).map { .page($0.id) }
    }

    /// The first page whose title contains `text` (the `-BitPage` and `-BitSharePage` flags).
    static func page(matching text: String) -> PageSummary? {
        store.summaries().first { $0.title.localizedCaseInsensitiveContains(text) }
    }
}

/// The Trash (Q26): pages are deleted this many days after they are trashed
/// (the launch purge, and what both Trash screens say).
enum Trash {
    static let retentionDays = 30

    static var note: String { "Pages are deleted after \(retentionDays) days." }

    static func daysLeft(trashedAt: Date) -> Int {
        max(0, retentionDays - (Calendar.current.dateComponents([.day], from: trashedAt, to: Date()).day ?? 0))
    }
}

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

// MARK: - The page tree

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

// MARK: - Icon colors (Q-P)

extension PageSummary {
    nonisolated var tint: PlatformColor? { IconColor.platformColor(iconColor) }
}

extension Page {
    nonisolated var tint: PlatformColor? { IconColor.platformColor(iconColor) }
}

extension IconColor {
    var name: String { rawValue.capitalized }
}

/// What both icon pickers keep: a symbol, or none when it is the page kind's
/// own, and a color.
enum PageIcon {
    static func defaultSymbol(_ pageId: String) -> String {
        App.store.page(pageId)?.kind.defaultSymbol ?? "doc.text"
    }

    static func save(pageId: String, symbol: String?, color: String?) {
        let s = symbol == defaultSymbol(pageId) ? nil : symbol
        Task { try? await App.store.setIcon(pageId, symbol: s, color: color) }
    }
}

// MARK: - Editor ↔ store

/// Binds one open page to a `BitTextView`.
///
/// - Edits are saved 0.5 s after typing stops (and on close), through the
///   store, so every save is also an outbox op.
/// - The page is observed. A change made elsewhere (another window, a rename,
///   a task ticked in the agenda) is merged into the open text per paragraph
///   (`ParagraphMerge`, base = the last saved body), so neither side loses a
///   keystroke. Nothing is applied while Korean IME is composing.
final class PageSession {

    let pageId: String
    private(set) var page: Page?
    private weak var textView: BitTextView?
    private var observation: StoreObservation?
    /// The body as of the last save or load, in stored (normalized) form.
    private var lastSaved: String = ""
    private var saveTimer: Timer?
    private var pendingRemote: Page?
    private var retryTimer: Timer?
    /// Called when the page row changes (title, icon, settings…).
    var pageChanged: ((Page?) -> Void)?

    init(pageId: String, textView: BitTextView, touchRecent: Bool = true) {
        self.pageId = pageId
        self.textView = textView
        page = App.store.page(pageId)
        lastSaved = page?.body ?? ""
        textView.load(lastSaved)
        if touchRecent { RecentPages.touch(pageId) }
        observation = App.store.observePage(pageId) { [weak self] page in self?.observed(page) }
        Self.open.add(self)
    }

    /// Every session not yet closed, in every window.
    private static let open = NSHashTable<PageSession>.weakObjects()

    /// Saves every open page and journal day (quitting, resigning active, going to the background).
    static func saveAll() {
        for session in open.allObjects { session.save() }
    }

    deinit {
        MainActor.assumeIsolated {
            saveTimer?.invalidate()
            retryTimer?.invalidate()
        }
    }

    func textChanged() {
        // An edit while the app isn't active (dictation, an agent, a test via
        // Accessibility) saves right away: a background app's timers are
        // throttled, and the edit should sync now, not when the app wakes.
        #if os(macOS)
        if !NSApp.isActive { save(); return }
        #endif
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    /// Saves now if there are unsaved edits (closing, switching pages, backgrounding).
    func save() {
        _ = write()
    }

    /// Saves unsaved edits and returns once they are in the store (before a
    /// revert, so the restore is ordered after them).
    func saveAndWait() async {
        await write()?.value
    }

    /// Every session's body writes, one after another: the last one done
    /// means all are (quitting, going to the background).
    private static var lastWrite: Task<Void, Never>?
    private static var writesInFlight = 0

    /// True while a save is on its way to the store.
    static var isWriting: Bool { writesInFlight > 0 }

    /// Returns once every save made so far is in the store.
    static func writesFinished() async {
        await lastWrite?.value
    }

    private func write() -> Task<Void, Never>? {
        saveTimer?.invalidate()
        saveTimer = nil
        guard let text = textView?.markdown else { return nil }
        let body = PageText.normalizedBody(text)
        guard body != lastSaved else { return nil }
        let previous = lastSaved
        lastSaved = body
        let id = pageId, before = Self.lastWrite
        Self.writesInFlight += 1
        let task = Task { [weak self] in
            defer { Self.writesInFlight -= 1 }
            await before?.value
            do {
                try await App.store.updateBody(id, body: text)
            } catch {
                print("bit: couldn't save \(id): \(error)")
                // Still unsaved: the next save writes it again.
                if let self, self.lastSaved == body { self.lastSaved = previous }
            }
        }
        Self.lastWrite = task
        return task
    }

    /// Saves, then brings back a kept version (it arrives as a change made elsewhere).
    func revert(to revision: Int64) async {
        await saveAndWait()
        try? await App.store.restoreRevision(pageId, revision: revision)
    }

    func close() {
        save()
        Self.open.remove(self)
        observation?.cancel()
        observation = nil
    }

    private func observed(_ page: Page?) {
        self.page = page
        pageChanged?(page)
        guard let page, let textView else { return }
        let current = textView.markdown
        if page.body == lastSaved || page.body == PageText.normalizedBody(current) { return }
        // Changed elsewhere.
        if textView.isComposing {
            pendingRemote = page
            retryTimer?.invalidate()
            retryTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let p = self.pendingRemote else { return }
                    self.pendingRemote = nil
                    self.observed(p)
                }
            }
            return
        }
        let merged = ParagraphMerge.merge(base: lastSaved, local: current, remote: page.body, winner: .local)
        if merged.conflicts > 0 {
            let id = pageId, loser = page.body
            Task { try? await App.store.addRevision(id, body: loser, reason: "conflict") }
        }
        lastSaved = page.body
        textView.applyExternalText(merged.text)
        if PageText.normalizedBody(merged.text) != page.body { textChanged() }
    }
}

// MARK: - Export

enum Export {
    /// Writes a zip of `.md` files (all pages, or one page and its subtree)
    /// into a temp folder; `name` (a title) names the folder and the zip.
    static func zip(rootId: String?, name: String) async throws -> URL {
        try await zip(pages: App.store.pagesForExport(), rootId: rootId, name: MarkdownExporter.fileName(name))
    }

    @concurrent
    private static func zip(pages: [Page], rootId: String?, name: String) async throws -> URL {
        let files = MarkdownExporter.files(for: pages, rootId: rootId)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bit-export-\(UUID().uuidString)")
        let folder = base.appendingPathComponent(name)
        try MarkdownExporter.write(files, to: folder)
        return try MarkdownExporter.zip(folder, to: base.appendingPathComponent("\(name).zip"))
    }

    static var allName: String {
        "bit \(DailyNotes.today())"
    }
}

/// Labels for the "Revert To" menus (Mac File menu, iPhone ⋯ menu): when the
/// version was kept, and why. Restoring keeps the current text as a version
/// first, so a revert can itself be reverted (M2-9).
enum RevisionLabels {
    /// How many versions each app's Revert To lists.
    #if os(macOS)
    static let menuLimit = 30
    #else
    static let menuLimit = 20
    #endif
    static let noneTitle = "No Earlier Versions"

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    static func title(_ r: Revision) -> String { formatter.string(from: r.at) }

    static func detail(_ r: Revision) -> String {
        let why = switch r.reason {
        case "edit": "Before editing"
        case "conflict": "Changed in another window"
        case "sync": "Changed on another device"
        case "restore": "Before reverting"
        default: r.reason.capitalized
        }
        let words = PageText.wordCount(r.body)
        return "\(why) · \(words == 1 ? "1 word" : "\(words.formatted()) words")"
    }
}
