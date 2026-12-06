import Foundation
import Testing
@testable import BitKit

/// Two (or three) stores syncing through an in-memory Vault with the same
/// rules as the Durable Object: seq per new opId, dedupe, ack to the sender,
/// broadcast to the others, backlog on connect, per-field LWW snapshot.
actor FakeVault: SyncTransport {
    private(set) var log: [SyncOp] = []
    private var seqByOpId: [String: Int] = [:]
    private var connections: [FakeConnection] = []
    /// Drop the next push's ack and close that connection (a lost ack).
    var dropNextAck = false

    func setDropNextAck() { dropNextAck = true }

    nonisolated func connect(since: Int) async throws -> any SyncConnection {
        await open(since: since)
    }

    private func open(since: Int) -> FakeConnection {
        let c = FakeConnection(vault: self)
        connections.append(c)
        c.deliver(.ops(log.filter { ($0.seq ?? 0) > since }, head: log.count))
        return c
    }

    nonisolated func snapshot() async throws -> SyncSnapshot { await makeSnapshot() }
    nonisolated func checkToken() async throws {}
    /// `GET /api/health` fails this many more times (offline, an error page).
    private var featureFailures = 0
    func setFeatureFailures(_ n: Int) { featureFailures = n }
    /// What the server lists; nil = everything this build knows.
    private var featureList: Set<String>?
    func setFeatures(_ f: Set<String>?) { featureList = f }
    func features() async throws -> Set<String> {
        if featureFailures > 0 { featureFailures -= 1; throw URLError(.notConnectedToInternet) }
        return featureList ?? SyncFeatures.all.union(["blobs"])
    }
    /// What an older Worker rejects: an op with an unknown kind or property type (the client drops it).
    private func rejected(_ op: SyncOp) -> Bool {
        guard let features = featureList else { return false }
        if !features.contains("searches"), op.fields["kind"] == .string("search") { return true }
        if !features.contains("pageLinks"), op.fields.contains(where: { $0.key.hasPrefix("props.") && PropValue(json: $0.value)?.type == .page }) { return true }
        return false
    }
    private var blobs: [String: (Data, String)] = [:]
    /// Blobs this vault turns down for good (413, as the Worker does over `MAX_BLOB_BYTES`).
    private var refused: Set<String> = []
    func setRefused(_ shas: Set<String>) { refused = shas }
    func hasBlob(_ sha: String) -> Bool { blobs[sha] != nil }
    func putBlob(_ sha: String, data: Data, mime: String) async throws {
        if refused.contains(sha) { throw SyncError.server(413) }
        blobs[sha] = (data, mime)
    }
    func getBlob(_ sha: String) async throws -> (data: Data, mime: String) {
        guard let b = blobs[sha] else { throw SyncError.server(404) }
        return b
    }

    private func makeSnapshot() -> SyncSnapshot {
        var entities: [String: SyncSnapshot.Entity] = [:]
        for op in log {
            var e = entities[op.id] ?? SyncSnapshot.Entity(entity: op.entity, id: op.id, fields: [:], clocks: [:], deleted: false)
            if e.deleted { continue }
            if op.fields["deleted"] == .bool(true) {
                e = SyncSnapshot.Entity(entity: op.entity, id: op.id, fields: [:], clocks: ["deleted": op.hlc], deleted: true)
            } else {
                for (k, v) in op.fields where e.clocks[k].map({ op.hlc > $0 }) ?? true {
                    e.fields[k] = v
                    e.clocks[k] = op.hlc
                }
            }
            entities[op.id] = e
        }
        return SyncSnapshot(entities: Array(entities.values), seq: log.count)
    }

    func push(_ ops: [SyncOp], from sender: FakeConnection) {
        var acks: [SyncAck] = []
        var fresh: [SyncOp] = []
        for var op in ops {
            if rejected(op) {
                acks.append(SyncAck(opId: op.opId, seq: nil, error: "bad value"))
                continue
            }
            if let seq = seqByOpId[op.opId] {
                acks.append(SyncAck(opId: op.opId, seq: seq))
                continue
            }
            op.seq = log.count + 1
            log.append(op)
            seqByOpId[op.opId] = op.seq
            acks.append(SyncAck(opId: op.opId, seq: op.seq))
            fresh.append(op)
        }
        if dropNextAck {
            dropNextAck = false
            sender.finish()
        } else {
            sender.deliver(.ack(acks))
        }
        for c in connections where c !== sender && !c.isClosed {
            c.deliver(.ops(fresh, head: log.count))
        }
    }

    func remove(_ c: FakeConnection) { connections.removeAll { $0 === c } }

    // Share links, as the Worker does them: a claim per page, images
    // copied from the blob store (missing ones reported), Off deletes.
    struct Share { var pageId: String; var html: String; var images: Set<String> }
    private(set) var shares: [String: Share] = [:]

    func putShare(_ slug: String, pageId: String, html: String, blobs: [String], wait: Bool) async throws -> [String] {
        if let held = shares[slug], held.pageId != pageId, shareFieldSlug(held.pageId) == slug { throw SyncError.conflict }
        let missing = blobs.filter { self.blobs[$0] == nil }
        if wait, !missing.isEmpty { return missing }
        shares[slug] = Share(pageId: pageId, html: html, images: Set(blobs).subtracting(missing))
        return missing
    }

    func deleteShare(_ slug: String) async throws { shares.removeValue(forKey: slug) }

    /// The slug a page's synced `share` field names (the server reads its snapshot).
    private func shareFieldSlug(_ pageId: String) -> String? {
        guard let e = makeSnapshot().entities.first(where: { $0.id == pageId }), !e.deleted,
              case .string(let s)? = e.fields["share"], e.fields["trashedAt"] == nil || e.fields["trashedAt"] == .null else { return nil }
        return ShareSetting(s)?.slug
    }

    /// The share GC (the hourly alarm, without its grace period).
    func collectShares() {
        for (slug, share) in shares where shareFieldSlug(share.pageId) != slug { shares.removeValue(forKey: slug) }
    }
}

