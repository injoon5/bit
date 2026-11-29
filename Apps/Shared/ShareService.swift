import Foundation
import BitKit
import BitTextKit
import TypstKit

/// Share links (M4, D12). Aa ▸ Share sets the page's synced `share` field
/// (`snapshot:<slug>` / `live:<slug>`, nil = Off); this uploads to match it:
///
/// - **Snapshot:** rendered and uploaded once (again only from Update Snapshot).
/// - **Live:** re-uploaded when the page changes (debounced), on any device
///   that has it open or edits it.
/// - **Off:** the share is deleted on the server (its copied images with it).
///   If this device is offline, the server's share GC removes it later
///   (the synced field no longer points at it).
///
/// The page is rendered here (`HTMLRenderer`, the editor's parse; math as SVG
/// from the embedded Typst) and the Worker only stores it (PLAN §5).
@MainActor
final class ShareService {
    static let shared = ShareService()

    private var observation: StoreObservation?

    /// The public URL of a slug.
    func url(_ slug: String) -> URL { SyncController.shared.server.appendingPathComponent("s/\(slug)") }

    /// A slug's link as the share controls show it: host, port and path, no scheme.
    func displayLink(_ slug: String) -> String {
        let url = url(slug)
        return (url.host() ?? "") + (url.port.map { ":\($0)" } ?? "") + url.path(percentEncoded: false)
    }

    /// Aa ▸ Share's choices, in order (Off is nil).
    static let modes: [(title: String, mode: ShareSetting.Mode?)] = [("Off", nil), ("Snapshot", .snapshot), ("Live", .live)]

    static func modeIndex(_ setting: ShareSetting?) -> Int {
        modes.firstIndex { $0.mode == setting?.mode } ?? 0
    }

