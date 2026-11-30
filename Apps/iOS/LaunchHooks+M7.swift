import UIKit
import BitKit
import BitTextKit

/// `-BitShow` checks and screenshots for M7 on a `-BitSeed` store (tools/README.md):
/// - `revert`: the sample page with an older version kept, its Revert To sheet open (M7-6)
/// - `photos`: makes "Photos" once (single images with captions, galleries, set widths) and opens it;
///   later launches on the same store reach it with `-BitPage Photos` (the `pagescroll` bench)
@MainActor
enum M7Show {
    static let shows: Set<String> = ["revert", "photos"]

    static func run(_ what: String, library: LibraryViewController) async {
        if what == "photos" {
            let id = await photosPage()
            library.navigationController?.pushViewController(EditorViewController(pageId: id), animated: false)
            return
        }
        guard let sample = App.page(matching: SampleDocuments.Titles.sample) else { return }
        let editor = EditorViewController(pageId: sample.id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(600))
        if what == "revert" {
            // An older version: one line changed, one taken out, one more at the end.
            var lines = (App.store.page(sample.id)?.body ?? "").components(separatedBy: "\n")
            if lines.count > 12 {
                lines[3] = lines[3] + " (an earlier wording)"
                lines.remove(at: 8)
            }
            lines.append("A closing line that was cut later.")
            try? await App.store.addRevision(sample.id, body: lines.joined(separator: "\n"), reason: .edit)
            guard let r = App.store.revisions(sample.id).first else { return }
            editor.showRevision(r)
        }
    }

    static let photosTitle = "Photos"

    /// "Photos": twelve sections, each a single image with a caption, a line of
    /// text and a gallery of three with a caption; every third image has a width.
    static func photosPage() async -> String {
        if let p = App.page(matching: photosTitle), p.title == photosTitle { return p.id }
        var body = "# \(photosTitle)\nPictures from a long walk, to check images, widths and captions.\n"
        var n = 0
        func image(_ w: Int, _ h: Int) async -> String {
            n += 1
            let hue = CGFloat((n * 37) % 360) / 360
            let size = CGSize(width: w, height: h)
            let img = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).image { ctx in
                let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor,
                              UIColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.45, alpha: 1).cgColor] as CFArray
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
                ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
                UIColor(white: 1, alpha: 0.35).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: size.width * 0.6, y: size.height * 0.15, width: size.height * 0.3, height: size.height * 0.3))
                let label = NSAttributedString(string: "\(n)", attributes: [.font: UIFont.systemFont(ofSize: size.height * 0.2, weight: .bold),
                                                                             .foregroundColor: UIColor(white: 1, alpha: 0.85)])
                label.draw(at: CGPoint(x: size.width * 0.06, y: size.height * 0.68))
            }
            guard let data = img.jpegData(compressionQuality: 0.8),
                  let line = await AttachmentServices.store(data, mime: "image/jpeg", name: "Walk \(n).jpg") else { return "" }
            // Every third image gets a width (M7-3): `![name|320](blob:…)`.
            if n % 3 == 0, let close = line.range(of: "](") { return line.replacingCharacters(in: close, with: "|240](") }
            return line
        }
        let places = ["The harbor at dusk", "Up the hill", "The old market", "Under the bridge", "Rain on the square", "The last ferry",
                      "Morning fog", "A quiet street", "The lighthouse", "Fields at noon", "Back to town", "The long way home"]
        for (i, place) in places.enumerated() {
            body += "\n## \(place)\n"
            body += await image(1200, 800) + "\n*\(place)*\n"
            body += "Section \(i + 1) of the walk. The light changed every few minutes, so the same street looked new each time.\n"
            for _ in 0..<3 { body += await image(900, 900) + "\n" }
            body += "*Three views from the same corner*\n"
        }
        let page = try? await App.store.createPage(body: body)
        return page?.id ?? ""
    }
}
