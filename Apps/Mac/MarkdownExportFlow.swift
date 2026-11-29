import AppKit
import BitKit
import UniformTypeIdentifiers

/// File ▸ Export as Markdown… : a zip of `.md` files with front matter (§16.7).
enum MarkdownExportFlow {
    static func run(rootId: String?, name: String, window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = "\(MarkdownExporter.fileName(name)).zip"
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let pages = App.store.pagesForExport()
                    let zip = try await Export.zip(pages: pages, rootId: rootId, name: MarkdownExporter.fileName(name))
                    try? FileManager.default.removeItem(at: url)
                    try FileManager.default.moveItem(at: zip, to: url)
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } catch {
                    if let window { _ = await NSAlert(error: error).beginSheetModal(for: window) }
                }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }
}
