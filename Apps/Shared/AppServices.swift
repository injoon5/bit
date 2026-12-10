import Foundation
import Synchronization
import BitKit
import BitTextKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum App {
    /// Nonisolated: the store is an actor with synchronous WAL reads, safe from any thread.
    /// Set by `open()`, which both apps call before anything else touches it.
    nonisolated static var store: Store {
        guard let store = opened.withLock({ $0 }) else { preconditionFailure("App.store read before App.open()") }
        return store
    }
    nonisolated private static let opened = Mutex<Store?>(nil)
    nonisolated static var isOpen: Bool { opened.withLock { $0 != nil } }

    nonisolated static var databaseURL: URL { LaunchOptions.current.databaseURL ?? Store.defaultURL }

    /// Opens the store (once). Throws instead of crashing: the app explains the problem and
    /// offers Try Again (`StoreOpenFailure`). It never falls back to a new empty store, which
    /// would look like lost notes and could sync deletes.
    static func open() throws {
        guard !isOpen else { return }
        let store = try Store(url: databaseURL)
        opened.withLock { $0 = store }
    }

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
        // Daily notes are titled by their date: the ones still titled in words get it, once per store.
        try? await store.retitleDailyNotes()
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

/// What the app says when the store won't open, and a copy of the files kept aside first.
enum StoreOpenFailure {
    static let title = "bit Can’t Open Your Notes"

    /// The folder the copy went to, made on the first failure of this run.
    private(set) static var recoveryFolder: URL?

    /// Copies the database and its WAL files into `Recovery <date>/` next to it (never moves,
    /// deletes or overwrites anything), once per run.
    static func keepCopy() {
        guard recoveryFolder == nil else { return }
        let db = App.databaseURL
        let files = ["", "-wal", "-shm"].map { URL(fileURLWithPath: db.path + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return }
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate, .withTime])
        let folder = db.deletingLastPathComponent().appendingPathComponent("Recovery \(stamp)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files { try FileManager.default.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent)) }
            recoveryFolder = folder
        } catch {
            recoveryFolder = nil
        }
    }

    /// The cause in plain words, then where the copy is.
    static func message(for error: any Error) -> String {
        var cause = switch Store.OpenProblem(error) {
        case .damaged: "The notes file is damaged."
        case .diskFull: "The disk is full. Free some space, then try again."
        case .noAccess: "bit isn’t allowed to open the notes file, or it is locked until this device is unlocked."
        case .other: "Your notes couldn’t be opened."
        }
        if let folder = recoveryFolder { cause += " A copy of the file was kept in “\(folder.lastPathComponent)”, next to it." }
        return cause + "\n\n(\(error.localizedDescription))"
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
        case .trash: "From the Trash"
        default: r.reason.rawValue.capitalized
        }
        let words = PageText.wordCount(r.body)
        return "\(why), \(words == 1 ? "1 word" : "\(words.formatted()) words")"
    }
}
