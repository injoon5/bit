import Foundation
import Testing
import Synchronization
@testable import BitKit

/// The agent API: the tool layer on a scratch store (what the socket,
/// the `bit` tool and `bit mcp` call) and bulk import against the shared
/// fixtures (`Tests/Fixtures/agent`).
@Suite struct AgentTests {

    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/agent")

    /// All of this suite's scratch stores, removed when each test ends (`defer { cleanUp(store) }`).
    func scratch() throws -> (Store, AgentTools) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bit-agent-\(UUID().uuidString)")
        let url = folder.appendingPathComponent("bit.sqlite")
        let store = try Store(url: url)
        return (store, AgentTools(store: store))
    }

    func cleanUp(_ store: Store) {
        try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent())
    }

    /// The store's state after an import, in `expected.json`'s shape: pages in
    /// tree order with ids as `p:{source}`, typed properties by name, blobs.
    static func snapshot(_ store: Store, root: String?) -> JSONValue {
        let pages = store.pagesForExport()
        let byId = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func source(_ p: Page) -> String { p.props[Page.sourceKey]?.string ?? p.id }
        var out: [JSONValue] = []
        func visit(_ parent: String?) {
            for p in pages.filter({ $0.parentId == parent }).sorted(by: { ($0.sortKey, $0.id) < ($1.sortKey, $1.id) }) {
                var body = p.body
                for (id, q) in byId { body = body.replacingOccurrences(of: "p:" + id, with: "p:{\(source(q))}") }
                let schema = p.parentId.flatMap { byId[$0] }.flatMap { $0.kind == .collection ? $0.schema ?? [] : nil }
                var props: [String: JSONValue] = [:]
                for (k, v) in p.props {
                    let name = schema?.first { $0.key == k }?.name ?? k
                    var json = v
                    if v.type == .page { json = .pages(v.pageRefs.map { PageRef(id: "{\(byId[$0.id].map(source) ?? $0.id)}", title: $0.title) }) }
                    props[name] = json.json
                }
                var o: [String: JSONValue] = ["source": .string(source(p)), "parent": parent.flatMap { byId[$0] }.map { .string(source($0)) } ?? .null,
                                              "kind": .string(p.kind.rawValue), "title": .string(p.title), "body": .string(body), "props": .object(props)]
                if p.kind == .collection {
                    o["columns"] = .array((p.schema ?? []).map { .object(["name": .string($0.name), "type": .string($0.type.rawValue), "options": .array($0.options.map(JSONValue.string))]) })
                }
                out.append(.object(o))
                visit(p.id)
            }
        }
        visit(root)
        let blobs = BlobRef.shas(in: pages.map(\.body).joined(separator: "\n")).sorted().compactMap { store.blob($0) }
        return .object(["pages": .array(out),
                        "blobs": .array(blobs.map { .object(["sha": .string($0.sha), "mime": .string($0.mime), "name": .string($0.name ?? ""), "size": .number(Double($0.size))]) })])
    }

    static func dir(_ name: String) -> String { fixtures.appendingPathComponent(name).path }

    static func expected(_ name: String) throws -> JSONValue {
        try #require(JSONValue(parsing: String(contentsOf: fixtures.appendingPathComponent("\(name)/expected.json"), encoding: .utf8)))
    }

    /// An import result with each id as `{source}`, without the `id` fields (expected.json's form).
    static func normalized(_ result: JSONValue) -> JSONValue {
        var text = result.encoded()
        for f in result["files"]?.array ?? [] {
            if let id = f["id"]?.string, let path = f["path"]?.string { text = text.replacingOccurrences(of: id, with: "{\(path)}") }
        }
        guard var o = JSONValue(parsing: text)?.object else { return .null }
        o["files"] = .array((o["files"]?.array ?? []).map { f in .object((f.object ?? [:]).filter { $0.key != "id" }) })
        return .object(o)
    }

    /// An Obsidian vault and a Notion export import as the shared
    /// fixtures say: the tree, titles, bodies with resolved links and blobs,
    /// typed properties, the CSV's collection, `_source`; the tool's answer too.
    @Test(arguments: ["obsidian", "notion"]) func importMatchesFixtures(_ name: String) async throws {
        let (store, tools) = try scratch()
        defer { cleanUp(store) }
        let expected = try Self.expected(name)
        let result = try await tools.call("import", ["dir": .string(Self.dir(name))], agent: "test")
        let snap = Self.snapshot(store, root: nil)
        #expect(snap["pages"] == expected["pages"])
        #expect(snap["blobs"] == expected["blobs"])
        #expect(Self.normalized(result) == expected["result"])
        // Every write is the agent's.
        #expect(Set(store.outbox().map(\.device)) == ["agent-test"])
    }

    /// A dry run reports the same and writes nothing; a re-import skips what
    /// is done (`_source`) and links new pages to the pages made before.
    @Test func importDryRunAndResume() async throws {
        let (store, tools) = try scratch()
        defer { cleanUp(store) }
        let dir = Self.dir("obsidian")
        let dry = try await tools.call("import", ["dir": .string(dir), "dryRun": true], agent: nil)
        #expect(dry["dryRun"] == true && dry["created"] == 6)
        #expect(dry["files"]?.array?.contains { $0["id"] != nil } == false)
        let expected = try Self.expected("obsidian")["result"]!
        // As the real import says, but a link to a page not made yet has no id.
        #expect(dry["files"]?.encoded() == expected["files"]?.encoded().replacingOccurrences(of: "|p:{Welcome.md}]]", with: "]]"))
        #expect(store.pagesForExport().isEmpty && store.outbox().isEmpty)

        // Everything but Welcome.md, then the whole vault again.
        let text = { (p: String) in try String(contentsOf: URL(fileURLWithPath: dir + "/" + p), encoding: .utf8) }
        let first = try await tools.call("import", ["files": .array(try ["Projects.md", "Projects/Garden.md", "Reading list.md"].map {
            .object(["path": .string($0), "markdown": .string(try text($0))])
        })], agent: "test")
        #expect(first["created"] == 3)
        let garden = try #require(first["files"]?.array?.first { $0["path"] == "Projects/Garden.md" }?["id"]?.string)
        let again = try await tools.call("import", ["dir": .string(dir)], agent: "test")
        #expect(again["created"] == 3 && again["skipped"] == 3)
        #expect(again["files"]?.array?.first { $0["path"] == "Projects/Garden.md" }?["id"]?.string == garden)
        let welcome = try #require(store.summaries().first { $0.title == "Welcome" })
        #expect(store.page(welcome.id)!.body.contains("[[Garden|p:\(garden)]]"))
        #expect(store.summaries().filter { $0.title == "Garden" }.count == 1)
        let third = try await tools.call("import", ["dir": .string(dir)], agent: "test")
        #expect(third["created"] == 0 && third["skipped"] == 6)
    }

    /// The tools on a store: create, read, a whole-body update from a stale
    /// read merged with what changed since (yours winning a conflict), append,
    /// append to a day, properties, a collection query, tags; errors by code.
    @Test func toolRoundTrips() async throws {
        let (store, tools) = try scratch()
        defer { cleanUp(store) }
        let made = try await tools.call("create_page", ["markdown": "---\nStatus: Draft\n---\n# Plan\nOne\nTwo\nThree\n"], agent: "claude-code")
        let id = try #require(made["id"]?.string)
        let read = try await tools.call("read_page", ["title": "plan"], agent: nil)
        #expect(read["id"]?.string == id && read["props"] == ["Status": "Draft"])
        #expect(read["markdown"]?.string?.hasPrefix("---\nid: \(id)\n") == true && read["body"] == "# Plan\nOne\nTwo\nThree\n")
        let base = try #require(read["updated"]?.string)

        // You edit line "One" after the agent read; the agent rewrites "Three" from its old copy.
        try await Task.sleep(for: .milliseconds(5))
        try await store.updateBody(id, body: "# Plan\nOne (yours)\nTwo\nThree\n")
        let merged = try await tools.call("update_page", ["id": .string(id), "body": "# Plan\nOne\nTwo\nThree (agent)\n", "baseUpdated": .string(base)], agent: "claude-code")
        #expect(merged["merged"] == true)
        #expect(store.page(id)!.body == "# Plan\nOne (yours)\nTwo\nThree (agent)\n")
        // Both changed the same line: yours stays, the agent's version is kept.
        let base2 = try #require(merged["updated"]?.string)
        try await Task.sleep(for: .milliseconds(5))
        try await store.updateBody(id, body: "# Plan\nOne (yours)\nTwo, again\nThree (agent)\n")
        let clash = try await tools.call("update_page", ["id": .string(id), "body": "# Plan\nOne (yours)\nTwo (agent)\nThree (agent)\n", "baseUpdated": .string(base2)], agent: "claude-code")
        #expect(clash["conflicts"] == 1 && store.page(id)!.body.contains("Two, again"))
        #expect(store.revisions(id).contains { $0.reason == .conflict && $0.body.contains("Two (agent)") })
        // A base this process never handed out can't be merged: conflict, not an overwrite.
        await #expect(throws: Agent.Failure.self) {
            try await tools.call("update_page", ["id": .string(id), "body": "# Plan\n", "baseUpdated": "2020-01-01T00:00:00.000Z"], agent: "claude-code")
        }

        _ = try await tools.call("update_page", ["id": .string(id), "append": "- [ ] Ship #work"], agent: "claude-code")
        _ = try await tools.call("update_page", ["id": .string(id), "replace": ["find": "Two, again", "with": "Two"]], agent: "claude-code")
        #expect(store.page(id)!.body == "# Plan\nOne (yours)\nTwo\nThree (agent)\n- [ ] Ship #work\n")
        do {
            _ = try await tools.call("update_page", ["id": .string(id), "replace": ["find": "nope", "with": "x"]], agent: "claude-code")
            Issue.record("replace of a missing text succeeded")
        } catch { #expect(error.code == .notFound) }
        // The body before each agent change is a revision naming the agent.
        #expect(store.revisions(id).contains { $0.reason == .agent && $0.agentName == "claude-code" && $0.body.contains("Two, again") })

        let day = try await tools.call("append_daily", ["text": "Met Mina", "date": "2026-12-03"], agent: "claude-code")
        #expect(day["id"]?.string == PageID.daily("2026-12-03") && store.page(PageID.daily("2026-12-03"))!.body.hasSuffix("Met Mina\n"))

        let props = try await tools.call("set_property", ["id": .string(id), "name": "due", "value": "2026-12-05"], agent: "claude-code")
        #expect(props["props"] == ["Status": "Draft", "due": "2026-12-05"])
        #expect(store.page(id)!.props["due"] == .date("2026-12-05"))
        _ = try await tools.call("set_property", ["id": .string(id), "name": "status", "value": .null], agent: "claude-code")
        #expect(store.page(id)!.props["Status"] == nil)

        // A collection: rows typed by its columns, queried through a view or filters.
        let shelf = try await tools.call("create_page", ["title": "Shelf", "kind": "collection"], agent: "claude-code")
        let shelfId = try #require(shelf["id"]?.string)
        for (title, status) in [("Dune", "Done"), ("Emma", "In progress"), ("Ulysses", "Done")] {
            let row = try await tools.call("create_page", ["title": .string(title), "parentId": .string(shelfId)], agent: "claude-code")
            _ = try await tools.call("set_property", ["id": row["id"]!, "name": "status", "value": .string(status)], agent: "claude-code")
        }
        let done = try await tools.call("query_collection", ["id": .string(shelfId), "filters": [["property": "Status", "op": "is", "value": "Done"]],
                                                             "sort": ["property": "title", "descending": true]], agent: nil)
        #expect(done["rows"]?.array?.map { $0["title"] } == ["Ulysses", "Dune"])
        #expect(done["rows"]?.array?.first?["props"] == ["Status": "Done"])
        let tree = try await tools.call("list_tree", [:], agent: nil)
        #expect(tree.array?.first { $0["title"] == "Shelf" }?["rows"] == 3)
        #expect(try await tools.call("list_tags", .null, agent: nil) == [["tag": "work", "count": 1]])
        #expect(try await tools.call("search", ["query": "#work"], agent: nil).array?.map { $0["id"] } == [.string(id)])

        // Errors carry the contract's codes.
        try await store.createPage(title: "Twin")
        try await store.createPage(title: "Twin")
        do { _ = try await tools.call("read_page", ["title": "Twin"], agent: nil); Issue.record("ambiguous") } catch {
            #expect(error.code == .ambiguous && error.candidates?.count == 2)
        }
        do { _ = try await tools.call("create_page", ["title": "x"], agent: nil); Issue.record("unnamed write") } catch { #expect(error.code == .invalid) }
        let ro = AgentTools(store: try Store(readOnlyURL: store.url), readOnly: true)
        #expect(try await ro.call("read_page", ["id": .string(id)], agent: nil)["title"] == "Plan")
        do { _ = try await ro.call("append_daily", ["text": "x"], agent: "a"); Issue.record("read-only write") } catch { #expect(error.code == .readOnly) }
    }

    /// The socket is 0600 next to a scratch store (never the default one's), a client names
    /// itself, tools answer, errors carry their code, and a second server for the same store
    /// refuses to take the socket. An answer bigger than the socket's buffer (an import's
    /// report, a big vault's tree) is written whole: accepted sockets are non-blocking (they
    /// inherit it from the listener), and a write that would block used to drop the rest, so
    /// `bit import` of 1,000 files never returned.
    @Test func socketRoundTripAndLargeAnswers() async throws {
        do {
            let (store, tools) = try scratch()
            defer { cleanUp(store) }
            let url = AgentSocket.url(forDatabase: store.url)
            #expect(url != AgentSocket.url(forDatabase: Store.defaultURL))
            let server = AgentSocketServer(path: url.path) { line, session in await AgentRPC.handle(line, tools: tools, session: session) }
            try server.start()
            defer { server.stop() }
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            #expect(throws: AgentSocket.Failure.self) { try AgentSocketServer(path: url.path) { _, _ in nil }.start() }

            let result: JSONValue = try await Task.detached {
                let client = try #require(AgentSocketClient(path: url.path))
                _ = try client.call("hello", ["agent": "Claude Code"]).get()
                let made = try client.call("create_page", ["title": "From the socket"]).get()
                guard case .failure(let f) = try client.call("read_page", ["id": "nope"]) else { return .null }
                #expect(f.code == .notFound)
                return made
            }.value
            #expect(store.page(try #require(result["id"]?.string))?.title == "From the socket")
            #expect(store.outbox().last?.device == "agent-claude-code")
        }
        do {
            var fds: [Int32] = [0, 0]
            #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
            let (writer, reader) = (fds[0], fds[1])
            _ = fcntl(writer, F_SETFL, fcntl(writer, F_GETFL) | O_NONBLOCK)
            let big = Data(repeating: 0x61, count: 2 * 1024 * 1024)
            let sent = Task.detached {
                AgentSocketServer.Connection.writeAll(writer, big)
                close(writer)
            }
            // The reader starts late, so the writer fills the buffer first.
            try await Task.sleep(for: .milliseconds(200))
            let received: Int = await Task.detached {
                var total = 0
                var chunk = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let n = read(reader, &chunk, chunk.count)
                    if n < 0, errno == EINTR { continue }
                    guard n > 0 else { break }
                    total += n
                }
                close(reader)
                return total
            }.value
            await sent.value
            #expect(received == big.count)
        }
    }

    /// An agent's ops say who wrote them and never merge into yours (or yours into its); seen
    /// again from the server, one is ours, not a remote edit. Its rapid edits make one version:
    /// 100 appends keep one revision, the body from before them, so Revert To undoes the whole
    /// burst; your edit in between, ten minutes, or another agent start a new one.
    @Test func agentEditsKeepTheirDeviceAndOneRevisionPerBurst() async throws {
        do {
            let (store, _) = try scratch()
            defer { cleanUp(store) }
            let page = try await store.createPage(title: "Notes")
            try await Store.$agent.withValue("claude-code") { try await store.updateBody(page.id, body: "# Notes\nfrom the agent\n") }
            try await store.updateBody(page.id, body: "# Notes\nfrom the agent\nand you\n")
            let rows = store.outbox()
            #expect(rows.filter { $0.entity == "page" }.map(\.device) == [store.deviceId, "agent-claude-code", store.deviceId])
            // The body before the agent's change, as a revision every device gets.
            #expect(rows.filter { $0.entity == "revision" }.map(\.device) == ["agent-claude-code"])
            #expect(store.revisions(page.id).map(\.reason) == [.agent])

            let agentOp = try #require(rows.first { $0.entity == "page" && $0.device == "agent-claude-code" })
            try await store.applyRemote([agentOp.op], lastSeq: 1)
            #expect(!store.outbox().contains { $0.opId == agentOp.opId })
            #expect(store.page(page.id)!.body == "# Notes\nfrom the agent\nand you\n")
        }
        do {
            let ms = Mutex<UInt64>(1_764_374_400_000)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bit-agent-\(UUID().uuidString)")
            let store = try Store(url: folder.appendingPathComponent("bit.sqlite"), device: "mac", nowMs: { ms.withLock { $0 += 1; return $0 } })
            defer { cleanUp(store) }
            let tools = AgentTools(store: store)
            let page = try await store.createPage(body: "# Log\nyours\n")
            func append(_ text: String, as agent: String = "claude-code") async throws {
                _ = try await tools.call("update_page", ["id": .string(page.id), "append": .string(text)], agent: agent)
            }
            func kept() -> [Revision] { store.revisions(page.id).filter { $0.reason == .agent } }

            for n in 1...100 { try await append("line \(n)") }
            #expect(kept().count == 1)
            #expect(kept().first?.body == "# Log\nyours\n")

            // Your edit in between: the agent's next change starts a new burst.
            let yours = try #require(store.page(page.id)).body + "and you\n"
            try await store.updateBody(page.id, body: yours)
            try await append("after you")
            try await append("and on")
            #expect(kept().count == 2)
            #expect(kept().first?.body == yours)

            // Ten minutes after the burst began: another revision.
            ms.withLock { $0 += UInt64(Store.agentBurst * 1000) }
            let before = try #require(store.page(page.id)).body
            try await append("later")
            #expect(kept().count == 3)
            #expect(kept().first?.body == before)

            // Another agent: a revision of its own.
            let beforeOther = try #require(store.page(page.id)).body
            try await append("from codex", as: "codex")
            #expect(kept().count == 4)
            #expect(kept().first?.agentName == "codex")
            #expect(kept().first?.body == beforeOther)
            // The burst's revisions go to the other devices, one each.
            #expect(store.outbox().filter { $0.entity == "revision" }.count == 4)
        }
    }
}

// Arguments written as literals.
extension JSONValue: ExpressibleByDictionaryLiteral, ExpressibleByArrayLiteral,
                     ExpressibleByStringLiteral, ExpressibleByBooleanLiteral,
                     ExpressibleByIntegerLiteral {
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements, uniquingKeysWith: { a, _ in a })) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
}
