import Foundation

/// Share links on the device side (M4, D12): makes the server match each
/// page's synced `share` field.
///
/// - **Snapshot:** uploaded once per link (again only through `publish`).
/// - **Live:** uploaded again whenever the page changed since the last upload.
/// - **Off** (the field cleared, here or on another device, or the page
///   trashed): what this device uploaded is deleted. A device that never
///   comes back online leaves it to the server's share GC.
/// - Images: the server answers which blobs it lacks; they're uploaded and
///   the page is put once more, so a shared page never points at a missing image.
///
/// What this device last uploaded is kept in `meta` (`share.uploaded.<id>` =
/// `slug|updatedAt|mode`). Rendering is the app's (`HTMLRenderer` + math SVG).
public actor ShareSync {
    /// `server`: the server's features (`icons`: it serves the brand icons, M7-7).
    public typealias Renderer = @Sendable (_ page: Page, _ slug: String, _ server: Set<String>) -> (html: String, blobs: [String])

    let store: Store
    let transport: any SyncTransport
    let render: Renderer

    public init(store: Store, transport: any SyncTransport, render: @escaping Renderer) {
        self.store = store
        self.transport = transport
        self.render = render
    }

    /// The server's features, asked once (a failed ask is asked again next time).
    private var features: Set<String>?
    private func serverFeatures() async -> Set<String> {
        if let features { return features }
        guard let f = try? await transport.features() else { return [] }
        features = f
        return f
    }

    static let metaPrefix = "share.uploaded."
    static func metaKey(_ id: String) -> String { metaPrefix + id }

    public struct Pass: Sendable, Equatable {
        public var uploaded: [String] = []
        public var deleted: [String] = []
        public var failed: [String] = []
    }

    /// One pass: upload what's new or changed, delete what's off.
    @discardableResult
    public func reconcile() async -> Pass {
        var pass = Pass()
        let shared = store.sharedPages()
        for page in shared {
            guard let setting = ShareSetting(page.share) else { continue }
            let last = store.meta(Self.metaKey(page.id))?.split(separator: "|").map(String.init) ?? []
            let lastSlug = last.first, lastTime = last.count > 1 ? Double(last[1]) ?? 0 : 0
            let changed = page.updatedAt.timeIntervalSince1970 > lastTime + 0.001
            guard lastSlug != setting.slug || (setting.mode == .live && changed) else { continue }
            do {
                if let old = lastSlug, old != setting.slug { try await transport.deleteShare(old) }   // a new link
                try await publish(page)
                pass.uploaded.append(setting.slug)
            } catch {
                pass.failed.append(setting.slug)
            }
        }
        let live = Set(shared.map(\.id))
        for key in store.metaKeys(prefix: Self.metaPrefix) {
            let id = String(key.dropFirst(Self.metaPrefix.count))
            guard !live.contains(id), let slug = store.meta(key)?.split(separator: "|").first.map(String.init) else { continue }
            do {
                try await transport.deleteShare(slug)
                store.setMeta(key, nil)
                pass.deleted.append(slug)
            } catch {
                pass.failed.append(slug)
            }
        }
        return pass
    }

    /// Renders and uploads one page now (Update Snapshot, and `reconcile`).
    public func publish(_ id: String) async throws {
        guard let page = store.page(id) else { return }
        try await publish(page)
    }

    func publish(_ page: Page) async throws {
        guard let setting = ShareSetting(page.share) else { return }
        let (html, blobs) = render(page, setting.slug, await serverFeatures())
        let missing = try await transport.putShare(setting.slug, pageId: page.id, html: html, blobs: blobs)
        if !missing.isEmpty {
            for sha in missing {
                guard let url = store.localBlob(sha), let data = try? Data(contentsOf: url) else { continue }
                try await transport.putBlob(sha, data: data, mime: store.blob(sha)?.mime ?? "application/octet-stream")
            }
            _ = try await transport.putShare(setting.slug, pageId: page.id, html: html, blobs: blobs)
        }
        store.setMeta(Self.metaKey(page.id), "\(setting.slug)|\(page.updatedAt.timeIntervalSince1970)|\(setting.mode.rawValue)")
    }

    /// A link you choose: claimed on the server first (throws `.conflict`
    /// if another page holds it), then written to the page.
    public func claim(_ slug: String, for id: String) async throws {
        guard ShareSetting.isValid(slug), let page = store.page(id), let current = ShareSetting(page.share) else { return }
        let (html, blobs) = render(page, slug, await serverFeatures())
        _ = try await transport.putShare(slug, pageId: id, html: html, blobs: blobs)
        try await store.setShare(id, ShareSetting(mode: current.mode, slug: slug))
    }
}
