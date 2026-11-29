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

    static var allName: String {
        "bit \(DailyNotes.today())"
    }
}
