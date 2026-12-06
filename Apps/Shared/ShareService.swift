import Foundation
import BitKit
import BitTextKit
import TypstKit

/// Share links. Aa ▸ Share sets the page's synced `share` field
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
/// from the embedded Typst) and the Worker only stores it.
@MainActor
final class ShareService {
    static let shared = ShareService()

    private var observation: StoreObservation?

    /// A share's page and its copied images, as the Worker routes them.
    nonisolated private static func path(_ slug: String) -> String { "s/\(slug)" }
    nonisolated private static func blobPath(_ slug: String, sha: String) -> String { "s/\(slug)/b/\(sha)" }

    nonisolated static func url(_ slug: String) -> URL { SyncController.serverURL.appendingPathComponent(path(slug)) }

    /// A slug's link as the share controls show it: host, port and path, no scheme.
    static func displayLink(_ slug: String) -> String {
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
        observation = App.store.observeShared { [weak self] _ in self?.reconcile() }
        // Sign-in may finish after launch (a dev sign-in, Settings): the passes
        // before it had no server, so one runs then.
        accountObserver = NotificationCenter.default.addObserver(forName: SyncController.accountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconcile() }
        }
    }

    private var accountObserver: NSObjectProtocol?

    /// The uploader for the signed-in server (BitKit's `ShareSync`).
    private var sync: ShareSync? {
        guard let token = SyncController.shared.credentials?.token else { return nil }
        if let cached, cached.token == token { return cached.sync }
        let s = ShareSync(store: App.store, transport: HTTPSyncTransport(base: SyncController.serverURL, token: token),
                          render: { page, slug, server in ShareService.render(page, slug: slug, server: server) },
                          file: { ShareMedia.file($0) })
        cached = (token, s)
        return s
    }
    private var cached: (token: String, sync: ShareSync)?
    private var pass: Task<Void, Never>?

    /// A change to a shared page (or the account): one pass after the edits settle.
    private func reconcile() {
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

    nonisolated static func render(_ page: Page, slug: String, server: Set<String> = []) -> (html: String, blobs: [String]) {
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
            image: { _ in nil },
            collection: collection,
            footer: "Shared from bit, \(DailyNotes.isoDate(page.updatedAt))")
        // Links to pages that are shared too go to their share.
        options.pageURL = { id in
            App.store.page(id).flatMap { ShareSetting($0.share) }.map { url($0.slug).absoluteString }
        }
        options.url = url(slug).absoluteString
        options.pageId = page.id
        // The brand icons, where the server serves them (an older server doesn't).
        options.icons = server.contains("icons")
        // Link previews: the page's first image (it is copied into the share), else a card
        // with its title, made for shares only (`ShareMedia`) and copied the same way.
        let firstImage = PageText.attachments(page.body).lazy.compactMap { attachment($0.source) }.first { $0.isImage }?.sha
        let card = firstImage == nil ? ShareMedia.card(title: PageText.title(fromBody: page.body)) : nil
        options.ogImage = (firstImage ?? card)
            .map { SyncController.serverURL.appendingPathComponent(blobPath(slug, sha: $0)).absoluteString }
        var out = HTMLRenderer.render(body, options: options)
        if let card { out.blobs.append(card) }
        return out
    }

    /// A formula as SVG from the embedded Typst (the print math font), sized
    /// in em so it scales with the text; drawn in `currentColor` by the CSS.
    nonisolated static func mathSVG(_ latex: String, display: Bool) -> String? {
        let size: Double = 11
        let source = MathTypst.source(latex, display: display, size: size, for: .svg)
        guard var svg = try? Typst.svgSync(source, fonts: MathTypst.fonts) else { return nil }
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
        // Attachments by the blob's type: images (a JPEG copy when browsers can't show the
        // original), files as downloads; one the server refused stays a plain name.
        let refused = App.store.refusedBlobs()
        let attachment: @Sendable (String) -> HTMLRenderer.Options.Attachment? = { src in
            guard let sha = BlobRef.sha(of: src), !refused.contains(sha) else { return nil }
            func served(_ s: String, image: Bool) -> HTMLRenderer.Options.Attachment {
                .init(url: "/" + blobPath(slug, sha: s), sha: s, isImage: image)
            }
            // Not on this device yet (another device added it): an image, most likely.
            guard let info = App.store.blob(sha) else { return served(sha, image: true) }
            guard info.isImage else { return served(sha, image: false) }
            if ShareMedia.webImageTypes.contains(info.mime.lowercased()) { return served(sha, image: true) }
            return ShareMedia.webCopy(of: sha).map { served($0, image: true) } ?? served(sha, image: false)
        }
        options.attachment = attachment
