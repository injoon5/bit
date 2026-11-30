import UIKit
import BitKit
import BitTextKit

/// `-BitShow` screens for M6 (Collections 2), on a seeded scratch store
/// (`-BitSeed YES`): the Bookshelf gets named views, groups, filters and a
/// page-link column first (once), then the asked screen opens.
///
/// - `views`: the Bookshelf's five named views (the tabs scroll), its list grouped by Status
/// - `tablegroups`, `gallerygroups`: the table or gallery grouped by Status
/// - `filters`: the filter sheet over a view with two filters (Any)
/// - `pagelink`: a row with a page-link value in the properties grid
/// - `searches`: the Library with two saved searches; `savedsearch`: the first one's results
@MainActor
enum M6Show {
    static let shows: Set<String> = ["views", "tablegroups", "gallerygroups", "filters", "pagelink", "searches", "savedsearch"]

    static func run(_ what: String, library: LibraryViewController) async {
        if what == "searches" || what == "savedsearch" {
            if App.store.savedSearches().isEmpty {
                _ = try? await App.store.createSearch(name: "Sync notes", query: "sync")
                _ = try? await App.store.createSearch(name: "Reading", query: "#novel")
            }
            try? await Task.sleep(for: .milliseconds(300))
            if what == "savedsearch", let first = App.store.savedSearches().first { library.open(first.id, animated: false) }
            return
        }
        guard let shelf = App.page(matching: "Bookshelf"), let snapPage = App.store.page(shelf.id) else { return }
        let schema = snapPage.schema ?? []
        let status = schema.first { $0.name == "Status" }?.key ?? "status"
        let pagesKey = schema.first { $0.name == "Pages" }?.key ?? "pages"
        var related = schema.first { $0.type == .page }
        if snapPage.views?.contains(where: { $0.name != nil }) != true {
            let rel = PropDef(name: "Related", type: .page)
            related = rel
            try? await App.store.setSchema(shelf.id, schema + [rel])
            let views = [
                CollectionView(id: "table", name: "All Books", kind: .table),
                CollectionView(id: "reading", name: "Reading List", kind: .list, group: status),
                CollectionView(id: "status", name: "By Status", kind: .table, group: status),
                CollectionView(id: "gallery", name: "Covers", kind: .gallery, group: status),
                CollectionView(id: "long", name: "Long Books", kind: .table,
                               filters: [.init(key: pagesKey, op: .greaterThan, value: "300"), .init(key: status, op: .is, value: "Reading")],
                               match: .any),
                CollectionView(id: "calendar", name: "Calendar", kind: .calendar),
            ]
            try? await App.store.setViews(shelf.id, views)
            // A page link from the first row to two other pages.
            let rows = App.store.summaries().filter { $0.parentId == shelf.id }
            if rows.count > 2, let rel = related {
                try? await App.store.setProp(rows[0].id, key: rel.key, .pages([PageRef(id: rows[1].id, title: rows[1].title),
                                                                             PageRef(id: rows[2].id, title: rows[2].title)]))
            }
        }
        let viewId = ["views": "reading", "tablegroups": "status", "gallerygroups": "gallery", "filters": "long", "pagelink": "table"][what] ?? "table"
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
