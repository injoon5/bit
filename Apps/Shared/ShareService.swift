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
    private var pending: [String: Task<Void, Never>] = [:]
    /// What this device last uploaded per page: `slug|updatedAt|mode`.
    private static func metaKey(_ id: String) -> String { "share.uploaded." + id }

    /// The public URL of a slug.
    func url(_ slug: String) -> URL { SyncController.shared.server.appendingPathComponent("s/\(slug)") }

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
            if let arg = UserDefaults.standard.string(forKey: "BitSharePage") {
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

    /// Uploads what needs uploading; deletes what this device shared and no longer does.
    private func reconcile(_ pages: [SharedPageState]) {
        guard SyncController.shared.isSignedIn else { return }
        let live = Set(pages.map(\.id))
        for p in pages {
            guard let setting = ShareSetting(p.share) else { continue }
            let last = App.store.meta(Self.metaKey(p.id))?.split(separator: "|").map(String.init) ?? []
            let lastSlug = last.first, lastTime = last.count > 1 ? Double(last[1]) ?? 0 : 0
            if lastSlug != setting.slug {
                if let old = lastSlug { Task { try? await self.delete(slug: old) } }      // the link changed
                schedule(p.id, delay: 0)
            } else if setting.mode == .live, p.updatedAt.timeIntervalSince1970 > lastTime + 0.5 {
                schedule(p.id, delay: 2)
            }
        }
        // Turned off (here or on another device): remove what this device put up.
        for key in App.store.metaKeys(prefix: "share.uploaded.") {
            let id = String(key.dropFirst("share.uploaded.".count))
            guard !live.contains(id), let slug = App.store.meta(key)?.split(separator: "|").first.map(String.init) else { continue }
            Task {
                do {
                    try await self.delete(slug: slug)
                    App.store.setMeta(key, nil)
                } catch { /* offline: the next change retries, the server GC is the backstop */ }
            }
        }
    }

    private func schedule(_ id: String, delay: Double) {
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            try? await self?.publish(id)
        }
    }

    /// Renders and uploads the page now (Update Snapshot, and the automatic uploads).
    func publish(_ id: String) async throws {
        guard let page = App.store.page(id), let setting = ShareSetting(page.share) else { return }
        let (html, blobs) = Self.render(page, slug: setting.slug)
        var missing = try await put(slug: setting.slug, pageId: id, html: html, blobs: blobs)
        if !missing.isEmpty {
            // Images the server doesn't have yet: upload them, then once more.
            try await uploadBlobs(missing)
            missing = try await put(slug: setting.slug, pageId: id, html: html, blobs: blobs)
        }
        App.store.setMeta(Self.metaKey(id), "\(setting.slug)|\(page.updatedAt.timeIntervalSince1970)|\(setting.mode.rawValue)")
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
        let options = HTMLRenderer.Options(
            serif: page.font == PageFont.newYork.rawValue,
            properties: properties,
            math: { latex, display in mathSVG(latex, display: display) },
            image: { src in AttachmentServices.sha(src).map { "/s/\(slug)/b/\($0)" } },
            collection: collection,
            footer: "Shared from bit · \(DailyNotes.isoDate(page.updatedAt))")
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

    // MARK: - HTTP

    private func request(_ path: String, method: String) throws -> URLRequest {
        guard let token = SyncController.shared.credentials?.token else { throw SyncError.unauthorized }
        var r = URLRequest(url: SyncController.shared.server.appendingPathComponent(path))
        r.httpMethod = method
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.timeoutInterval = 30
        return r
    }

    /// `PUT /api/share/<slug>`: returns the blobs the server didn't have.
    private func put(slug: String, pageId: String, html: String, blobs: [String]) async throws -> [String] {
        var r = try request("api/share/\(slug)", method: "PUT")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["pageId": pageId, "html": html, "blobs": Array(Set(blobs))])
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 409 { throw ShareError.slugTaken }
        guard status == 200 else { throw SyncError.server(status) }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["missing"] as? [String] ?? []
    }

    func delete(slug: String) async throws {
        let r = try request("api/share/\(slug)", method: "DELETE")
        let (_, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 204 || status == 404 else { throw SyncError.server(status) }
    }

    private func uploadBlobs(_ shas: [String]) async throws {
        guard let token = SyncController.shared.credentials?.token else { return }
        let transport = HTTPSyncTransport(base: SyncController.shared.server, token: token)
        for sha in shas {
            guard let url = App.store.localBlob(sha), let data = try? Data(contentsOf: url) else { continue }
            try await transport.putBlob(sha, data: data, mime: App.store.blob(sha)?.mime ?? "application/octet-stream")
        }
    }

    enum ShareError: LocalizedError {
        case slugTaken
        var errorDescription: String? { "That link is already used by another page." }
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

    /// A link you choose (`bit.ij5.dev/s/<slug>`): checked on the server first.
    func setSlug(_ slug: String, for id: String) async throws {
        guard ShareSetting.isValid(slug), let page = App.store.page(id), let current = ShareSetting(page.share) else { return }
        let (html, blobs) = Self.render(page, slug: slug)
        _ = try await put(slug: slug, pageId: id, html: html, blobs: blobs)      // claims it, or throws slugTaken
        try await App.store.setShare(id, ShareSetting(mode: current.mode, slug: slug))
    }
}
