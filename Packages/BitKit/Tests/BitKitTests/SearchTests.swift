import Foundation
import Testing
@testable import BitKit

@Suite struct SearchTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// `#tag` finds pages with the inline tag or the Tags property's value (any case, nested
    /// tags too); `#` alone lists tags with counts. Words find property values, with the
    /// property in the snippet.
    @Test func tagsAndPropertyValues() async throws {
        let store = try makeStore()
        let inline = try await store.createPage(body: "# Trip\nPacking list #Travel and #travel/japan\n")
        let prop = try await store.createPage(title: "Visa")
        try await store.setProp(prop.id, key: "Tags", .multi(["travel", "admin"]))
        let books = try await store.createCollection(title: "Books")
        try await store.setSchema(books.id, (books.schema ?? []) + [PropDef(key: "kTags", name: "tags", type: .multiSelect)])
        let row = try await store.addRow(to: books.id, title: "Guide", props: ["kTags": .multi(["Travel"])])
        _ = try await store.createPage(body: "# Other\nNo tags here, just travel.\n")

        #expect(Set(store.search("#travel").map(\.id)) == [inline.id, prop.id, row.id])
        #expect(store.search("#travel/japan").map(\.id) == [inline.id])
        #expect(Set(store.search("#travel visa").map(\.id)) == [prop.id])
        #expect(store.search("#trav").isEmpty)
        let tags = Dictionary(uniqueKeysWithValues: store.allTags().map { ($0.id, $0.count) })
        #expect(tags == ["travel": 3, "travel/japan": 1, "admin": 1])
        #expect(PageTags.tags(body: "# A\n#one #Two\n", props: ["tags": .multi(["two", "three"])]) == ["one", "Two", "three"])

        let hotel = try await store.createPage(body: "# Hotel\nNothing about the name here.\n")
        try await store.setProp(hotel.id, key: "Hotel", .text("Shinjuku Granbell"))
        let hits = store.search("granbell")
        #expect(hits.map(\.summary.id) == [hotel.id])
        #expect(hits.first?.snippet == "Hotel: Shinjuku Granbell")
    }

    /// A saved search is a top-level page of kind `search`, out of the Pages tree and out of
    /// search results; its results are the search's.
    @Test func savedSearchesAreSearchPages() async throws {
        let store = try makeStore()
        _ = try await store.createPage(body: "# Kyoto\n#travel notes\n")
        let saved = try await store.createSearch(name: "Travel", query: "#travel ")
        #expect(saved.kind == .search && saved.query == "#travel" && saved.title == "Travel")
        try await store.setQuery(saved.id, "kyoto")
        try await store.rename(saved.id, to: "Kyoto pages")
        #expect(store.savedSearches().map { "\($0.name): \($0.query)" } == ["Kyoto pages: kyoto"])
        #expect(store.search("kyoto").map(\.summary.kind) == [.note])
        #expect(!MarkdownExporter.files(for: store.pagesForExport()).contains { $0.contents.contains("kind: search") })
    }
}
