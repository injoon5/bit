import Foundation
import BitKit
import BitTextKit

/// Every launch argument the apps react to, read once, each with its doc
/// comment. `-BitDatabase /tmp/x.sqlite -BitFixture YES` runs on a
/// separate, seeded store, so none of the test flags touch your real notes.
/// What each test launch does is decided in one place per app
/// (`Apps/Mac/LaunchHooks.swift`, `Apps/iOS/LaunchHooks.swift`).
nonisolated struct LaunchOptions: Sendable {
    // Store and sync
    /// `-BitDatabase <path>`: a scratch store; a relative path lives in tmp/
    /// (the iOS container has no working directory).
    var databaseURL: URL?
    /// `-BitServer http://127.0.0.1:8787` (or a `BitServer` default) for `wrangler dev`.
    var server: URL?
    /// `-BitDevSignIn YES`: sign in without a browser (wrangler dev only).
    var devSignIn: Bool
    /// `-BitMinProtocol N`: act as a build that needs server protocol N (the too-old message).
    var minProtocol: Int?
    /// `-BitSyncLog YES`: sync's log on stderr, and next to a scratch store (`.synclog`).
    var syncLog: Bool
    /// `-BitSharePage "<title>[:snapshot|live|off]"`: share a page on a scratch vault without clicks.
    var sharePage: String?

    // What the store is seeded with (`App.prepare`)
    /// `-BitFixture YES [-BitFixtureRows N] [-BitFixtureDays N] [-BitFixturePages N] [-BitFixtureExtra N]`:
    /// the test data (`Store.seedFixture`); a size flag alone seeds it too.
    var fixture: Fixture.Options?
    /// `-BitDemo YES [-BitDemoPhotos <dir>] [-BitDemoPDF <file>]`: the feature tour.
    var demo: Bool
    var demoPhotos: String?
    var demoPDF: String?

    // What shows at launch
    /// A page title (prefix) to open; `sample`, `long`, `today`, `journal`, `tasks`.
    var page: String?
    /// `-BitFont ny|sf`: the editor's font for pages without their own.
    var font: PageFont?
    /// `-BitAppearance dark|light`.
    var appearance: String?
    /// `-BitBackground YES` (Mac): don't take focus from the person using the Mac.
    var background: Bool
    /// `-BitWindowSize 900x700` (Mac): the first window's content size; its frame isn't saved (screenshots at a width).
    var windowSize: CGSize?
    /// `-BitNoWindow YES` (Mac): no window at launch (the `bit` tool starting the app for a write).
    var noWindow: Bool
    /// `-BitOpenFile <path>` (Mac): a markdown file in the viewer, as Finder's Open would (tests).
    var openFile: String?
    /// `-BitCollectionKind table|list|gallery|calendar`: the view every collection shows.
    var collectionKind: CollectionView.Kind?
    /// `-BitCollectionGroup <property>`: the `collection` bench groups the view by this column.
    var collectionGroup: String?
    /// `-BitDelayImages N`: images decode N seconds late (to see the skeletons).
    var delayImages: Double

    // Screenshots and checks
    /// `-BitShow <what>`: a popover, sheet or check (each app's `LaunchHooks.show`).
    var show: String?
    /// `-BitQuery <text>`: what Open Quickly, search or `-BitShow completion` types.
    var query: String?
    /// `-BitSnapshot <png>` (Mac): draws the window into a PNG.
    var snapshot: String?
    var quitAfterSnapshot: Bool
    /// `-BitSnapshotChrome YES` (Mac): the snapshot draws the title bar and toolbar too.
    var snapshotChrome: Bool
    /// `-BitCaretAfter <text> [-BitSelectThrough <text>]` (Mac): the caret (or a selection) for a snapshot.
    var caretAfter: String?
    var selectThrough: String?
    /// `-BitScrollFraction 0…1` (Mac): how far down the page a snapshot is taken.
    var scrollFraction: Double
    /// `-BitImages <dir>` (Mac): the files `-BitShow images` inserts.
    var images: String?
    /// `-BitInputSource <id>` (Mac): this editor's input source, for real-input tests.
    var inputSource: String?
    /// `-BitTripTextKit1 YES` (Mac): the TextKit 1 guard self-test.
    var tripTextKit1: Bool

    // Benchmarks and exports
    /// `-BitBench open,scroll,…`.
    var bench: Set<String>
    /// `-BitQuitAfterBench YES` (Mac; the iPhone app keeps running).
    var quitAfterBench: Bool
    /// `-BitExportPDF <path> [-BitTemplate simple|…|all]`: the sample pages as PDFs.
    var exportPDF: String?
    var template: String
    /// `-BitExportMarkdown <zip>` (Mac): every page as markdown, then quit.
    var exportMarkdown: String?

    static let current = LaunchOptions(UserDefaults.standard)

    init(_ d: UserDefaults) {
        databaseURL = d.string(forKey: "BitDatabase").map {
            $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : FileManager.default.temporaryDirectory.appendingPathComponent($0)
        }
        server = d.string(forKey: "BitServer").flatMap(URL.init(string:))
        devSignIn = d.bool(forKey: "BitDevSignIn")
        minProtocol = d.object(forKey: "BitMinProtocol") != nil ? d.integer(forKey: "BitMinProtocol") : nil
        syncLog = d.bool(forKey: "BitSyncLog")
        sharePage = d.string(forKey: "BitSharePage")
        let size = Fixture.Options(rows: d.integer(forKey: "BitFixtureRows"), days: d.integer(forKey: "BitFixtureDays"),
                                   pages: d.integer(forKey: "BitFixturePages"), extra: d.integer(forKey: "BitFixtureExtra"))
        fixture = d.bool(forKey: "BitFixture") || size.rows + size.days + size.pages + size.extra > 0 ? size : nil
        demo = d.bool(forKey: "BitDemo")
        demoPhotos = d.string(forKey: "BitDemoPhotos")
        demoPDF = d.string(forKey: "BitDemoPDF")
        page = d.string(forKey: "BitPage")
        font = d.string(forKey: "BitFont").map { $0 == "ny" ? .newYork : .sfPro }
        appearance = d.string(forKey: "BitAppearance")
        background = d.bool(forKey: "BitBackground")
        noWindow = d.bool(forKey: "BitNoWindow")
        openFile = d.string(forKey: "BitOpenFile")
        windowSize = d.string(forKey: "BitWindowSize").flatMap { s in
            let parts = s.split(separator: "x").compactMap { Double($0) }
            return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
        }
        collectionKind = d.string(forKey: "BitCollectionKind").flatMap(CollectionView.Kind.init(rawValue:))
        collectionGroup = d.string(forKey: "BitCollectionGroup")
        delayImages = d.double(forKey: "BitDelayImages")
        show = d.string(forKey: "BitShow")
        query = d.string(forKey: "BitQuery")
        snapshot = d.string(forKey: "BitSnapshot")
        quitAfterSnapshot = d.bool(forKey: "BitQuitAfterSnapshot")
        snapshotChrome = d.bool(forKey: "BitSnapshotChrome")
        caretAfter = d.string(forKey: "BitCaretAfter")
        selectThrough = d.string(forKey: "BitSelectThrough")
        scrollFraction = d.double(forKey: "BitScrollFraction")
        images = d.string(forKey: "BitImages")
        inputSource = d.string(forKey: "BitInputSource")
        tripTextKit1 = d.bool(forKey: "BitTripTextKit1")
        bench = Set((d.string(forKey: "BitBench") ?? "").split(separator: ",").map(String.init))
        quitAfterBench = d.bool(forKey: "BitQuitAfterBench")
        exportPDF = d.string(forKey: "BitExportPDF")
        template = d.string(forKey: "BitTemplate") ?? PrintTemplate.simple.rawValue
        exportMarkdown = d.string(forKey: "BitExportMarkdown")
    }

    /// A scratch store keeps its sync token in its own `meta` table, not the Keychain.
    var isScratch: Bool { databaseURL != nil }

    /// The sync log file: next to a scratch store (the Simulator's stderr isn't kept).
    var syncLogURL: URL? { databaseURL.map { URL(fileURLWithPath: $0.path + ".synclog") } }

    /// Sync and share links stay off for benchmarks and exports at launch
    /// (clean numbers, and a run that quits soon after).
    var startsSync: Bool { bench.isEmpty && exportPDF == nil && exportMarkdown == nil }
}
