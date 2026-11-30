import UIKit
import BitKit
@_spi(Checks) import BitTextKit

/// `-BitShow` checks for M8's iPhone fixes (M8-9) on a `-BitSeed` store, without gestures
/// (tools/README.md); each logs `BITCHECK <name>:` lines:
/// - `blockundo`: on "Table undo" (made once), types, edits a table cell as the table sheet does (the text
///   not first responder), then undoes twice and redoes twice: both steps go back and forth
/// - `headinglink`: opens "Heading test" at a heading far down, as a heading link from another page
///   does, then follows a link to a heading of the same page: it scrolls there, the keyboard stays down
/// - `pagelinkhash`: the page-link picker's results for `C#`, which names a page ("C# notes")
/// - `agents`: Settings open on its Agents list (sign in with `-BitServer … -BitDevSignIn YES`)
@MainActor
enum M8Show {
    static let shows: Set<String> = ["blockundo", "headinglink", "pagelinkhash", "agents"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
        case "blockundo": await checkBlockUndo(library)
        case "headinglink": await checkHeadingLink(library)
        case "pagelinkhash": await checkPageLinkHash(library)
        case "agents": library.showSettings()
        default: break
        }
    }

    private static func log(_ name: String, _ s: String) { FileHandle.standardError.write(Data("BITCHECK \(name): \(s)\n".utf8)) }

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
