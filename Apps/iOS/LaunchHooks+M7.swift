import UIKit
import BitKit
@_spi(Checks) import BitTextKit

/// `-BitShow` checks and screenshots for M7 on a `-BitSeed` store (tools/README.md):
/// - `revert`: the sample page with an older version kept, its Revert To sheet open (M7-6)
/// - `gallerymove`: on "Photos", drags without gestures: a gallery's first image after its third, the
///   second section's single image into the first gallery, then undoes both (logs `BITCHECK gallerymove:`)
/// - `headings`: makes "Trip plan" (headings, a link to its own heading) and "Heading links" (links to
///   Trip plan's headings) once, and opens "Heading links"; `headingcomplete` also types `[[Trip plan#d` there
/// - `gallerydrop`: on "Photos", the drop bar a drag of the first gallery's first image shows past its third
/// - `photos`: makes "Photos" once (single images with captions, galleries, set widths) and opens it;
///   later launches on the same store reach it with `-BitPage Photos` (the `pagescroll` bench)
@MainActor
enum M7Show {
    static let shows: Set<String> = ["revert", "photos", "gallerymove", "gallerydrop", "headings", "headingcomplete"]

    static func run(_ what: String, library: LibraryViewController) async {
        if what == "headings" || what == "headingcomplete" {
            let id = await headingPages()
            let editor = EditorViewController(pageId: id)
            library.navigationController?.pushViewController(editor, animated: false)
            if what == "headingcomplete" {
                try? await Task.sleep(for: .milliseconds(800))
                let tv = editor.textView
                tv.becomeFirstResponder()
                tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
                tv.insertText("\n[[Trip plan#d")
            }
            return
        }
        if what == "photos" || what == "gallerymove" || what == "gallerydrop" {
            let id = await photosPage()
            let editor = EditorViewController(pageId: id)
            library.navigationController?.pushViewController(editor, animated: false)
            if what == "gallerymove" { await checkGalleryMove(editor) }
            if what == "gallerydrop" {
                try? await Task.sleep(for: .milliseconds(800))
                let tv = editor.textView
                let src = tv.attachmentSources()
                if src.count > 3, let a = tv.attachmentRect(src[1]), let c = tv.attachmentRect(src[3]) {
                    tv.showImageDrop(from: CGPoint(x: a.midX, y: a.midY), to: CGPoint(x: c.maxX - 4, y: c.midY))
                }
            }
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

    private static func checkGalleryMove(_ editor: EditorViewController) async {
        func log(_ s: String) { FileHandle.standardError.write(Data("BITCHECK gallerymove: \(s)\n".utf8)) }
        try? await Task.sleep(for: .milliseconds(800))
        let tv = editor.textView
        func names() -> [String] {
            tv.text.components(separatedBy: "\n").compactMap { l in
                l.hasPrefix("![") ? String(l.dropFirst(2).prefix { $0 != "]" && $0 != "|" }).replacingOccurrences(of: "Walk ", with: "") : nil
            }.prefix(8).map { $0.replacingOccurrences(of: ".jpg", with: "") }
        }
        log("before \(names())")
        let src = tv.attachmentSources()
        guard src.count > 5, let a = tv.attachmentRect(src[1]), let c = tv.attachmentRect(src[3]) else { return log("no gallery") }
        let center = { (r: CGRect) in CGPoint(x: r.midX, y: r.midY) }
        let bar = tv.checkImageDrop(from: center(a), to: CGPoint(x: c.maxX - 4, y: c.midY))
        log("2 after 4: \(names()), drawn \(tv.drawnGalleries().prefix(4)), indicator \(bar.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none")")
        try? await Task.sleep(for: .milliseconds(300))
        guard let single = tv.attachmentRect(src[4]), let g = tv.attachmentRect(tv.attachmentSources()[1]) else { return }
        let bar2 = tv.checkImageDrop(from: center(single), to: CGPoint(x: g.minX + 4, y: g.midY))
        log("5 before 3: \(names()), indicator \(bar2.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none"), undo “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
        tv.undoManager?.undo()
        try? await Task.sleep(for: .milliseconds(300))
        log("after one undo \(names()), can undo \(tv.undoManager?.canUndo ?? false), manager \(tv.undoManager.map { String(describing: type(of: $0)) } ?? "nil")")
        tv.undoManager?.undo()
        try? await Task.sleep(for: .milliseconds(300))
        log("after two undos \(names()) drawn \(tv.drawnGalleries().prefix(4))")
    }

    /// "Trip plan" and "Heading links" (M7-1), made once; returns "Heading links".
    static func headingPages() async -> String {
        if let p = App.page(matching: "Heading links"), p.title == "Heading links" { return p.id }
        guard let trip = try? await App.store.createPage(body: "# Trip plan\nThree days by the sea.\n") else { return "" }
        var body = "# Trip plan\nThree days by the sea. Pack light: see \(PageLink.markdown(id: trip.id, title: nil, heading: "Packing")).\n"
        for (day, text) in [("Day 1", "Arrive at noon, walk the harbor, early dinner."), ("Day 2", "The lighthouse in the morning, the market after."),
                            ("Day 3", "A slow breakfast, the last ferry home.")] {
            body += "\n## \(day)\n" + Array(repeating: text, count: 6).joined(separator: "\n") + "\n"
        }
        body += "\n## Packing\n- [ ] Rain jacket\n- [ ] Charger\n- [ ] A book\n"
        _ = try? await App.store.updateBody(trip.id, body: body)
        let links = "# Heading links\nThe second day: \(PageLink.markdown(id: trip.id, title: "Trip plan", heading: "Day 2")).\n"
            + "What to bring: \(PageLink.markdown(id: trip.id, title: "Trip plan", heading: "Packing")).\n"
        return (try? await App.store.createPage(body: links))?.id ?? ""
    }
}