final class FakeConnection: SyncConnection, @unchecked Sendable {
    let messages: AsyncStream<ConnectionEvent>
    private let continuation: AsyncStream<ConnectionEvent>.Continuation
    private weak var vault: FakeVault?
    private let lock = NSLock()
    private var closed = false

    init(vault: FakeVault) {
        self.vault = vault
        (messages, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
    }

    var isClosed: Bool { lock.withLock { closed } }

    func deliver(_ m: ServerMessage) {
        guard !isClosed else { return }
        continuation.yield(.message(m))
    }

    func finish() {
        lock.withLock { closed = true }
        continuation.finish()
    }

    func push(_ ops: [SyncOp]) async throws {
        guard !isClosed, let vault else { throw SyncError.server(0) }
        await vault.push(ops, from: self)
    }

    func ack(seq: Int) async throws {}

    func close() async {
        finish()
        await vault?.remove(self)
    }
}

@Suite(.serialized) struct EngineTests {

    struct Device {
        let store: Store
        let engine: SyncEngine
    }

    private func device(_ vault: FakeVault) throws -> Device {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-sync-\(UUID().uuidString)")
        let store = try Store(url: dir.appendingPathComponent("bit.sqlite"))
        return Device(store: store, engine: SyncEngine(store: store, transport: vault, sendDelay: .milliseconds(10), initialBackoff: 0.05))
    }

    /// Brings every device online until nothing is left to send anywhere
    /// (merges create new ops, which travel again).
    private func settle(_ devices: [Device]) async {
        for _ in 0..<4 {
            for d in devices { await d.engine.start() }
            for d in devices { _ = await d.engine.waitUntilIdle(timeout: .seconds(5)) }
            try? await Task.sleep(for: .milliseconds(80))
            if devices.allSatisfy({ $0.store.outboxCount == 0 }) { break }
        }
        for d in devices { _ = await d.engine.waitUntilIdle(timeout: .seconds(5)) }
    }

    private func offline(_ devices: [Device]) async {
        for d in devices { await d.engine.stop() }
    }

