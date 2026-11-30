import Foundation
import Testing
@testable import BitKit

/// The Mac design pass: Format ▸ line formats, Tasks ▸ Reschedule, File ▸ Duplicate.
@Suite struct DesignPassTests {

    private func makeStore() throws -> Store {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-tests-\(UUID().uuidString)")
        return try Store(url: dir.appendingPathComponent("bit.sqlite"))
    }

    private func format(_ f: EditCommands.LineFormat, _ text: String, _ selection: Range<Int>) -> String? {
        let ns = text as NSString
        guard let edit = EditCommands.setLineFormat(f, text: ns, document: MarkdownDocument(text: ns), selection: selection) else { return nil }
        return ns.replacingCharacters(in: NSRange(location: edit.range.lowerBound, length: edit.range.count), with: edit.replacement)
    }

    /// Format ▸ Bulleted List over two lines, then again (it toggles back); the
    /// title and a code line are never touched; numbers count from 1; a nested
    /// item keeps its indent; a checked task stays checked when made a task again.
    @Test func lineFormatsToggleOverTheSelection() throws {
        let text = "# Title\nmilk\neggs\n```\ncode\n```\n"
        let all = 0..<(text as NSString).length
        let bullets = try #require(format(.bullet, text, all))
        #expect(bullets == "# Title\n- milk\n- eggs\n```\ncode\n```\n")
        #expect(format(.bullet, bullets, all) == text)
        #expect(format(.numbered, bullets, all) == "# Title\n1. milk\n2. eggs\n```\ncode\n```\n")
        // The selection ends at the start of "eggs": only "milk" changes.
        #expect(format(.heading, text, 8..<13) == "# Title\n## milk\neggs\n```\ncode\n```\n")
        #expect(format(.quote, "# T\n  - [x] done\n", 6..<6) == "# T\n> done\n")
        #expect(format(.task, "# T\n  - [x] done\n", 6..<6) == "# T\ndone\n")   // already a task: back to body text
        #expect(format(.task, "# T\n  - done\n", 6..<6) == "# T\n  - [ ] done\n")
        #expect(format(.heading, "# T\n", 1..<1) == nil)                      // the title line
    }

    /// Reschedule rewrites a line's date (a repeat rule stays) or adds one; a
    /// row gets its date property. Duplicate copies a page's properties, right after it.
    @Test func rescheduleAndDuplicate() async throws {
        #expect(EditCommands.setTaskDate(in: "# P\n- [ ] Water @2026-12-01 every week\n", line: 1, to: "2026-12-03")
                == "# P\n- [ ] Water @2026-12-03 every week\n")
        #expect(EditCommands.setTaskDate(in: "# P\n- [ ] Call mom  \n", line: 1, to: "2026-12-03") == "# P\n- [ ] Call mom @2026-12-03\n")
        #expect(EditCommands.setTaskDate(in: "# P\nnot a task\n", line: 1, to: "2026-12-03") == nil)

        let store = try makeStore()
        let page = try await store.createPage(body: "# Errands\n- [ ] Call mom\n")
        let groups = store.taskGroups(today: "2026-11-30")
        let call = try #require(groups.noDate.first)
        try await store.reschedule(call, to: "2026-12-01")
        #expect(store.page(page.id)?.body == "# Errands\n- [ ] Call mom @2026-12-01\n")
        #expect(store.taskGroups(today: "2026-11-30").upcoming.map(\.text) == ["Call mom"])

        let shelf = try await store.createCollection(title: "Shelf")
        let date = try #require(shelf.schema?.first { $0.type == .date })
        let row = try await store.addRow(to: shelf.id, title: "Return book", props: [date.key: .date("2026-11-25")])
        let late = try #require(store.taskGroups(today: "2026-11-30").overdue.first { $0.page.id == row.id })
        try await store.reschedule(late, to: "2026-12-02")
        #expect(store.page(row.id)?.props[date.key] == .date("2026-12-02"))

        let next = try await store.createPage(title: "Next")
        try await store.setProp(page.id, key: "Status", .select("Draft"))
        let copy = try #require(try await store.duplicate(page.id))
        #expect(copy.title == "Errands copy")
        #expect(copy.props["Status"] == .select("Draft"))
        #expect(copy.body == "# Errands copy\n- [ ] Call mom @2026-12-01\n")
        let order = store.summaries().filter { $0.parentId == nil && $0.kind == .note }.sorted { $0.sortKey < $1.sortKey }.map(\.id)
        #expect(order == [page.id, copy.id, next.id])
        #expect(try await store.duplicate(try await store.dailyPage("2026-11-30").id) == nil)
    }
}
