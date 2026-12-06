import Foundation
import Testing
@testable import BitKit

@Suite struct FixtureTests {
    /// Every titled fixture page is made, and a second seed changes nothing.
    @Test func seedsEveryTitleOnceAndIsIdempotent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        let options = Fixture.Options(rows: 10, days: 5, pages: 30, extra: 3)
        try await store.seedFixture(options)
        let titles = store.summaries().map(\.title)
        for title in Fixture.Titles.all { #expect(titles.filter { $0 == title }.count == 1, "\(title)") }
        #expect(store.collectionRows(try #require(store.summaries().first { $0.title == Fixture.Titles.bigCollection }).id).count == 10)
        #expect(store.revisions(try #require(store.summaries().first { $0.title == Fixture.Titles.trip }).id).count >= 2)
        #expect(!store.savedSearches().isEmpty)

        func snapshot() -> [String] {
            store.summaries().map { "\($0.id) \($0.title) \(store.page($0.id)?.body.count ?? -1)" }.sorted()
        }
        let first = snapshot()
        try await store.seedFixture(options)
        #expect(snapshot() == first)
    }
}