    /// Per-field LWW: the newest write of each field wins on both devices, and an older pending
    /// value never overwrites a newer remote one. Properties are per key: two devices editing
    /// different properties offline both keep their edit, the same property takes the newer
    /// write, and a removed property stays removed against an older set. A new device gets the
    /// same from the snapshot.
    @Test func lastWriterWinsPerFieldAndPropertyKey() async throws {
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let page = try await a.store.createPage(title: "Shared")
            await settle([a, b])
            #expect(b.store.page(page.id)?.title == "Shared")

            await offline([a, b])
            try await a.store.setIcon(page.id, symbol: "star", color: "red")      // older
            try await Task.sleep(for: .milliseconds(5))
            try await b.store.setIcon(page.id, symbol: "flag", color: "blue")     // newer
            try await a.store.setPinned(page.id, true)                            // only A touched it
            try await b.store.updateBody(page.id, body: "# Shared\nfrom B")      // only B touched it
            await settle([a, b])

            for d in [a, b] {
                let p = try #require(d.store.page(page.id))
                #expect(p.icon == "flag" && p.iconColor == "blue")
                #expect(p.pinned)
                #expect(p.body == "# Shared\nfrom B")
            }
            #expect(a.store.outboxCount == 0 && b.store.outboxCount == 0)
        }
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let page = try await a.store.createPage(title: "Essay")
            try await a.store.setProp(page.id, key: "Status", .select("Draft"))
            try await a.store.setProp(page.id, key: "Tags", .multi(["writing"]))
            await settle([a, b])
            #expect(b.store.page(page.id)?.props["Status"] == .select("Draft"))

            await offline([a, b])
            try await a.store.setProp(page.id, key: "Status", .select("Review"))       // A: Status
            try await b.store.setProp(page.id, key: "Due", .date("2026-12-03"))         // B: a new key
            try await a.store.setProp(page.id, key: "Tags", .multi(["writing", "m4"]))  // older…
            try await Task.sleep(for: .milliseconds(5))
            try await b.store.setProp(page.id, key: "Tags", nil)                         // …newer: removed
            await settle([a, b])

