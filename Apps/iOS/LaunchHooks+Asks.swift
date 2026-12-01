import UIKit
import BitKit
import BitTextKit

/// `-BitShow sheet:<name>` (asks-4) on a `-BitSeed` store: one of the sheets that can sit at a
/// partial height, opened over the sample page (Settings over the Library) for a screenshot at
/// that height. `date`, `aa`, `icon`, `pagelink`, `revision`, `table`, `views` (the collection's
/// Reorder Views), `pdf` (large only), `settings`. Filters, Add Property and Reorder Properties
/// have their own shows (`filters`, `addproperty`, `propreorder`).
@MainActor
enum AsksShow {
    static func handles(_ what: String) -> Bool { what.hasPrefix("sheet:") }

    static func run(_ what: String, library: LibraryViewController) async {
        let name = String(what.dropFirst("sheet:".count))
        if name == "settings" { return library.showSettings() }
        guard let sample = App.page(matching: SampleDocuments.Titles.sample), let nav = library.navigationController else { return }
        let editor = EditorViewController(pageId: sample.id)
        nav.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(800))
        let body = App.store.page(sample.id)?.body ?? ""
        switch name {
        case "date": editor.presentFitting(DateSheet(iso: DailyNotes.today()) { _ in })
        case "aa": editor.presentFitting(PageSettingsSheet(pageId: sample.id, text: body), keepsPageLive: true)
        case "icon": editor.presentSheet(IconPickerSheet(pageId: sample.id), grabber: false)
        case "pagelink":
            PageLinkSheet.present(from: editor, title: "Link", chosen: [], multiple: true) { _ in }
        case "revision":
            if App.store.revisions(sample.id).isEmpty {
                try? await App.store.addRevision(sample.id, body: body.replacingOccurrences(of: "slowly", with: "quickly"), reason: .edit)
            }
            guard let r = App.store.revisions(sample.id).first else { return }
            RevisionSheet.present(r, current: body, from: editor) {}
        case "table":
            let table = PipeTable(header: ["Item", "Qty"], rows: [["Apples", "3"], ["Pears", "2"], ["Plums", "12"]])
            editor.presentSheet(TableEditorController(table: table) { _ in })
        case "views":
            let items = [("table", "Table", "tablecells"), ("board", "Board", "rectangle.split.3x1"), ("gallery", "Gallery", "square.grid.2x2")]
            editor.presentSheet(ReorderSheet(title: "Reorder Views", items: items.map { (key: $0.0, name: $0.1, symbol: $0.2) }) { _ in })
        case "pdf": PDFExport.run(pageId: sample.id, markdown: body, font: .sfPro, from: editor)
        default: break
        }
    }
}
