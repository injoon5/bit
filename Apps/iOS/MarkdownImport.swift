import UIKit
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// Markdown files coming in (M6-7): the Library's Import Markdown… (the
/// Files picker, several files) and `.md` files pasted or dropped into a
/// page. Each file becomes a page; its front matter becomes properties
/// (`Store.importMarkdown`).
@MainActor
final class MarkdownImport: NSObject, UIDocumentPickerDelegate {
    static let types: [UTType] = [UTType(filenameExtension: "md", conformingTo: .plainText), UTType("net.daringfireball.markdown"), .plainText]
        .compactMap { $0 }

    private let parentId: String?
    private let done: ([Page]) -> Void
    private static var current: MarkdownImport?

    private init(parentId: String?, done: @escaping ([Page]) -> Void) {
        self.parentId = parentId
        self.done = done
    }

    /// Import Markdown…: the Files picker; the pages go under `parentId` (nil: the top level).
    static func pick(from host: UIViewController, parentId: String? = nil, done: @escaping ([Page]) -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        let session = MarkdownImport(parentId: parentId, done: done)
        current = session
        picker.delegate = session
        host.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let parent = parentId, done = done
        Self.current = nil
        Task { @MainActor in done(await Self.importFiles(urls, parentId: parent)) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { Self.current = nil }

    /// Pages from files, in order (a file that can't be read as text is skipped).
    static func importFiles(_ urls: [URL], parentId: String? = nil) async -> [Page] {
        var pages: [Page] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { continue }
            if let page = try? await App.store.importMarkdown(text, fileName: url.lastPathComponent, parentId: parentId) { pages.append(page) }
        }
        if !pages.isEmpty { Haptics.success() }
        return pages
    }

    /// Whether a file name or type is markdown (not just any text).
    static func isMarkdown(_ provider: NSItemProvider) -> Bool {
        let name = (provider.suggestedName ?? "").lowercased()
        return name.hasSuffix(".md") || name.hasSuffix(".markdown")
            || provider.registeredContentTypes.contains { $0.preferredFilenameExtension == "md" || $0.identifier == "net.daringfireball.markdown" }
    }

    /// `.md` files from a paste or a drop: each becomes a page under `parentId`.
    static func importProviders(_ providers: [NSItemProvider], parentId: String?) async -> [Page] {
        var urls: [URL] = []
        for p in providers where isMarkdown(p) {
            let type = p.registeredContentTypes.first { $0.conforms(to: .plainText) || $0.preferredFilenameExtension == "md" } ?? .plainText
            if let url = await copy(p, type: type) { urls.append(url) }
        }
        return await importFiles(urls, parentId: parentId)
    }

    private static func copy(_ provider: NSItemProvider, type: UTType) async -> URL? {
        let suggested = provider.suggestedName
        return await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                // The file goes away when this returns: keep a copy.
                guard let url else { return c.resume(returning: nil) }
                let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                    .appendingPathComponent(suggested.map { $0.hasSuffix(".md") ? $0 : $0 + ".md" } ?? url.lastPathComponent)
                do {
                    try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: copy)
                    c.resume(returning: copy)
                } catch { c.resume(returning: nil) }
            }
        }
    }
}
