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
        if let fixture = options.fixture { try? await store.seedFixture(fixture) }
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
        try? await store.purgeTrash(olderThan: Trash.retentionDays)
    }

    /// The place a `-BitPage` argument names (a title prefix, `sample`, `long`, `today`, `journal`, `tasks`).
    static func launchPage() async -> Place? {
        guard let name = LaunchOptions.current.page else { return nil }
        let aliases = ["sample": Fixture.Titles.sample, "long": Fixture.Titles.long]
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
/// first, so a revert can itself be reverted.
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