    func start() {
        guard observation == nil else { return }
        observation = App.store.observeShared { [weak self] pages in
            self?.latest = pages
            self?.reconcile(pages)
        }
        // Sign-in may finish after launch (and the first pass skipped everything).
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self else { return }
            self.reconcile(self.latest)
            // Tests on a scratch store: `-BitSharePage "<title>[:snapshot|live|off]"`.
            if let arg = LaunchOptions.current.sharePage {
                let parts = arg.split(separator: ":").map(String.init)
                if let page = App.store.summaries().first(where: { $0.title.localizedCaseInsensitiveContains(parts[0]) }) {
                    let mode = parts.count > 1 ? (parts[1] == "off" ? nil : ShareSetting.Mode(rawValue: parts[1])) : .live
                    let s = self.setMode(mode, for: page.id)
                    print("BITSHARE \(page.title) \(s.map { self.url($0.slug).absoluteString } ?? "off")")
                }
            }
        }
    }

    private var latest: [SharedPageState] = []

    /// The uploader for the signed-in server (BitKit's `ShareSync`).
    private var sync: ShareSync? {
        guard let token = SyncController.shared.credentials?.token else { return nil }
        if let cached, cached.token == token { return cached.sync }
        let s = ShareSync(store: App.store, transport: HTTPSyncTransport(base: SyncController.shared.server, token: token),
                          render: { page, slug in ShareService.render(page, slug: slug) })
        cached = (token, s)
        return s
    }
    private var cached: (token: String, sync: ShareSync)?
    private var pass: Task<Void, Never>?

    /// A change to a shared page: one pass after the edits settle (Live), or at once.
    private func reconcile(_ pages: [SharedPageState]) {
        pass?.cancel()
        pass = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let sync = self?.sync else { return }
            await sync.reconcile()
        }
    }

    /// One pass now, without the debounce (the app is going to sleep).
    func flushNow() async {
        pass?.cancel()
        guard let sync else { return }
        await sync.reconcile()
    }

    /// Update Snapshot.
    func publish(_ id: String) async throws {
        try await sync?.publish(id)
    }

    // MARK: - Rendering

    nonisolated static func render(_ page: Page, slug: String) -> (html: String, blobs: [String]) {
        let schema = App.store.schema(forRow: page.id)
        let properties = page.propertyRows(schema: schema).compactMap { row -> (name: String, value: PropValue)? in
            guard let v = row.value, !v.isEmpty || v.type == .checkbox else { return nil }
            return (row.def.name, v)
        }
        let collection: @Sendable (String) -> CollectionSnapshot? = { id in
            guard let p = App.store.page(id), p.kind == .collection else { return nil }
            return CollectionSnapshot(page: p, rows: App.store.collectionRows(id))
        }
        var body = page.body
        // A collection page shows its rows under its text.
        if page.kind == .collection { body += "\n" + CollectionEmbed.markdown(collection: page.id, view: "table") + "\n" }
        var options = HTMLRenderer.Options(
            serif: page.font == PageFont.newYork.rawValue,
            properties: properties,
            math: { latex, display in mathSVG(latex, display: display) },
            image: { src in AttachmentServices.sha(src).map { "/s/\(slug)/b/\($0)" } },
            collection: collection,
            footer: "Shared from bit, \(DailyNotes.isoDate(page.updatedAt))")
        let server = SyncController.serverURL
        // Links to pages that are shared too go to their share (10-1).
        options.pageURL = { id in
            App.store.page(id).flatMap { ShareSetting($0.share) }.map { server.appendingPathComponent("s/\($0.slug)").absoluteString }
        }
        options.url = server.appendingPathComponent("s/\(slug)").absoluteString
        // Link previews: the page's first image (it is copied into the share).
        options.ogImage = PageText.firstImage(page.body).flatMap(AttachmentServices.sha)
            .map { server.appendingPathComponent("s/\(slug)/b/\($0)").absoluteString }
        return HTMLRenderer.render(body, options: options)
    }

    /// A formula as SVG from the embedded Typst (the print math font), sized
    /// in em so it scales with the text; drawn in `currentColor` by the CSS.
    nonisolated static func mathSVG(_ latex: String, display: Bool) -> String? {
        let size: Double = 11
        let fonts = BitFonts.printFontURLs.filter { $0.lastPathComponent.hasPrefix("NewCM") }
        let source = """
        #set page(width: auto, height: auto, margin: 0pt)
        #set text(size: \(size)pt, font: "New Computer Modern", top-edge: "ascender", bottom-edge: "descender")
        #show math.equation: set text(font: "New Computer Modern Math")
        \(display ? "$ \(MathConvert.typst(latex)) $" : "$\(MathConvert.typst(latex))$")
        """
        guard var svg = try? Typst.svgSync(source, fonts: fonts) else { return nil }
        // Points → em, so the formula follows the page's text size.
        for attr in ["width", "height"] {
            guard let r = svg.range(of: "\(attr)=\"([0-9.]+)pt\"", options: .regularExpression) else { continue }
            let number = svg[r].dropFirst(attr.count + 2).dropLast(3)
            if let v = Double(number) { svg.replaceSubrange(r, with: "\(attr)=\"\(String(format: "%.3f", v / size))em\"") }
        }
        if let decl = svg.range(of: #"<\?xml[^>]*\?>"#, options: .regularExpression) { svg.removeSubrange(decl) }
        return svg.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Changing the setting (Aa ▸ Share)

    /// Off / Snapshot / Live; a new link gets a random 22-character slug.
    @discardableResult
    func setMode(_ mode: ShareSetting.Mode?, for id: String) -> ShareSetting? {
        let current = App.store.page(id).flatMap { ShareSetting($0.share) }
        let setting = mode.map { ShareSetting(mode: $0, slug: current?.slug ?? ShareSetting.randomSlug()) }
        Task { try? await App.store.setShare(id, setting) }
        return setting
    }

    /// A link you choose (`bit.ij5.dev/s/<slug>`): claimed on the server first.
    func setSlug(_ slug: String, for id: String) async throws {
        guard let sync else { throw SyncError.unauthorized }
        try await sync.claim(slug, for: id)
    }
}
