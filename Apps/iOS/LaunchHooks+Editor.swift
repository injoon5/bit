import UIKit
import QuickLook
import PencilKit
import BitKit
@_spi(Checks) import BitTextKit

/// `-BitShow` editor checks and screenshots on a `-BitFixture` store:
/// - `revert`: the sample page with an older version kept, its Revert To sheet open
/// - `photos`: the fixture's "Photos" opened (also `-BitPage Photos`, for the `pagescroll` bench)
/// - `gallerymove`: on "Photos", drags without gestures: a gallery's first image after its third, the
///   second section's single image into the first gallery, then undoes both (logs `BITCHECK gallerymove:`)
/// - `gallerydrop`: on "Photos", the drop bar a drag of the first gallery's first image shows past its third
/// - `viewer`: on "Photos", the first image shown in the viewer; then, every time it changes, whether
///   the viewer is up and on which item, and once it closes, which image is in the middle of the page
///   (`BITCHECK viewer:`). Page, swipe down and pinch with agent-device.
/// - `headings`: the fixture's trip opened (links to its own heading and to the packing list's);
///   `headingcomplete` also types `[[Packing list#s` there
/// - `blockundo`: on "Table undo" (made once), types, edits a table cell as the table sheet does (the text
///   not first responder), then undoes twice and redoes twice: both steps go back and forth
/// - `headinglink`: opens "Heading test" at a heading far down, as a heading link from another page
///   does, then follows a link to a heading of the same page: it scrolls there, the keyboard stays down
/// - `pagelinkhash`: the page-link picker's results for `C#`, which names a page ("C# notes")
/// - `agents`: Settings open on its Agents list (sign in with `-BitServer … -BitDevSignIn YES`)
/// - `drawing`: on "Drawing test" (made once), the bar's Attach ▸ Drawing done with one stroke, then
///   Edit Drawing done with two, then undo: the image carries its strokes and is swapped in one step
@MainActor
enum EditorShow {
    static let shows: Set<String> = ["revert", "photos", "gallerymove", "gallerydrop", "viewer", "headings", "headingcomplete",
                                     "blockundo", "headinglink", "pagelinkhash", "agents", "drawing"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
        case "blockundo": return await checkBlockUndo(library)
        case "drawing": return await checkDrawing(library)
        case "headinglink": return await checkHeadingLink(library)
        case "pagelinkhash": return await checkPageLinkHash(library)
        case "agents": return library.showSettings()
        case "viewer": return await viewer(library)
        default: break
        }
        if what == "headings" || what == "headingcomplete" {
            guard let trip = App.page(matching: Fixture.Titles.trip) else { return }
            let editor = EditorViewController(pageId: trip.id)
            library.navigationController?.pushViewController(editor, animated: false)
            if what == "headingcomplete" {
                try? await Task.sleep(for: .milliseconds(800))
                let tv = editor.textView
                tv.becomeFirstResponder()
                tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
                tv.insertText("\n[[\(Fixture.Titles.packing)#s")
            }
            return
        }
        if what == "photos" || what == "gallerymove" || what == "gallerydrop" {
            guard let id = photosPage() else { return }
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
        guard let sample = App.page(matching: Fixture.Titles.sample) else { return }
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

    private static func photosPage() -> String? { App.page(matching: Fixture.Titles.photos)?.id }

    private static func viewer(_ library: LibraryViewController) async {
        func log(_ s: String) { LaunchHooks.check("viewer", s) }
        guard let id = photosPage() else { return log("no Photos (-BitFixture YES)") }
        let editor = EditorViewController(pageId: id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(1200))
        let tv = editor.textView
        let sources = tv.attachmentSources()
        guard let first = sources.first else { return log("no images") }
        log("\(sources.count) attachments; opening the first")
        tv.callbacks.openAttachment?(first)
        var last = ""
        for _ in 0..<1200 {
            try? await Task.sleep(for: .milliseconds(100))
            let state: String
            if let ql = editor.presentedViewController as? QLPreviewController {
                state = "viewer up on item \(ql.currentPreviewItemIndex)"
            } else if editor.presentedViewController != nil {
                state = "something else up: \(type(of: editor.presentedViewController!))"
            } else {
                let mid = CGPoint(x: tv.bounds.midX, y: tv.bounds.midY)
                let centered = sources.enumerated().min { a, b in
                    let ra = tv.attachmentRect(a.element), rb = tv.attachmentRect(b.element)
                    return abs((ra?.midY ?? .infinity) - mid.y) < abs((rb?.midY ?? .infinity) - mid.y)
                }
                state = "viewer closed; page y \(Int(tv.contentOffset.y)); the image nearest the middle is \(centered?.offset ?? -1)"
            }
            if state != last { log(state); last = state }
        }
    }

    private static func checkGalleryMove(_ editor: EditorViewController) async {
        func log(_ s: String) { FileHandle.standardError.write(Data("BITCHECK gallerymove: \(s)\n".utf8)) }
        try? await Task.sleep(for: .milliseconds(800))
        let tv = editor.textView
        func names() -> [String] {
            tv.text.components(separatedBy: "\n").compactMap { l in
                l.hasPrefix("![") ? String(l.dropFirst(2).prefix { $0 != "]" && $0 != "|" }) : nil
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
}

extension EditorShow {
    private static func log(_ name: String, _ s: String) { LaunchHooks.check(name, s) }

    private static func checkBlockUndo(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("blockundo", s) }
        // A page of its own with a table (made once).
        if App.page(matching: "Table undo") == nil, let p = try? await App.store.createPage(title: "Table undo") {
            _ = try? await App.store.updateBody(p.id, body: "# Table undo\nAn intro line.\n\n| App | Notes |\n| --- | --- |\n| Notion | 1,240 |\n| bit | 214 |\n")
        }
        guard let sample = App.page(matching: "Table undo") else { return log("no page") }
        let editor = EditorViewController(pageId: sample.id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(900))
        let tv = editor.textView
        guard let um = tv.undoManager else { return log("no undo manager") }
        tv.becomeFirstResponder()
        let introEnd = (tv.text as NSString).range(of: "An intro line.").upperBound
        tv.selectedRange = NSRange(location: introEnd, length: 0)
        tv.insertText(" typed")
        try? await Task.sleep(for: .milliseconds(400))
        // The table sheet takes the focus, then saves a cell.
        tv.resignFirstResponder()
        try? await Task.sleep(for: .milliseconds(300))
        let typed = tv.text.contains("typed")
        let edited = tv.checkEditTableCell("Notion (edited)")
        try? await Task.sleep(for: .milliseconds(300))
        log("typed \(typed), table edited \(edited && tv.text.contains("Notion (edited)")), separator kept \(tv.text.contains("| --- |")), "
            + "fixups \(tv.replacementFixups) \(tv.lastFixup.map { "(UIKit wrote \($0.debugDescription))" } ?? ""), undo “\(um.undoMenuItemTitle)”")
        um.undo()
        try? await Task.sleep(for: .milliseconds(300))
        log("undo 1: cell back \(!tv.text.contains("Notion (edited)")), typing still there \(tv.text.contains("typed")), next undo “\(um.undoMenuItemTitle)”")
        um.undo()
        try? await Task.sleep(for: .milliseconds(300))
        log("undo 2: typing gone \(!tv.text.contains("typed")), can undo \(um.canUndo)")
        um.redo()
        um.redo()
        try? await Task.sleep(for: .milliseconds(300))
        log("redo 2: both back \(tv.text.contains("typed") && tv.text.contains("Notion (edited)"))")
        um.undo()
        um.undo()
        try? await Task.sleep(for: .milliseconds(600))
        log("saved body clean \(App.store.page(sample.id).map { !$0.body.contains("typed") && !$0.body.contains("(edited)") } ?? false)")
    }

    private static func checkDrawing(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("drawing", s) }
        if App.page(matching: "Drawing test") == nil, let p = try? await App.store.createPage(title: "Drawing test") {
            _ = try? await App.store.updateBody(p.id, body: "# Drawing test\nBefore.\n")
        }
        guard let page = App.page(matching: "Drawing test") else { return log("no page") }
        let editor = EditorViewController(pageId: page.id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(900))
        let tv = editor.textView
        tv.becomeFirstResponder()
        tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
        try? await Task.sleep(for: .milliseconds(800))
        func strokes(_ n: Int) -> PKDrawing {
            PKDrawing(strokes: (0..<n).map { i in
                let points: [PKStrokePoint] = (0..<12).map { (k: Int) -> PKStrokePoint in
                    let x = CGFloat(40 + k * 20), y = CGFloat(60 + i * 50 + (k % 3) * 8)
                    return PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: TimeInterval(k) * 0.02,
                                         size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                }
                return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
            })
        }
        func sheet() async -> DrawingController? {
            try? await Task.sleep(for: .milliseconds(900))
            return (editor.presentedViewController as? UINavigationController)?.topViewController as? DrawingController
        }
        func carried(_ source: String) -> Int {
            guard let url = Attachments.file?(source), let png = try? Data(contentsOf: url),
                  let data = DrawingImage.drawing(in: png), let d = try? PKDrawing(data: data) else { return -1 }
            return d.strokes.count
        }
        guard let bar = tv.pinnedBar as? FormattingBar else { return log("no bar") }
        bar.onAttach?(.drawing)
        guard let new = await sheet() else { return log("no sheet") }
        new.checkDone(strokes(1))
        try? await Task.sleep(for: .milliseconds(1200))
        guard let first = tv.attachmentSources().first else { return log("nothing inserted") }
        log("inserted, strokes carried \(carried(first)), undo “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
        guard tv.checkEditDrawing(first) else { return log("no Edit Drawing") }
        guard let edit = await sheet() else { return log("no edit sheet") }
        edit.checkDone(strokes(2))
        try? await Task.sleep(for: .milliseconds(1200))
        let second = tv.attachmentSources()
        log("edited: one image \(second.count == 1), swapped \(second.first != first), strokes carried \(second.first.map(carried) ?? -1), "
            + "undo “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
        tv.undoManager?.undo()
        try? await Task.sleep(for: .milliseconds(400))
        log("undo: first back \(tv.attachmentSources() == [first]), next undo “\(tv.undoManager?.undoMenuItemTitle ?? "")”")
    }

    /// "Heading test": a heading far down, and a link to it near the top.
    private static func headingTestPage() async -> String? {
        if let p = App.page(matching: "Heading test") { return p.id }
        guard let page = try? await App.store.createPage(title: "Heading test") else { return nil }
        var body = "# Heading test\nJump: \(PageLink.markdown(id: page.id, title: nil, heading: "Far below")).\n"
        for i in 1...60 { body += "Line \(i) of filler so the heading is well below the first screen.\n" }
        body += "## Far below\nThe heading the links name.\n"
        _ = try? await App.store.updateBody(page.id, body: body)
        return page.id
    }

    private static func checkHeadingLink(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("headinglink", s) }
        guard let id = await headingTestPage() else { return log("no page") }
        // From another page: opens at the heading.
        let editor = EditorViewController(pageId: id)
        editor.startHeading = "Far below"
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(1200))
        let tv = editor.textView
        log("opened at the heading: offset \(Int(tv.contentOffset.y)), keyboard \(tv.isFirstResponder ? "up" : "down")")
        // Within the page: back to the top, then follow the link.
        tv.setContentOffset(CGPoint(x: 0, y: -tv.adjustedContentInset.top), animated: false)
        try? await Task.sleep(for: .milliseconds(300))
        tv.callbacks.openHeading?(id, "Far below")
        try? await Task.sleep(for: .milliseconds(500))
        log("same page: offset \(Int(tv.contentOffset.y)), keyboard \(tv.isFirstResponder ? "up" : "down")")
    }

    private static func checkPageLinkHash(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("pagelinkhash", s) }
        if App.page(matching: "C# notes") == nil { _ = try? await App.store.createPage(title: "C# notes") }
        try? await Task.sleep(for: .milliseconds(300))
        let titles = Completion.items(for: .link(range: 0..<0, query: "C#"), excluding: nil, listsCreate: false, headings: false)
            .compactMap { item -> String? in if case .page = item.action { return item.title } else { return nil } }
        log("results for C#: \(titles.prefix(5))")
        PageLinkSheet.present(from: library, title: "Related", chosen: [], multiple: true) { _ in }
        try? await Task.sleep(for: .milliseconds(900))
        if let nav = library.presentedViewController as? UINavigationController,
           let sheet = nav.topViewController as? PageLinkSheet {
            if let search = sheet.navigationItem.searchController {
                search.searchBar.text = "C#"
                sheet.updateSearchResults(for: search)
            }
            try? await Task.sleep(for: .milliseconds(400))
            log("sheet rows \(sheet.tableView.numberOfRows(inSection: sheet.tableView.numberOfSections - 1))")
        }
    }
}
