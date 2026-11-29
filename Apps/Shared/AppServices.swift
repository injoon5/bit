import Foundation
import BitKit
import BitTextKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The one store per process.
enum App {
    /// Nonisolated: the store is an actor with synchronous WAL reads, safe from any thread.
    nonisolated static let store: Store = {
        // `-BitDatabase` (read directly: LaunchOptions is main-actor). A relative
        // scratch path lives in tmp/ (the iOS container has no working directory).
        let url = UserDefaults.standard.string(forKey: "BitDatabase").map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0)
                                                           : FileManager.default.temporaryDirectory.appendingPathComponent($0) } ?? Store.defaultURL
        do {
            return try Store(url: url)
        } catch {
            fatalError("bit: can't open the database at \(url.path): \(error)")
        }
    }() as Store

    /// Seeds (if asked), purges old trash. Call once at launch.
    static func prepare() async {
        let store = App.store
        if LaunchOptions.current.seed { try? await store.seedSamples() }
        let extra = UserDefaults.standard.integer(forKey: "BitSeedExtra")
        if extra > 0, store.summaries().count < extra {
            for i in 1...extra { _ = try? await store.createPage(title: "Extra page \(i)") }
        }
        // A feature tour in your own vault (`-BitDemo YES [-BitDemoPhotos <dir>] [-BitDemoPDF <file>]`).
        if UserDefaults.standard.bool(forKey: "BitDemo") {
            let dir = UserDefaults.standard.string(forKey: "BitDemoPhotos").map { URL(fileURLWithPath: $0) }
            let files = (dir.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? [])
                .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }.sorted { $0.path < $1.path }
            let photos = files.compactMap { url in
                (try? Data(contentsOf: url)).map { Store.DemoFile(data: $0, mime: url.pathExtension.lowercased() == "png" ? "image/png" : "image/jpeg",
                                                                  name: url.lastPathComponent) }
            }
            let pdf = UserDefaults.standard.string(forKey: "BitDemoPDF").flatMap { path in
                (try? Data(contentsOf: URL(fileURLWithPath: path))).map { Store.DemoFile(data: $0, mime: "application/pdf", name: (path as NSString).lastPathComponent) }
            }
            let made = (try? await store.seedDemo(photos: photos, pdf: pdf)) ?? false
            print("BITDEMO \(made ? "created" : "skipped (Start here exists)")")
        }
        // A big collection for the M4 benchmark (`-BitSeedCollection 500`).
        let big = UserDefaults.standard.integer(forKey: "BitSeedCollection")
        if big > 0, !store.summaries().contains(where: { $0.title == "Big collection" }) {
            _ = try? await store.seedCollection(title: "Big collection", rows: Store.books, extra: max(0, big - Store.books.count))
        }
        // A year of journal for the M5 benchmark (`-BitSeedJournal 365`).
        let journal = UserDefaults.standard.integer(forKey: "BitSeedJournal")
        if journal > 0, store.journalDays().count < journal {
            try? await store.seedJournal(days: journal)
        }
        try? await store.purgeTrash()
    }

    /// The page a `-BitPage` argument names (a title prefix, `sample`, `long`, or `today`).
    static func launchPage() async -> String? {
        guard let name = LaunchOptions.current.page else { return nil }
        let aliases = ["sample": "On writing slowly", "long": "A very long note"]
        if name == "today" { return try? await store.dailyPage(DailyNotes.today()).id }
        if name == "journal" || name == "tasks" { return ":" + name }   // the journal stream, Tasks (M5)
        let title = aliases[name] ?? name
        return store.summaries().first { $0.title.localizedCaseInsensitiveContains(title) }?.id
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
    /// Rows per collection (they aren't nodes).
    let rowCounts: [String: Int]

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
        func build(_ parent: String?, depth: Int) -> [Node] {
            guard depth < 64 else { return [] }
            return (kids[parent] ?? []).map { Node(summary: $0, children: $0.kind == .collection ? [] : build($0.id, depth: depth + 1)) }
        }
        roots = build(nil, depth: 0)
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

    func path(of id: String) -> String {
        ancestors(of: id).map(\.displayTitle).joined(separator: " › ")
    }

    func childCount(of id: String) -> Int {
        func find(_ nodes: [Node]) -> Node? {
            for n in nodes { if n.id == id { return n }; if let f = find(n.children) { return f } }
            return nil
        }
        if let rows = rowCounts[id] { return rows }
        return find(roots)?.children.count ?? 0
    }
}