            let c = try device(vault)
            await settle([c])
            for d in [a, b, c] {
                let p = try #require(d.store.page(page.id))
                #expect(p.props["Status"] == .select("Review"))
                #expect(p.props["Due"] == .date("2026-12-03"))
                #expect(p.props["Tags"] == nil)
                #expect(d.store.outboxCount == 0)
            }
            // Each key travelled as its own field.
            #expect(await vault.log.contains { $0.fields["props.Due"] != nil && $0.fields["props.Status"] == nil })
        }
    }

    /// The iPhone going to the background and back (`stop()`, `start()`): a
    /// write made while connected again still goes out on its own, not only
    /// at the next reconnect. Stopping used to end the store's one change
    /// stream for good (cancelling an `AsyncStream`'s consumer finishes it).
    @Test func writesStillSendAfterStopAndStart() async throws {
        let vault = FakeVault()
        let a = try device(vault)
        await settle([a])
        await offline([a])
        await a.engine.start()
        _ = await a.engine.waitUntilIdle(timeout: .seconds(5))
        let page = try await a.store.createPage(title: "After the foreground")
        for _ in 0..<300 where a.store.outboxCount > 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(a.store.outboxCount == 0)
        #expect(await vault.log.contains { $0.id == page.id })
    }

    /// A lost ack: the op stays in flight, goes again on reconnect, and the
    /// server keeps it once. Nothing is applied twice.
    @Test func sendAckResendIsIdempotent() async throws {
        let vault = FakeVault()
        let a = try device(vault), b = try device(vault)
        await settle([a, b])
        await vault.setDropNextAck()
        let page = try await a.store.createPage(title: "Once")
        try await a.store.updateBody(page.id, body: "# Once\nline")
        await settle([a, b])

        let log = await vault.log
        #expect(Set(log.map(\.opId)).count == log.count)        // no duplicate seqs
        #expect(a.store.outboxCount == 0)
        #expect(b.store.page(page.id)?.body == "# Once\nline")
        #expect(b.store.summaries().filter { $0.id == page.id }.count == 1)
        #expect(a.store.page(page.id)?.syncedBody == "# Once\nline")
    }

    /// Offline edits to different paragraphs both survive; edits to the same paragraph: the
    /// newer one wins on both devices and the other is kept as a revision on both. Both devices
    /// make today's note offline (same id, both from the template) and write in it: one page,
    /// both lines, no conflict.
    @Test func offlineBodyEditsMerge() async throws {
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let page = try await a.store.createPage(body: "# Plan\none\ntwo\nthree\n")
            await settle([a, b])

            await offline([a, b])
            try await a.store.updateBody(page.id, body: "# Plan\nONE (mac)\ntwo\nthree\n")
            try await b.store.updateBody(page.id, body: "# Plan\none\ntwo\nTHREE (phone)\n")
            await settle([a, b])
            for d in [a, b] {
                #expect(d.store.page(page.id)?.body == "# Plan\nONE (mac)\ntwo\nTHREE (phone)\n")
            }

            await offline([a, b])
            try await a.store.updateBody(page.id, body: "# Plan\nONE (mac)\ntwo, said the mac\nTHREE (phone)\n")
            try await Task.sleep(for: .milliseconds(5))
            try await b.store.updateBody(page.id, body: "# Plan\nONE (mac)\ntwo, said the phone\nTHREE (phone)\n")   // newer
            await settle([a, b])
            let final = "# Plan\nONE (mac)\ntwo, said the phone\nTHREE (phone)\n"
            #expect(a.store.page(page.id)?.body == final)
            #expect(b.store.page(page.id)?.body == final)
            // The losing version is on both devices (revisions sync as their own entity), once each.
            for d in [a, b] {
                let kept = d.store.revisions(page.id).filter { $0.reason == .sync }
                #expect(kept.filter { $0.body.contains("two, said the mac") }.count == 1)
            }
        }
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let iso = "2026-11-29"
            let da = try await a.store.dailyPage(iso, locale: Locale(identifier: "en_US"))
            let db = try await b.store.dailyPage(iso, locale: Locale(identifier: "en_US"))
            #expect(da.id == db.id)
            try await a.store.updateBody(da.id, body: da.body + "From the Mac\n")
            try await b.store.updateBody(db.id, body: db.body + "From the phone\n")
            await settle([a, b])

            for d in [a, b] {
                let body = try #require(d.store.page(da.id)?.body)
                #expect(body.contains("From the Mac") && body.contains("From the phone"))
                #expect(d.store.summaries().filter { $0.dailyDate == iso }.count == 1)
                #expect(d.store.revisions(da.id).filter { $0.reason == .sync }.isEmpty)
            }
            #expect(a.store.page(da.id)?.body == b.store.page(da.id)?.body)
        }
    }

    /// A page deleted for good on one device while the other edited it offline: the delete is
    /// final, and the late edit survives as a new page with its icon and properties. A page
    /// moved under a parent that the other device deletes for good (the tombstone misses it: it
    /// wasn't in that subtree there) comes back at the top level on both instead of dangling.
    @Test func deleteForeverBeatsOfflineEdits() async throws {
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let page = try await a.store.createPage(body: "# Doomed\nold text\n")
            try await a.store.setIcon(page.id, symbol: "star", color: "red")
            try await a.store.addProp(page.id, name: "Status", .select("Draft"))
            try await a.store.addProp(page.id, name: "Due", .date("2026-12-03"))
            await settle([a, b])

            await offline([a, b])
            try await a.store.trash(page.id)
            try await a.store.deleteForever(page.id)
            try await b.store.updateBody(page.id, body: "# Doomed\nold text\nwritten offline\n")
            await settle([a])
            await settle([a, b])

            #expect(a.store.page(page.id) == nil && b.store.page(page.id) == nil)
            for d in [a, b] {
                let rescued = d.store.summaries().filter { $0.title == "Doomed" }
                #expect(rescued.count == 1)
                let copy = try #require(rescued.first.flatMap { d.store.page($0.id) })
                #expect(copy.body.contains("written offline"))
                #expect(copy.icon == "star" && copy.props == ["Status": .select("Draft"), "Due": .date("2026-12-03")])
                #expect(copy.propOrder == ["Status", "Due"])
            }
            // A late op for the deleted id doesn't bring it back.
            await offline([a, b])
            try await a.store.applyRemote([SyncOp(entity: "page", id: page.id, fields: ["pinned": .bool(true)],
                                                  hlc: HLC(wallMs: UInt64(Date().timeIntervalSince1970 * 1000) + 1000, counter: 0, node: "zz"),
                                                  device: "zz")], lastSeq: nil)
            #expect(a.store.page(page.id) == nil)
        }
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let parent = try await a.store.createPage(title: "Parent")
            let child = try await a.store.createPage(title: "Moved in")
            await settle([a, b])

            await offline([a, b])
            try await a.store.move(child.id, toParent: parent.id, index: 0)
            try await b.store.trash(parent.id)
            try await b.store.deleteForever(parent.id)
            await settle([b])
            await settle([a, b])

            for d in [a, b] {
                #expect(d.store.page(parent.id) == nil)
                let p = try #require(d.store.page(child.id))
                #expect(p.parentId == nil)
                #expect(d.store.summaries().contains { $0.id == child.id })
                #expect(d.store.outboxCount == 0)
            }
            #expect(a.store.page(child.id)?.sortKey == b.store.page(child.id)?.sortKey)
        }
    }

    /// A third device starts from the snapshot and ends up with the same pages.
    @Test func newDeviceBootstrapsFromTheSnapshot() async throws {
        let vault = FakeVault()
        let a = try device(vault)
        let p = try await a.store.createPage(body: "# Hello\nworld\n")
        try await a.store.setIcon(p.id, symbol: "star", color: "red")
        // An attachment: uploaded by the engine, downloaded on demand elsewhere.
        let png = Data((0..<4096).map { UInt8($0 % 251) })
        let markdown = try await a.store.addBlob(png, mime: "image/png", name: "pic")
        try await a.store.updateBody(p.id, body: "# Hello\nworld\n\(markdown)\n")
        await settle([a])
        let sha = Store.sha256(png)
        #expect(a.store.pendingBlobUploads().isEmpty)
        let c = try device(vault)
        await settle([c])
        #expect(c.store.page(p.id)?.body.contains("blob:\(sha)") == true)
        #expect(c.store.localBlob(sha) == nil)
        #expect(await c.engine.fetchBlob(sha))
        #expect(c.store.localBlob(sha).flatMap { try? Data(contentsOf: $0) } == png)
        #expect(c.store.blob(sha)?.mime == "image/png")
        try await a.store.updateBody(p.id, body: "# Hello\nworld\n")
        await settle([a, c])
        #expect(c.store.page(p.id)?.icon == "star")
        #expect(c.store.lastSeq == (await vault.log.count))
        #expect(c.store.outboxCount == 0)
    }

    /// A blob the server refuses for good (too large) is marked and skipped: the attachments
    /// added after it still upload (before, the first refusal stopped every later upload).
    @Test func aRefusedBlobDoesNotHoldBackTheRest() async throws {
        let vault = FakeVault()
        let a = try device(vault)
        let big = Data((0..<4096).map { UInt8($0 % 7) }), small = Data((0..<4096).map { UInt8($0 % 11) })
        let bigSha = Store.sha256(big), smallSha = Store.sha256(small)
        await vault.setRefused([bigSha])
        _ = try await a.store.addBlob(big, mime: "video/quicktime", name: "big.mov")
        try await Task.sleep(for: .milliseconds(5))
        _ = try await a.store.addBlob(small, mime: "image/png", name: "pic.png")
        await settle([a])
        try await Task.sleep(for: .milliseconds(100))
        #expect(await vault.hasBlob(smallSha))
        #expect(!(await vault.hasBlob(bigSha)))
        #expect(a.store.refusedBlobs() == [bigSha])
        #expect(a.store.pendingBlobUploads().isEmpty)
    }

    /// No answer from `GET /api/health` (offline, an error page) is not an old server: the
    /// engine tries again, and properties and the other gated fields go out once it knows,
    /// instead of being stripped for good. A saved search and a page-link value never reach a
    /// server without their features (an older Worker rejects them, and a rejected op is
    /// dropped with the body edit coalesced into it): the body edit goes now, the rest waits in
    /// the outbox and goes once the feature appears.
    @Test func gatedFieldsWaitForTheServer() async throws {
        do {
            let vault = FakeVault()
            let a = try device(vault), b = try device(vault)
            let page = try await a.store.createPage(title: "Essay")
            try await a.store.addProp(page.id, name: "Status", .select("Draft"))
            try await a.store.setPrintTemplate(page.id, "simple:serif")
            await vault.setFeatureFailures(1)
            await settle([a])
            await settle([a, b])
            for d in [a, b] {
                let p = try #require(d.store.page(page.id))
                #expect(p.props == ["Status": .select("Draft")] && p.propOrder == ["Status"])
                #expect(p.printTemplate == "simple:serif")
                #expect(d.store.outboxCount == 0)
            }
        }
        do {
            let vault = FakeVault()
            await vault.setFeatures(SyncFeatures.all.subtracting(["searches", "pageLinks"]).union(["blobs"]))
            let a = try device(vault), b = try device(vault)
            let target = try await a.store.createPage(title: "Target")
            let page = try await a.store.createPage(title: "Notes")
            await settle([a, b])

            await offline([a])
            let search = try await a.store.createSearch(name: "Travel", query: "#travel")
            try await a.store.setProp(page.id, key: "Related", .pages([PageRef(id: target.id, title: "Target")]))
            try await a.store.updateBody(page.id, body: "# Notes\nTyped while offline")       // coalesced with the property
            await settle([a, b])
            #expect(b.store.page(page.id)?.body == "# Notes\nTyped while offline")
            #expect(b.store.page(page.id)?.props.isEmpty == true)
            #expect(b.store.page(search.id) == nil)
            #expect(a.store.outboxCount == 2)                                                  // held, not dropped

            // The Worker is deployed: on the next connect they go up.
            await vault.setFeatures(nil)
            await offline([a])
            await settle([a, b])
            #expect(b.store.page(page.id)?.props["Related"]?.pageRefs.map(\.id) == [target.id])
            #expect(b.store.page(search.id)?.kind == .search && b.store.page(search.id)?.query == "#travel")
            #expect(a.store.outboxCount == 0)
            #expect(b.store.backlinks(target.id).map(\.source.id) == [page.id])
        }
    }

    /// A schema change on one device (rename a column, change its type, add
    /// an option) against a row edit on the other: both land. Rows store
    /// values under the column's stable key, so the rename never touches them.
    @Test func schemaChangeAgainstARowEdit() async throws {
        let vault = FakeVault()
        let a = try device(vault), b = try device(vault)
        let books = try await a.store.createCollection(title: "Books")
        var schema = try #require(books.schema)
        let status = schema[0]
        let pages = PropDef(name: "Pages", type: .text)
        schema.append(pages)
        try await a.store.setSchema(books.id, schema)
        let row = try await a.store.addRow(to: books.id, title: "Piranesi", props: [status.key: .select("Not started"), pages.key: .text("272")])
        await settle([a, b])

        await offline([a, b])
        // A: rename Status → State, add an option, and make Pages a number column.
        schema[0].name = "State"
        schema[0].options.append("Abandoned")
        schema[2].type = .number
        try await a.store.setSchema(books.id, schema)
        // B: edits the row's values meanwhile.
        try await b.store.setProp(row.id, key: status.key, .select("Done"))
        try await b.store.setProp(row.id, key: pages.key, .text("288"))
        await settle([a, b])

        for d in [a, b] {
            let s = try #require(d.store.page(books.id)?.schema)
            #expect(s.map(\.name) == ["State", "Date", "Pages"])
            #expect(s[0].options.last == "Abandoned")
            let r = try #require(d.store.collectionRows(books.id).first)
            #expect(r.value(s[0]) == .select("Done"))
            #expect(r.value(s[2]) == .number(288))          // read as the new type, not rewritten
            #expect(d.store.schema(forRow: row.id)?.count == 3)
        }
    }

    /// A share's whole life: Live uploads (with its image, uploaded first
    /// when the server lacks it) and follows edits; another page can't take
    /// its link; a custom link moves it; Off on one device removes it even
    /// though the other device uploaded it (the GC), and Off on the device
    /// that uploaded it deletes it at once.
    @Test func shareLifecycle() async throws {
        let vault = FakeVault()
        let a = try device(vault), b = try device(vault)
        let render: ShareSync.Renderer = { page, slug, _ in
            HTMLRenderer.render(page.body, options: .init(image: { src in src.hasPrefix("blob:") ? "/s/\(slug)/b/\(src.dropFirst(5))" : nil }))
        }
        let shareA = ShareSync(store: a.store, transport: vault, render: render)
        let png = Data((0..<2048).map { UInt8($0 % 13) })
        let image = try await a.store.addBlob(png, mime: "image/png", name: "pic.png")
        let sha = Store.sha256(png)
        let page = try await a.store.createPage(body: "# Trip\nDay one\n\(image)\n")
        try await a.store.setShare(page.id, ShareSetting(mode: .live, slug: "AbCdEfGhIjKlMnOpQrStUv"))
        // Upload before sync ran: the image isn't on the server yet.
        var pass = await shareA.reconcile()
        #expect(pass.uploaded == ["AbCdEfGhIjKlMnOpQrStUv"])
        var share = try #require(await vault.shares["AbCdEfGhIjKlMnOpQrStUv"])
        #expect(share.html.contains("Day one") && share.images == [sha])
        #expect(await vault.shares.count == 1)

        // Nothing changed: nothing to do. An edit: Live uploads again.
        pass = await shareA.reconcile()
        #expect(pass.uploaded.isEmpty)
        try await Task.sleep(for: .milliseconds(5))
        try await a.store.updateBody(page.id, body: "# Trip\nDay one, then two\n\(image)\n")
        pass = await shareA.reconcile()
        #expect(pass.uploaded.count == 1)
        share = try #require(await vault.shares["AbCdEfGhIjKlMnOpQrStUv"])
        #expect(share.html.contains("then two"))
        await settle([a, b])

        // Another page can't take a link that's in use.
        let other = try await b.store.createPage(title: "Other")
        try await b.store.setShare(other.id, ShareSetting(mode: .snapshot, slug: "mine"))
        await settle([a, b])
        let shareB = ShareSync(store: b.store, transport: vault, render: render)
        await #expect(throws: SyncError.conflict) { try await shareB.claim("AbCdEfGhIjKlMnOpQrStUv", for: other.id) }
        // A custom link: claimed, then the old one goes.
        try await shareA.claim("trip-2026", for: page.id)
        await shareA.reconcile()
        #expect(await vault.shares["AbCdEfGhIjKlMnOpQrStUv"] == nil)
        #expect(await vault.shares["trip-2026"]?.pageId == page.id)
        #expect(a.store.page(page.id)?.share == "live:trip-2026")

        // Off on B (which never uploaded it): A deletes it when it syncs; the GC is the backstop.
        await settle([a, b])
        try await b.store.setShare(page.id, nil)
        await settle([a, b])
        await vault.collectShares()          // the share's page no longer points at it
        #expect(await vault.shares["trip-2026"] == nil)
        pass = await shareA.reconcile()
        #expect(pass.deleted == ["trip-2026"])

        // Off on the device that uploaded: deleted at once.
        await shareB.reconcile()
        #expect(await vault.shares["mine"]?.pageId == other.id)
        try await b.store.setShare(other.id, nil)
        pass = await shareB.reconcile()
        let left = await vault.shares
        #expect(pass.deleted == ["mine"] && left.isEmpty)
    }

    /// One attachment the server refuses (too large) doesn't stop a live share: the other new
    /// photo still uploads, the page goes up without the refused one, and the pass is done.
    @Test func shareUploadsPastARefusedBlob() async throws {
        let vault = FakeVault()
        let a = try device(vault)
        let render: ShareSync.Renderer = { page, slug, _ in
            HTMLRenderer.render(page.body, options: .init(image: { src in src.hasPrefix("blob:") ? "/s/\(slug)/b/\(src.dropFirst(5))" : nil }))
        }
        let share = ShareSync(store: a.store, transport: vault, render: render)
        let big = Data((0..<3000).map { UInt8($0 % 17) }), photo = Data((0..<3000).map { UInt8($0 % 19) })
        let bigSha = Store.sha256(big), photoSha = Store.sha256(photo)
        await vault.setRefused([bigSha])
        let first = try await a.store.addBlob(big, mime: "image/png", name: "big.png")
        let second = try await a.store.addBlob(photo, mime: "image/png", name: "new.png")
        let page = try await a.store.createPage(body: "# Trip\n\(first)\n\(second)\n")
        try await a.store.setShare(page.id, ShareSetting(mode: .live, slug: "refusedblobtest"))
        let pass = await share.reconcile()
        #expect(pass.uploaded == ["refusedblobtest"] && pass.isDone)
        let s = try #require(await vault.shares["refusedblobtest"])
        #expect(s.images == [photoSha])
        #expect(a.store.refusedBlobs() == [bigSha])
        #expect(await share.reconcile().uploaded.isEmpty)       // recorded: nothing to redo
    }

    /// A device that has the page but not its new photo (another device added it and hasn't
    /// uploaded it yet) publishes without it but doesn't record the page as uploaded; once the
    /// photo reaches the server, its next pass copies it into the share.
    @Test func shareStaysPendingUntilTheBlobArrives() async throws {
        let vault = FakeVault()
        let a = try device(vault), b = try device(vault)
        let render: ShareSync.Renderer = { page, slug, _ in
            HTMLRenderer.render(page.body, options: .init(image: { src in src.hasPrefix("blob:") ? "/s/\(slug)/b/\(src.dropFirst(5))" : nil }))
        }
        let shareB = ShareSync(store: b.store, transport: vault, render: render)
        let photo = Data((0..<3000).map { UInt8($0 % 23) })
        let md = try await a.store.addBlob(photo, mime: "image/jpeg", name: "p.jpg")    // only A has it
        let page = try await b.store.createPage(body: "# Live\n\(md)\n")
        try await b.store.setShare(page.id, ShareSetting(mode: .live, slug: "pendingblobtest"))
        var pass = await shareB.reconcile()
        #expect(pass.pending == ["pendingblobtest"] && pass.uploaded.isEmpty)
        #expect(await vault.shares["pendingblobtest"]?.images.isEmpty == true)
        await settle([a])                                                              // A uploads it
        #expect(await vault.hasBlob(Store.sha256(photo)))
        pass = await shareB.reconcile()
        #expect(pass.uploaded == ["pendingblobtest"] && pass.isDone)
        #expect(await vault.shares["pendingblobtest"]?.images == [Store.sha256(photo)])
    }

    /// A nudge (a nearby device that reaches the server, the network back) retries at once
    /// and starts the backoff over. The server is down for a while, so the engine waits longer
    /// each time; a nudge's try fails too (still down); then the server is back: the next try
    /// comes after the first delay again, not after the doubled one (before: 3.2 s here).
    @Test func nudgeStartsTheBackoffOver() async throws {
        let vault = FakeVault()
        let a = try device(vault)
        await vault.setFeatureFailures(1_000)
        await a.engine.start()
        try await Task.sleep(for: .milliseconds(1_700))     // 0.05 + 0.1 + 0.2 + 0.4 + 0.8 s of retries, then 1.6 s
        await vault.setFeatureFailures(1)
        let page = try await a.store.createPage(body: "# Back\n")
        await a.engine.reconnectNow()                         // fails once more, then the server is back
        let start = ContinuousClock.now
        while await !vault.log.contains(where: { $0.id == page.id }), ContinuousClock.now - start < .seconds(10) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let waited = ContinuousClock.now - start
        #expect(waited < .milliseconds(600), "synced \(waited) after the nudge")
        await a.engine.stop()
    }
}
