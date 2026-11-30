import Foundation
import UniformTypeIdentifiers
import BitKit

/// Markdown files into pages (M6-7): front matter becomes properties
/// (`Store.importMarkdown`). Dropped, pasted and picked files (both apps).
enum MarkdownImport {
    /// What the open panels and pickers offer: Markdown and plain text.
    static let types: [UTType] = [UTType("net.daringfireball.markdown"), .plainText].compactMap { $0 }

    /// Whether a file reads as text to import (by its type, from its extension).
    static func isImportable(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if ext == "md" || ext == "markdown" { return true }
        return UTType(filenameExtension: ext).map { $0.conforms(to: .plainText) } ?? false
    }

    /// One page per file under `parent` (a collection: rows), in order; the new pages' ids.
    @MainActor
    static func run(_ urls: [URL], parent: String?, after: String? = nil) async -> [String] {
        var ids: [String] = []
        for url in urls where isImportable(url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { continue }
            let clean = text.replacingOccurrences(of: "\r\n", with: "\n")
            if let page = try? await App.store.importMarkdown(clean, fileName: url.lastPathComponent, parentId: parent, after: ids.last ?? after) {
                ids.append(page.id)
            }
        }
        return ids
    }
}
