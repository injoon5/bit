import UIKit
import BitTextKit

/// Export as PDF: Typst, A4, then the share sheet.
enum PDFExport {
    static func run(markdown: String, font: PageFont, from controller: UIViewController) {
        Task { @MainActor in
            do {
                let result = try await PDFRendering.render(markdown: markdown, font: font)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(controller.title ?? "Page").pdf")
                try result.pdf.write(to: url)
                let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                share.popoverPresentationController?.sourceItem = controller.navigationItem.rightBarButtonItems?.first
                controller.present(share, animated: true)
            } catch {
                let alert = UIAlertController(title: "Couldn't export", message: "\(error)", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                controller.present(alert, animated: true)
            }
        }
    }
}
