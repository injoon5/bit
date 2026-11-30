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
        // M6's samples (`-BitSeedM6 YES`, on a `-BitSeed` store).
        if options.seedM6 { try? await store.seedM6() }
        // M7's samples (`-BitSeedM7 YES`).
        if options.seedM7 { try? await store.seedM7(photos: SamplePhotos.make()) }
        // The design review's "Markdown elements" (`-BitSeedElements YES`).
        if options.seedElements { await DesignSamples.seed(store) }
        // A big collection for the M4 benchmark (`-BitSeedCollection 500`).
        let big = options.seedCollection
        if big > 0, !store.summaries().contains(where: { $0.title == SampleDocuments.Titles.bigCollection }) {
            if let shelf = try? await store.seedCollection(title: SampleDocuments.Titles.bigCollection, rows: SampleBooks.shelf, extra: max(0, big - SampleBooks.shelf.count)) {
                // A page that embeds it twice (the iPhone `pagescroll` / `editoropen` benches of M6-9).
                _ = try? await store.createPage(body: "# Big embeds\nThe table:\n\(CollectionEmbed.markdown(collection: shelf.id, view: "table"))\n"
                    + "And the gallery:\n\(CollectionEmbed.markdown(collection: shelf.id, view: "gallery"))\nThe end.\n")
            }
        }
        // A year of journal for the M5 benchmark (`-BitSeedJournal 365`).
        let journal = options.seedJournal
        if journal > 0, store.journalDays().count < journal {
            try? await store.seedJournal(days: journal)
        }
        // The perf audit's big vault (`-BitSeedPages 5000`).
        if options.seedPages > 0 { try? await store.seedVault(pages: options.seedPages) }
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
        case .edit: "Before editing"
        case .conflict: "Changed in another window"
        case .sync: "Changed on another device"
        case .restore: "Before reverting"
        case .agent: "Agent: \(r.agentName ?? "unknown")"
        default: r.reason.rawValue.capitalized
        }
        let words = PageText.wordCount(r.body)
        return "\(why), \(words == 1 ? "1 word" : "\(words.formatted()) words")"
    }
}
