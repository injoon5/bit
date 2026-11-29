import Foundation
import BitKit

enum Export {
    /// Writes a zip of `.md` files (all pages, or one page and its subtree)
    /// into a temp folder; `name` (a title) names the folder and the zip.
    static func zip(rootId: String?, name: String) async throws -> URL {
        try await zip(pages: App.store.pagesForExport(), rootId: rootId, name: MarkdownExporter.fileName(name))
    }

    @concurrent
    private static func zip(pages: [Page], rootId: String?, name: String) async throws -> URL {
        let files = MarkdownExporter.files(for: pages, rootId: rootId)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bit-export-\(UUID().uuidString)")
        let folder = base.appendingPathComponent(name)
        try MarkdownExporter.write(files, to: folder)
        return try MarkdownExporter.zip(folder, to: base.appendingPathComponent("\(name).zip"))
    }

    /// One page as a `.md` file with front matter (Share, drag to Finder),
    /// in a fresh temp folder, named after its title. Its subpages aren't in it.
    static func markdownFile(_ id: String) -> URL? {
        guard let page = App.store.page(id) else { return nil }
        let parent = page.parentId.flatMap { App.store.page($0) }
        guard let file = MarkdownExporter.files(for: [page] + (parent.map { [$0] } ?? []), rootId: id).first(where: { !$0.path.contains("/") || $0.path.hasPrefix("Journal/") }) else { return nil }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-share-\(UUID().uuidString)")
        let url = dir.appendingPathComponent((file.path as NSString).lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(file.contents.utf8).write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static var allName: String {
        "bit \(DailyNotes.today())"
    }
}