// MARK: - Icon colors (Q-P)

extension PageSummary {
    nonisolated var tint: PlatformColor? { iconColor.flatMap(IconColor.init(rawValue:))?.platformColor }
}

extension Page {
    nonisolated var tint: PlatformColor? { iconColor.flatMap(IconColor.init(rawValue:))?.platformColor }
}

extension IconColor {
    nonisolated var platformColor: PlatformColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .mint: .systemMint
        case .teal: .systemTeal
        case .cyan: .systemCyan
        case .blue: .systemBlue
        case .indigo: .systemIndigo
        case .purple: .systemPurple
        case .pink: .systemPink
        case .brown: .systemBrown
        case .gray: .systemGray
        }
    }

    var name: String { rawValue.capitalized }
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
    }

    deinit {
        MainActor.assumeIsolated {
            saveTimer?.invalidate()
            retryTimer?.invalidate()
        }
    }

    /// The editor's text changed.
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
        saveTimer?.invalidate()
        saveTimer = nil
        guard let text = textView?.engine.storage.string, PageText.normalizedBody(text) != lastSaved else { return }
        lastSaved = PageText.normalizedBody(text)
        let id = pageId
        Task { try? await App.store.updateBody(id, body: text) }
    }

    /// Saves unsaved edits and returns once they are in the store (before a
    /// revert, so the restore is ordered after them).
    func saveAndWait() async {
        saveTimer?.invalidate()
        saveTimer = nil
        guard let text = textView?.engine.storage.string, PageText.normalizedBody(text) != lastSaved else { return }
        lastSaved = PageText.normalizedBody(text)
        try? await App.store.updateBody(pageId, body: text)
    }

    /// Saves, then brings back a kept version (it arrives as a change made elsewhere).
    func revert(to revision: Int64) async {
        await saveAndWait()
        try? await App.store.restoreRevision(pageId, revision: revision)
    }

    func close() {
        save()
        observation?.cancel()
        observation = nil
    }

    private func observed(_ page: Page?) {
        self.page = page
        pageChanged?(page)
        guard let page, let textView else { return }
        let current = textView.engine.storage.string
        if page.body == lastSaved || page.body == PageText.normalizedBody(current) { return }
        // Changed elsewhere.
        if textView.engine.isComposing() {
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

// MARK: - Completion items

/// One row of `[[` / `@` completion.
struct CompletionItem: Hashable {
    enum Action: Hashable {
        case page(id: String, title: String)
        case create(title: String)
        case date(iso: String)
        case slash(SlashCommand)
    }
    var title: String
    var subtitle: String
    var symbol: String
    var tint: PlatformColor?
    var action: Action
}

enum Completion {

    /// The "new page" row for a link trigger: always offered (the iPhone pins it
    /// at the end of the suggestion row; the Mac lists it last).
    static func createItem(for trigger: CompletionTrigger) -> CompletionItem? {
        guard case .link(_, let query) = trigger else { return nil }
        let q = query.trimmingCharacters(in: .whitespaces)
        return CompletionItem(title: q.isEmpty ? "New Page" : "Create “\(q)”", subtitle: "New page", symbol: "plus",
                              action: .create(title: q))
    }

    /// Rows for a trigger: recents first, fuzzy, "Create page…" last (D6).
    static func items(for trigger: CompletionTrigger, excluding currentId: String?) -> [CompletionItem] {
        switch trigger {
        case .slash(_, let query):
            return SlashCommand.matches(query, includeImage: supportsImages).prefix(12).map {
                CompletionItem(title: $0.title, subtitle: $0.hint, symbol: $0.symbol, action: .slash($0))
            }
        case .date(_, let query):
            return DateQuery.suggestions(for: query).prefix(8).map {
                CompletionItem(title: $0.label, subtitle: $0.iso == $0.label ? "" : $0.detail, symbol: "calendar",
                               action: .date(iso: $0.iso))
            }
        case .link(_, let query):
            let summaries = App.store.summaries().filter { $0.id != currentId && $0.kind != .template }
            let tree = PageTree(summaries)
            let recentRank = Dictionary(RecentPages.ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            let q = query.trimmingCharacters(in: .whitespaces)
            let aliases = q.isEmpty ? [:] : App.store.aliases()
            var scored: [(PageSummary, Int)] = []
            var viaAlias: [String: String] = [:]
            for s in summaries {
                let recency = recentRank[s.id].map { 30 - min(30, $0) } ?? 0
                if q.isEmpty {
                    if recentRank[s.id] != nil { scored.append((s, recency)) }
                } else if let score = FuzzyMatch.score(q, s.displayTitle) {
                    scored.append((s, score * 2 + recency))
                } else if let (alias, score) = (aliases[s.id] ?? []).compactMap({ a in FuzzyMatch.score(q, a).map { (a, $0) } }).max(by: { $0.1 < $1.1 }) {
                    // Found by an alias (4-3): the link shows the alias, like Obsidian.
                    viaAlias[s.id] = alias
                    scored.append((s, score * 2 + recency))
                }
            }
            scored.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.displayTitle < $1.0.displayTitle }
            var rows = scored.prefix(q.isEmpty ? 8 : 12).map { s, _ in
                if let alias = viaAlias[s.id] {
                    return CompletionItem(title: alias, subtitle: "\(s.displayTitle), alias", symbol: s.symbol, tint: s.tint,
                                          action: .page(id: s.id, title: alias))
                }
                return CompletionItem(title: s.displayTitle, subtitle: s.kind == .daily ? "Journal" : tree.path(of: s.id),
                                      symbol: s.symbol, tint: s.tint, action: .page(id: s.id, title: s.displayTitle))
            }
            if !q.isEmpty, !summaries.contains(where: { $0.title.compare(q, options: .caseInsensitive) == .orderedSame }) {
                rows.append(CompletionItem(title: "Create page “\(q)”", subtitle: "New page", symbol: "plus",
                                           action: .create(title: q)))
            }
            return Array(rows)
        }
    }

    /// `/image` shows once pasting and picking images exist (M3 images).
    nonisolated(unsafe) static var supportsImages = true

    /// The edit a slash command makes, from the text view's current text.
    static func slashEdit(_ command: SlashCommand, trigger: CompletionTrigger, textView: BitTextView) -> TextEdit? {
        #if os(macOS)
        let text = textView.string as NSString
        #else
        let text = textView.text as NSString
        #endif
        guard trigger.range.upperBound <= text.length else { return nil }
        return EditCommands.slash(command, text: text, document: textView.engine.document, trigger: trigger.range)
    }

    /// The text that replaces the trigger when `item` is picked. Creating a page writes it first.
    static func insertion(for item: CompletionItem, trigger: CompletionTrigger, parentId: String?) async -> String? {
        switch item.action {
        case .slash:
            return nil   // handled by `slashEdit`
        case .date(let iso):
            return "@\(iso)"
        case .page(let id, let title):
            return link(id: id, title: title)
        case .create(let title):
            guard let page = try? await App.store.createPage(title: title, parentId: parentId) else { return nil }
            return link(id: page.id, title: title.isEmpty ? "Untitled" : title)
        }
    }

    static func link(id: String, title: String) -> String {
        let clean = title.replacingOccurrences(of: "|", with: "-").replacingOccurrences(of: "]]", with: "] ]")
            .replacingOccurrences(of: "[[", with: "[ [")
        return "[[\(clean)|p:\(id)]]"
    }
}

// MARK: - Export

enum Export {
    /// Writes a zip of `.md` files (all pages, or one page and its subtree) into a temp folder.
    @concurrent
    static func zip(pages: [Page], rootId: String?, name: String) async throws -> URL {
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
