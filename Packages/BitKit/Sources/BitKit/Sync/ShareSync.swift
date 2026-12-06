import Foundation

/// Share links on the device side: makes the server match each
/// page's synced `share` field.
///
/// - **Snapshot:** uploaded once per link (again only through `publish`).
/// - **Live:** uploaded again whenever the page changed since the last upload.
/// - **Off** (the field cleared, here or on another device, or the page
///   trashed): what this device uploaded is deleted. A device that never
///   comes back online leaves it to the server's share GC.
/// - Images and files: the server answers which blobs it lacks (and keeps the
///   old page meanwhile); they're uploaded and the page is put once more, so a
///   shared page doesn't point at a missing image. One the server refuses is
///   left out; one no device has uploaded yet leaves the page **pending**: it is
///   published without it and not recorded as uploaded, so the next pass tries again.
///
/// What this device last uploaded is kept in `meta` (`share.uploaded.<id>` =
/// `slug|updatedAt|mode`). Rendering is the app's (`HTMLRenderer` + math SVG).
public actor ShareSync {
    /// `server`: the server's features (`icons`: it serves the brand icons).
    public typealias Renderer = @Sendable (_ page: Page, _ slug: String, _ server: Set<String>) -> (html: String, blobs: [String])

    /// A blob's bytes and type for upload: the store's attachments, and anything the app
    /// renders only for shares (a photo's JPEG copy, a link-preview card).
    public typealias BlobFile = @Sendable (_ sha: String) -> (data: Data, mime: String)?

    let store: Store
    let transport: any SyncTransport
    let render: Renderer
    let file: BlobFile

    public init(store: Store, transport: any SyncTransport, render: @escaping Renderer, file: BlobFile? = nil) {
        self.store = store
        self.transport = transport
        self.render = render
        self.file = file ?? { [store] sha in
            guard let url = store.localBlob(sha), let data = try? Data(contentsOf: url) else { return nil }
            return (data, store.blob(sha)?.mime ?? "application/octet-stream")
        }
    }

    /// Blobs the server refused for a share (too large): left out from then on.
    private var refused: Set<String> = []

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
        /// Published, but a blob it shows isn't on the server yet (another device has it).
        public var pending: [String] = []
        /// Nothing left to retry.
        public var isDone: Bool { failed.isEmpty && pending.isEmpty }
        public init() {}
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
                if try await publish(page) { pass.uploaded.append(setting.slug) } else { pass.pending.append(setting.slug) }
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

    /// True when the page is up with every blob it shows; false when it went up without
    /// some (not recorded as uploaded, so the next pass tries again).
    @discardableResult
    func publish(_ page: Page) async throws -> Bool {
        guard let setting = ShareSetting(page.share) else { return true }
        let (html, all) = render(page, setting.slug, await serverFeatures())
        let skip = refused.union(store.refusedBlobs())
        let blobs = all.filter { !skip.contains($0) }
        var missing = try await transport.putShare(setting.slug, pageId: page.id, html: html, blobs: blobs, wait: true)
        if !missing.isEmpty {
            // Each blob on its own: one the server refuses (or a network error) doesn't stop the rest.
            var uploadFailed: (any Error)?
            for sha in missing {
                guard let (data, mime) = file(sha) else { continue }      // another device has it
                do {
                    try await transport.putBlob(sha, data: data, mime: mime)
                } catch let error as SyncError where error.isRefusal {
                    refused.insert(sha)
                    try? await store.markBlobRefused(sha)
                } catch {
                    uploadFailed = error
                }
            }
            missing = try await transport.putShare(setting.slug, pageId: page.id, html: html,
                                                   blobs: blobs.filter { !refused.contains($0) }, wait: false)
            missing.removeAll { refused.contains($0) }
            if let uploadFailed, !missing.isEmpty { throw uploadFailed }
        }
        guard missing.isEmpty else { return false }
        store.setMeta(Self.metaKey(page.id), "\(setting.slug)|\(page.updatedAt.timeIntervalSince1970)|\(setting.mode.rawValue)")
        return true
    }

    /// A link you choose: claimed on the server first (throws `.conflict`
    /// if another page holds it), then written to the page.
    public func claim(_ slug: String, for id: String) async throws {
        guard ShareSetting.isValid(slug), let page = store.page(id), let current = ShareSetting(page.share) else { return }
        let (html, blobs) = render(page, slug, await serverFeatures())
        _ = try await transport.putShare(slug, pageId: id, html: html, blobs: blobs, wait: false)
        try await store.setShare(id, ShareSetting(mode: current.mode, slug: slug))
    }
}
