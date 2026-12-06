import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// Editor screens for `-BitShow` (with `-BitFixture YES -BitPage "Kyoto in November"`):
/// `split`, `headinglink`, `linkpreview`, `imageresize`, `imagedrag`, `imagemenu`, `revisiondiff`.
extension LaunchHooks {
    /// True when `what` was one of these.
    static func showEditor(_ what: String, in wc: MainWindowController) -> Bool {
        let packing = App.store.summaries().first { $0.title == Fixture.Titles.packing }?.id
        let tv = wc.editor.textView
        let lines = tv.markdown.components(separatedBy: "\n")
        func line(_ prefix: String) -> Int? { lines.firstIndex { $0.hasPrefix(prefix) } }
        switch what {
        case "split":
            if let packing { wc.openSplit(.page(packing)) }
            benchLog("split: \(wc.isSplit) focused \(wc.pageId.flatMap { App.store.summary($0)?.title } ?? "-")")
        case "headinglink":
            if let packing { wc.openFromClick(.page(packing), heading: "shoes") }
            DispatchQueue.main.async {
                let t = wc.editor.textView
                let caret = t.selectedRange().location
                benchLog("headinglink: caret at \(caret), line starts “\((t.markdown as NSString).substring(from: caret).prefix(20))”")
            }
        case "linkpreview":
            // The second link on the page: a heading link to Packing list › Shoes.
            var links: [NSRange] = []
            tv.textStorage?.enumerateAttribute(NSAttributedString.Key("bit.link"), in: NSRange(location: 0, length: tv.textStorage?.length ?? 0)) { v, r, _ in
                if v != nil { links.append(r) }
            }
            guard links.count > 1, let payload = tv.textStorage?.attribute(NSAttributedString.Key("bit.link"), at: links[1].location, effectiveRange: nil) as? String,
                  let target = PageLink.target(payload), let rect = tv.rect(for: links[1]) else { benchLog("linkpreview: no link"); return true }
            wc.editor.linkPreview.preview(HoveredLink(pageId: target.id, heading: target.heading, rect: rect))
        case "imageresize":
            if let n = line("![Temple") { tv.showImageResize(line: n, fraction: 0.75) }
        case "imagedrag":
            if let n = line("![Moss") { tv.showImageDrag(line: n, before: n + 3) }
        case "imagemenu":
            if let n = line("![Temple") { benchLog("imagemenu: \(tv.imageMenuTitles(line: n))") }
            if let n = line("![Sand") { benchLog("imagemenu gallery: \(tv.imageMenuTitles(line: n))") }
        case "revisiondiff":
            if let id = wc.pageId, let r = App.store.revisions(id).first { wc.showRevisionDiff(r.id) }
        default:
            return false
        }
        return true
    }
}
