import Foundation
import BitKit

/// Pages the rendering-fix checks open (research/perf/rend-a), made once on a
/// `-BitSeed` store.
enum RendASamples {
    /// "Sideways": a wide table, the Bookshelf as a gallery embed, and enough
    /// text under them that the page scrolls (the sideways scroll lock check).
    static func sidewaysPage() async -> String? {
        let title = "Sideways"
        if let page = App.page(matching: title) { return page.id }
        guard let shelf = App.page(matching: "Bookshelf") else { return nil }
        var table = "| " + (1...10).map { "Column \($0)" }.joined(separator: " | ") + " |\n|"
            + String(repeating: " --- |", count: 10) + "\n"
        for r in 1...5 { table += "| " + (1...10).map { "Row \(r) cell \($0)" }.joined(separator: " | ") + " |\n" }
        let filler = (1...40).map { "Line \($0) of text below, enough to make the page scroll." }.joined(separator: "\n")
        let body = "# \(title)\nA wide table:\n\(table)\nAnd the shelf as a gallery:\n"
            + CollectionEmbed.markdown(collection: shelf.id, view: "gallery") + "\n" + filler + "\n"
        return try? await App.store.createPage(body: body).id
    }
}
