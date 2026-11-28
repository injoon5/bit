import AppKit
import UniformTypeIdentifiers
import BitTextKit

/// File ▸ Export as PDF… : Typst, A4.
enum PDFExport {
    static func run(markdown: String, font: PageFont, from window: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "\(window?.title ?? "Untitled").pdf"
        guard let window else { return }
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                do {
                    let result = try await PDFRendering.render(markdown: markdown, font: font)
                    try result.pdf.write(to: url)
                } catch {
                    _ = await NSAlert(error: error).beginSheetModal(for: window)
                }
            }
        }
    }
}
