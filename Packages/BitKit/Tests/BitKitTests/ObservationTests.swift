import Foundation
import Testing
import GRDB
import Synchronization
@testable import BitKit

/// The last value an observation delivered.
private final class LastValue<T: Sendable>: Sendable {
    let value = Mutex<T?>(nil)
}

/// The store's observations (perf phase 2): a write never waits for them, and none of them
/// ever misses a change.
@Suite(.serialized) @MainActor struct ObservationTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    /// A write returns when it is committed, not when every screen has read again, and the
    /// screens still end on the last value. (Each live observation's fetch used to run on the
    /// writer inside every commit: five writes past one slow fetch took five fetches.)
    @Test func aWriteDoesNotWaitForObservers() async throws {
        let store = try makeStore()
        let page = try await store.createPage(title: "A")
        let slow = Mutex(false)
        let seen = Mutex<[String]>([])
        let observation = store.observe(reading: [.page], { db -> String in
            if slow.withLock({ $0 }) { Thread.sleep(forTimeInterval: 0.25) }
            return try String.fetchOne(db, sql: "SELECT title FROM page WHERE id = ?", arguments: [page.id]) ?? ""
        }, onChange: { title in seen.withLock { $0.append(title) } })
        try await Task.sleep(for: .milliseconds(100))
        slow.withLock { $0 = true }
        let took = try await ContinuousClock().measure {
            for title in ["B", "C", "D", "E", "F"] { try await store.rename(page.id, to: title) }
        }
        #expect(took < .milliseconds(250), "five writes took \(took) with one slow observer")
        // Changes that land while a fetch is running aren't lost: the last one arrives.
        for _ in 0..<300 where seen.withLock({ $0.last }) != "F" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(seen.withLock { $0.first } == "A" && seen.withLock { $0.last } == "F")
        observation.cancel()
    }

    /// Every observation is told about every change to the tables it declares. So none may
    /// read a table it doesn't declare: each observed fetch runs here with GRDB working out
    /// what it selects from, on a store that takes its every path (a row with an image not
    /// seen before reads the blob table; a Korean query reads the second search index). Then
    /// writes of every kind, and every observation must hold what a fresh read gives.
    @Test func everyObservedFetchReadsOnlyItsTablesAndStaysCurrent() async throws {
        let store = try makeStore()
        try await store.seedSamples()
        try await store.seedM6()
        let shelf = try #require(store.summaries().first { $0.title == "Bookshelf" && $0.kind == .collection })
        let image = try await store.addBlob(Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]), mime: "image/png", name: "Cover.png")
        let row = try await store.addRow(to: shelf.id, title: "A row with a cover")
        try await store.updateBody(row.id, body: "# A row with a cover\n\(image)\nText.\n")
        let today = DailyNotes.today()
        let daily = try await store.dailyPage(today)
        try await store.updateBody(daily.id, body: daily.body + "\n- [ ] A task for today @\(today)\n한글 문장도 하나. [[A row with a cover|p:\(row.id)]]\n")
        let doomed = try await store.createPage(title: "Trashed")
        try await store.trash(doomed.id)
        try await store.setShare(row.id, ShareSetting(mode: .live, slug: "abcdefgh12"))

        // Every observation the store offers, started; the hook hands over each one's tables and fetch.
        struct Watch: Sendable {
            var name: String
            var tables: [ObservedTable]
            var fetch: @Sendable (Database) throws -> any Sendable
            var isCurrent: @Sendable (Database) throws -> Bool
        }
        var watches: [Watch] = []
        var keep: [StoreObservation] = []
        let started = Mutex<[([ObservedTable], @Sendable (Database) throws -> any Sendable)]>([])
        Store.onObservationStart = { tables, fetch in started.withLock { $0.append((tables, fetch)) } }
        defer { Store.onObservationStart = nil }
        func watch<T: Equatable & Sendable>(_ name: String, _ start: (@escaping @MainActor (T) -> Void) -> StoreObservation) {
            let last = LastValue<T>()
            let before = started.withLock { $0.count }
            keep.append(start { value in last.value.withLock { $0 = value } })
            let mine = started.withLock { Array($0[before...]) }
            #expect(mine.count == 1, "\(name) started \(mine.count) observations")
            guard let (tables, fetch) = mine.first else { return }
            watches.append(Watch(name: name, tables: tables, fetch: fetch) { db in (try fetch(db) as? T) == last.value.withLock { $0 } })
        }
        watch("summaries") { store.observeSummaries($0) }
        watch("page") { store.observePage(row.id, $0) }
        watch("backlinks") { store.observeBacklinks(row.id, date: today, $0) }
        watch("recent") { store.observeRecent($0) }
        watch("outbox") { store.observeOutboxCount($0) }
        watch("trash") { store.observeTrash($0) }
        watch("collection") { store.observeCollection(shelf.id, $0) }
        watch("shared") { store.observeShared($0) }
        watch("tasks") { store.observeTasks($0) }
        watch("agenda") { store.observeAgenda(today, $0) }
        watch("today's agenda") { store.observeTodaysAgenda($0) }
        watch("searches") { store.observeSearches($0) }
        watch("journal") { store.observeJournal($0) }
        // The search's paths: a long term (the trigram index), a short one, Korean without spaces, 초성, a tag, a property's value.
        for query in ["cover", "ro", "한글문장", "ㅎㄱ", "#travel", "Clarke"] {
            watch("search \(query)") { store.observeSearchResults(query, $0) }
        }

        // What each fetch selects from, as GRDB sees it, against what it declares.
        let all = try await store.pool.read { db in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        for w in watches {
            // As a first fetch: nothing cached, so a row with an image looks its blob up.
            Store.forgetCachedRows()
            let recorded = Mutex<DatabaseRegion?>(nil)
            let fetch = w.fetch
            let probe = ValueObservation.tracking { db -> Int in _ = try fetch(db); return 0 }
                .handleEvents(willTrackRegion: { region in recorded.withLock { $0 = region } })
                .start(in: store.pool, scheduling: .immediate, onError: { _ in }, onChange: { _ in })
            for _ in 0..<200 where recorded.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            probe.cancel()
            let region = try #require(recorded.withLock { $0 }, "no region for \(w.name)")
            let read = all.filter { region.isModified(byEventsOfKind: .insert(tableName: $0)) }
            let declared = Set(w.tables.flatMap { [$0.rawValue] + $0.indexes })
            #expect(Set(read).isSubset(of: declared), "\(w.name) reads \(read.sorted()) but declares \(declared.sorted())")
            #expect(!read.isEmpty, "\(w.name) read nothing")
        }

        // Writes of every kind; then every observation holds what a fresh read gives.
        let png = try await store.addBlob(Data([0x89, 0x50, 0x4E, 0x47, 9, 9]), mime: "image/png", name: "Other.png")
        let extra = try await store.addRow(to: shelf.id, title: "Another row")
        try await store.updateBody(extra.id, body: "# Another row\n\(png)\n- [ ] Its task @\(today)\n#travel\n")
        if let status = store.page(shelf.id)?.schema?.first(where: { $0.name == "Status" }) {
            try await store.setProp(extra.id, key: status.key, .select("Reading"))
        }
        try await store.rename(row.id, to: "A row, renamed")
        try await store.setPinned(extra.id, true)
        try await store.move(extra.id, toParent: nil, index: 0)
        try await store.trash(row.id)
        try await store.restore(doomed.id)
        try await store.setShare(extra.id, ShareSetting(mode: .snapshot, slug: "zyxwvuts98"))
        _ = try await store.createSearch(name: "Rows", query: "row")
        try await store.updateBody(daily.id, body: "# \(today)\n- [x] Done\n")
        let every = watches
        var stale: [String] = every.map(\.name)
        for _ in 0..<250 where !stale.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            stale = try await store.pool.read { db in try every.filter { try !$0.isCurrent(db) }.map(\.name) }
        }
        #expect(stale.isEmpty, "not current after the writes: \(stale)")
        keep.forEach { $0.cancel() }
    }
}
