import UIKit
import BitKit
import BitTextKit

/// `-BitShow` collection screens on a `-BitFixture YES` store (the Bookshelf's named views,
/// groups, filters and page-link column), and Markdown import:
///
/// - `views`: the Bookshelf's seven named views (the tabs scroll), its list grouped by Status
/// - `tablegroups`, `gallerygroups`: the table grouped by Status, the gallery by Tags
/// - `filters`: the filter sheet over a view with two filters (Any)
/// - `pagelink`: a row with a page-link value in the properties grid
/// - `searches`: the Library with its saved searches; `savedsearch`: the first one's results
/// - `import`: two `.md` files with front matter imported (as Import Markdown… does), the first opened
/// - `pastemd`: a `.md` file pasted at the end of the sample page (logs `BITCHECK pastemd:`)
@MainActor
enum CollectionShow {
    static let shows: Set<String> = ["views", "tablegroups", "gallerygroups", "filters", "pagelink", "searches", "savedsearch", "import", "pastemd"]

    /// Two markdown files with front matter, as another app writes them.
    static func sampleFiles() -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-import")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let files = [
            ("Kyoto trip.md", """
            ---
            title: Kyoto trip
            tags: [travel, japan]
            status: Planning
            budget: 240000
            leaves: 2027-03-14
            booked: false
            link: https://example.com/ryokan
            related: "[[Bookshelf]]"
            ---
            Temples in the morning, the river at night.
            """),
            ("Reading notes.md", """
            ---
            tags:
              - reading
              - notes
            rating: 4
            ---
            # Reading notes
            Started Piranesi again.
            """),
        ]
        return files.map { name, text in
            let url = dir.appendingPathComponent(name)
            try? Data(text.utf8).write(to: url)
            return url
        }
    }

    static func run(_ what: String, library: LibraryViewController) async {
        if what == "import" {
            let pages = await MarkdownImportPicker.importFiles(sampleFiles())
            if let first = pages.first { library.open(first.id, animated: false) }
            return
        }
        if what == "pastemd" {
            guard let sample = App.page(matching: Fixture.Titles.sample) else { return }
            let editor = EditorViewController(pageId: sample.id)
            library.navigationController?.pushViewController(editor, animated: false)
            try? await Task.sleep(for: .milliseconds(600))
            let tv = editor.textView
            tv.becomeFirstResponder()
            tv.selectedRange = NSRange(location: (tv.text as NSString).length, length: 0)
            if let provider = NSItemProvider(contentsOf: sampleFiles()[0]) { UIPasteboard.general.itemProviders = [provider] }
            tv.paste(nil)
            try? await Task.sleep(for: .milliseconds(1500))
            let made = App.store.summaries().first { $0.title == "Kyoto trip" && $0.parentId == sample.id }
            FileHandle.standardError.write(Data("BITCHECK pastemd: subpage \(made != nil), props \(made.flatMap { App.store.page($0.id)?.props.keys.sorted() } ?? []), link in text \(made.map { tv.text.contains("p:" + $0.id) } ?? false)\n".utf8))
            return
        }
        if what == "savedsearch", let first = App.store.savedSearches().first { return library.open(first.id, animated: false) }
        if what == "searches" { return }
        guard let shelf = App.page(matching: Fixture.Titles.bookshelf) else { return }
        let viewId = ["views": "reading", "tablegroups": "status", "gallerygroups": "gallery", "filters": "filters", "pagelink": "table"][what] ?? "table"
        CollectionSupport.setCurrentViewId(viewId, for: shelf.id)
        try? await Task.sleep(for: .milliseconds(300))
        if what == "pagelink" {
            if let first = App.store.summaries().first(where: { $0.parentId == shelf.id }) { library.open(first.id, animated: false) }
            return
        }
        library.open(shelf.id, animated: false)
        guard what == "filters" else { return }
        try? await Task.sleep(for: .milliseconds(600))
        (library.navigationController?.topViewController as? CollectionViewController)?.showFilters()
    }
}
