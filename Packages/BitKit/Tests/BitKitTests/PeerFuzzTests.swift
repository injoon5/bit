import Foundation
import Testing
import Synchronization
@testable import BitKit

/// Peer sync and server sync running together (M9, the owner's requirement):
/// three stores, A and B near each other, C far; the in-memory server; the
/// real `PeerSession` between A and B. Each step is random (seeded): edits to
/// the same and to different paragraphs, properties, create, move, trash,
/// restore, delete for good, today's note made on two devices, a collection's
/// schema and views, an agent's write through the server, either channel
/// going down or up; messages are delivered late and interleaved across
/// channels. At the end everything is delivered everywhere, and:
///
/// 1. all three stores and the server's snapshot agree field by field;
/// 2. no typed text is lost (every token typed is in a body or a revision,
///    unless its page was deleted for good);
/// 3. no duplicate revisions, and every device has the same synced revisions;
/// 4. no outbox rows left and nothing resent forever (it settles);
/// 5. `syncedBody` equals the server's body;
/// 6. nothing deleted for good comes back (except a newer full create of a daily note, M2-15).
@Suite(.serialized) struct PeerFuzzTests {

    /// `BIT_FUZZ_SEEDS=7` (or `3-9`) runs only those.
    static let seeds: [UInt64] = {
        // 3339, 5107, 3696: found by the soak's 10,000-seed runs (a guessed merge base dropping a line; a value older than a delete sent again; dropping such rows instead lost text).
        guard let v = ProcessInfo.processInfo.environment["BIT_FUZZ_SEEDS"] else { return Array(1...40) + [3339, 5107, 3696] }
        let p = v.split(separator: "-").compactMap { UInt64($0) }
        return p.count == 2 ? Array(p[0]...p[1]) : p
    }()

    @Test(arguments: seeds) func convergence(seed: UInt64) async throws {
        Fuzz.watchdog.start()
        Fuzz.current.store(seed, ordering: .relaxed)
        var dirs: [URL] = []
        try await PageID.$testBytes.withValue(PageID.SeededBytes(seed: seed)) {
            var fuzz = try Fuzz(seed: seed, peers: ProcessInfo.processInfo.environment["BIT_FUZZ_NO_PEERS"] == nil)
            try await fuzz.run(steps: 70)
            if !fuzz.overBudget { try await fuzz.settle() }
            if !fuzz.overBudget { fuzz.check() }
            dirs = fuzz.stores.map { $0.url.deletingLastPathComponent() }
        }
        // The seed's stores are gone with it; so are their files (a long run would fill the disk).
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        if ProcessInfo.processInfo.environment["BIT_FUZZ_MEM"] != nil { print("MEM seed \(seed) \(physFootprint() >> 20) MB") }
    }
}

struct Fuzz {
    var rng: SeededRNG
    let seed: UInt64
    let clock = SimClock()
    let server = SimServer()
    var stores: [Store]
    var links: [SimServerLink]
    let peer: SimPeerLink
    /// Tokens typed, by page id (and the device that typed them).
    var typed: [(page: String, token: String)] = []
    /// Tokens typed before a page was deleted for good (gone on purpose).
    var exempt = Set<String>()
    var next = 0
    var trace: [String] = []
    let day = "2026-12-01"

    static let lastDump = Mutex("")

    /// The most a run may take (physical footprint), `BIT_FUZZ_MAX_MB` (default 1,500 MB). A seed
    /// over it fails with its number; a single call that runs away between checks ends the
    /// process (the watchdog), so a bad seed can never take the machine's memory.
    static let maxFootprint: UInt64 = (ProcessInfo.processInfo.environment["BIT_FUZZ_MAX_MB"].flatMap(UInt64.init) ?? 1_500) << 20
    static let current = Atomic<UInt64>(0)
    static let watchdog = Watchdog()

    final class Watchdog: Sendable {
        private let started = Mutex(false)
        func start() {
            guard started.withLock({ s in defer { s = true }; return !s }) else { return }
            let t = Thread {
                while true {
                    let f = physFootprint()
                    if f > Fuzz.maxFootprint + (256 << 20) {
                        print("FUZZ FOOTPRINT \(f >> 20) MB during seed \(Fuzz.current.load(ordering: .relaxed)): stopping")
                        fflush(stdout)
                        // BIT_FUZZ_STOP: hold the process (SIGSTOP) so its stacks can be sampled.
                        if ProcessInfo.processInfo.environment["BIT_FUZZ_STOP"] != nil { kill(getpid(), SIGSTOP) }
                        exit(70)
                    }
                    Thread.sleep(forTimeInterval: 0.05)
                }
            }
            t.start()
        }
    }

    /// Past `maxFootprint`: recorded as a failure of this seed, which stops there.
    var overBudget = false
    mutating func checkBudget(_ at: String) -> Bool {
        let f = physFootprint()
        guard f > Self.maxFootprint else { return false }
        overBudget = true
        Issue.record("seed \(seed): footprint \(f >> 20) MB at \(at)\n\(trace.suffix(20).joined(separator: "\n"))")
        return true
    }

    /// false: the peer link never comes up (server sync alone, for comparison).
    let peers: Bool

    init(seed: UInt64, peers: Bool = true) throws {
        self.seed = seed
        self.peers = peers
        rng = SeededRNG(seed: seed)
        let clock = self.clock, server = self.server
        let stores = try ["aaaa0001", "bbbb0002", "cccc0003"].map { try Store.sim($0, clock: clock) }
        self.stores = stores
        links = stores.map { SimServerLink(store: $0, server: server) }
        peer = SimPeerLink(stores[0], stores[1])
    }

    static func count(_ t: String, in body: String) -> Int {
        body.matches(of: try! Regex("\(t)(?![0-9])")).count
    }

    mutating func token() -> String { next += 1; return "t\(seed)x\(next)" }

    func alive(_ s: Store) -> [Page] { s.allPages() }

    mutating func run(steps: Int) async throws {
        for l in links { try await l.connect() }
        if peers { await peer.connect() }
        for _ in 0..<steps {
            clock.advance(rng.next() % 40 + 1)
            try await action()
            watch(trace.last ?? "")
            // Some deliveries, in random order across channels.
            for _ in 0..<(rng.next() % 6) { try await deliverOne() }
            if checkBudget("step \(trace.count)") { return }
            if let big = stores.flatMap({ $0.allPages() }).first(where: { $0.body.utf8.count > 20_000 }) {
                trace.append("body \(big.id.suffix(6)) grew to \(big.body.utf8.count) bytes")
                return
            }
        }
    }

    mutating func deliverOne() async throws {
        switch rng.next() % 5 {
        case 0: if let l = rng.pick(links) { try await l.send(); l.deliverUp(); watch("up \(l.store.deviceId)") }
        case 1, 2: if let l = rng.pick(links) { let m = l.inbox.first; try await l.deliverDown(); watch("down \(l.store.deviceId) \(Self.describe(m))") }
        case 3: await peer.push()
        default: try await peer.deliver(toB: rng.chance(0.5)); watch("peer")
        }
    }

    static func describe(_ m: ServerMessage?) -> String {
        switch m {
        case .ops(let ops, _)?: "ops " + ops.map { "\($0.seq ?? 0):\($0.entity == "page" ? "" : "rev ")\($0.id.suffix(6))[\($0.fields.keys.sorted().joined(separator: ","))]@\($0.device.prefix(4))" }.joined(separator: " ")
        case .ack(let a)?: "ack \(a.count)"
        default: "-"
        }
    }

    /// `BIT_FUZZ_WATCH=<token>`: where the token is after each step.
    func watch(_ what: String) {
        if let w = ProcessInfo.processInfo.environment["BIT_FUZZ_DUMP"] {
            // Each store's body, clocks and outbox rows for one page, when they change.
            func short(_ s: String?) -> String { (s ?? "nil").replacingOccurrences(of: "\n", with: "⏎") }
            var out = ""
            for (n, st) in zip(["A", "B", "C", "D"], stores) {
                let p = st.allPages().first { $0.id.hasSuffix(w) }
                out += "  \(n) body@\(p?.clocks["body"] ?? "-") synced@\(p?.syncedClock ?? "-"): \(short(p?.body))\n"
                for r in st.pendingOps(includeInFlight: true) where r.entityId.hasSuffix(w) {
                    let base = r.fields[Page.bodyBaseField].map { "\($0)" } ?? "-"
                    let body = r.fields["body"].map { if case .string(let b) = $0 { short(b) } else { "?" } } ?? "-"
                    out += "    out \(r.hlc) \(r.sentAt == nil ? "u" : "f") [\(r.fields.keys.sorted().joined(separator: ","))] base=\(base) body=\(body)\n"
                }
            }
            let e = server.entities.first { $0.key.hasSuffix(w) }?.value
            if case .string(let b)? = e?.fields["body"] { out += "  S body@\(e?.clocks["body"] ?? "-"): \(short(b))\n" }
            if out != Fuzz.lastDump.withLock({ $0 }) {
                Fuzz.lastDump.withLock { $0 = out }
                print("DUMP \(what)\n\(out)", terminator: "")
            }
        }
        if let h = ProcessInfo.processInfo.environment["BIT_FUZZ_WATCHHLC"] {
            for (n, st) in zip(["A", "B", "C", "D"], stores) {
                let have = ((try? st.pool.read { db in try String.fetchAll(db, sql: "SELECT hlc FROM body_history WHERE hlc = ?", arguments: [h]) }) ?? []).count
                let out = st.pendingOps(includeInFlight: true).filter { $0.hlc == h }.map { "\($0.entityId.suffix(6)) sent=\($0.sentAt != nil)" }
                if have > 0 || !out.isEmpty { print("WATCHH \(what) | \(n) history=\(have) outbox=\(out)") }
            }
        }
        if let w = ProcessInfo.processInfo.environment["BIT_FUZZ_WATCHPAGE"] {
            func st(_ s: Store) -> String {
                let p = s.allPages().first { $0.id.hasSuffix(w) }
                return (p.map { $0.trashedAt == nil ? "P" : "T" } ?? "-") + (s.tombstones().contains { $0.hasSuffix(w) } ? "x" : "")
                    + "\(s.pendingOps(includeInFlight: true).filter { $0.entityId.hasSuffix(w) }.map { $0.fields["deleted"] != nil ? "D" : ($0.fields["kind"] != nil ? "C" : "o") }.joined())"
            }
            let e = server.entities.first { $0.key.hasSuffix(w) }?.value
            print("WATCHP \(what) | A \(st(stores[0])) B \(st(stores[1])) C \(st(stores[2])) S \(e.map { $0.deleted ? "x" : "P" } ?? "-")")
        }
        guard let t = ProcessInfo.processInfo.environment["BIT_FUZZ_WATCH"] else { return }
        func has(_ s: Store) -> String {
            let pages = s.allPages().filter { $0.body.contains(t) }.map { "\($0.id.suffix(6))\($0.body.components(separatedBy: t).count - 1)\($0.syncedBody?.contains(t) == true ? "s" : "")" }
            let revs = s.syncedRevisions().values.filter { $0.body.contains(t) }.count
            let out = s.pendingOps(includeInFlight: true).filter { $0.fields["body"].map { "\($0)".contains(t) } ?? false }.map { $0.sentAt == nil ? "u" : "f" }
            return "\(pages)r\(revs)o\(out.joined())"
        }
        let srv = server.entities.filter { if case .string(let b)? = $0.value.fields["body"] { b.contains(t) } else { false } }.map { String($0.key.suffix(6)) }
        print("WATCH \(what) | A \(has(stores[0])) B \(has(stores[1])) C \(has(stores[2])) S \(srv)")
    }

    mutating func action() async throws {
        let si = Int(rng.next() % 3)
        let s = stores[si]
        let pages = alive(s)
        let r = rng.next() % 112
        do {
            switch r {
            case 100..<102:
                // Revert To (M1-9): the body goes back to a kept version. What this device had
                // and the version lacks is deleted on purpose (it stays in a local version).
                guard let p = rng.pick(pages), let rev = rng.pick(s.revisions(p.id)) else { return }
                let gone = Set(p.body.matches(of: /t[0-9]+x[0-9]+/).map { String($0.output) }).subtracting(rev.body.matches(of: /t[0-9]+x[0-9]+/).map { String($0.output) })
                exempt.formUnion(gone)
                try await s.restoreRevision(p.id, revision: rev.id)
                trace.append("\(si) revert \(p.id.suffix(6))")
            case 102..<104:
                agentWrite(stale: true)
            case 104..<106:
                // Typing into a page that is in the Trash (it can be open in a window).
                guard let p = rng.pick(pages.filter { $0.trashedAt != nil }) else { return }
                let t = token()
                _ = try await s.updateBody(p.id, body: p.body + "\nin the trash \(t)")
                typed.append((p.id, t))
                trace.append("\(si) edit trashed \(p.id.suffix(6)) \(t)")
            case 106..<109:
                // A collection's rows: added, and the same row's cell set on two devices.
                guard let c = pages.first(where: { $0.kind == .collection && $0.trashedAt == nil }) else { return }
                let rows = pages.filter { $0.parentId == c.id && $0.kind == .note }
                if rows.isEmpty || rng.chance(0.3) {
                    let t = token()
                    let row = try await s.addRow(to: c.id, title: "Row \(t)")
                    typed.append((row.id, t))
                    trace.append("\(si) row \(row.id.suffix(6))")
                } else if let row = rng.pick(rows) {
                    let key = "k\(rng.next() % 3)"
                    for other in [s, rng.pick(stores.filter { $0 !== s }) ?? s] where other.page(row.id) != nil {
                        try await other.setProp(row.id, key: key, .text("v\(rng.next() % 9)"))
                    }
                    trace.append("\(si) cell \(row.id.suffix(6))")
                }
            case 109:
                // A device signs in fresh: an empty store, the server's snapshot, then everything.
                guard stores.count == 3 else { return }
                let d = try Store.sim("dddd0004", clock: clock)
                stores.append(d)
                let l = SimServerLink(store: d, server: server)
                links.append(l)
                try await l.connect()
                trace.append("3 signs in")
            case 110..<112:
                // C runs an older build for a while: its body ops carry no base and no lineage.
                links[2].legacy.toggle()
                trace.append("2 legacy \(links[2].legacy)")
            case 0..<10:
                let parent = rng.chance(0.3) ? rng.pick(pages.filter { $0.kind == .note })?.id : nil
                let t = token()
                let p = try await s.createPage(body: "# Page \(t)\nfirst line", parentId: parent)
                typed.append((p.id, t))
                trace.append("\(si) create \(p.id.suffix(6))")
            case 10..<40:
                guard let p = rng.pick(pages) else { return }
                var lines = p.body.components(separatedBy: "\n")
                let t = token()
                switch rng.next() % 3 {
                case 0: lines.append("line \(t)")                                  // a new paragraph at the end
                case 1: let i = Int(rng.next() % UInt64(lines.count)); lines[i] += " \(t)"   // the same paragraph
                default: lines.insert("mid \(t)", at: Int(rng.next() % UInt64(lines.count + 1)))
                }
                _ = try await s.updateBody(p.id, body: lines.joined(separator: "\n"))
                typed.append((p.id, t))
                trace.append("\(si) edit \(p.id.suffix(6)) \(t)")
            case 40..<48:
                guard let p = rng.pick(pages) else { return }
                try await s.setProp(p.id, key: rng.pick(["Status", "Due", "Tags"])!, rng.chance(0.2) ? nil : .text("v\(rng.next() % 9)"))
                trace.append("\(si) prop \(p.id.suffix(6))")
            case 48..<53:
                guard let p = rng.pick(pages) else { return }
                try await s.setIcon(p.id, symbol: rng.pick(["star", "leaf", "book"]), color: nil)
            case 53..<60:
                guard let p = rng.pick(pages) else { return }
                let parent = rng.chance(0.4) ? nil : rng.pick(pages.filter { $0.id != p.id && $0.kind == .note })?.id
                try await s.move(p.id, toParent: parent, index: Int(rng.next() % 3))
                trace.append("\(si) move \(p.id.suffix(6))")
            case 60..<66:
                guard let p = rng.pick(pages.filter { $0.trashedAt == nil }) else { return }
                try await s.trash(p.id)
                trace.append("\(si) trash \(p.id.suffix(6))")
            case 66..<70:
                guard let p = rng.pick(pages.filter { $0.trashedAt != nil }) else { return }
                try await s.restore(p.id)
                trace.append("\(si) restore \(p.id.suffix(6))")
            case 70..<73:
                guard let p = rng.pick(pages.filter { $0.trashedAt != nil }) else { return }
                let subtree = Set(s.allPages().filter { $0.id == p.id || $0.parentId == p.id }.map(\.id))
                for (page, t) in typed where subtree.contains(page) { exempt.insert(t) }
                // And what is in those pages now (a page recovered from another's delete carries text typed elsewhere).
                for p in s.allPages() where subtree.contains(p.id) { exempt.formUnion(p.body.matches(of: /t[0-9]+x[0-9]+/).map { String($0.output) }) }
                try await s.deleteForever(p.id)
                trace.append("\(si) delete \(p.id.suffix(6))")
            case 73..<80:
                // Today's note, made (or opened) on any device, and written to.
                let d = try await s.dailyPage(day)
                let t = token()
                _ = try await s.updateBody(d.id, body: d.body + "\n- capture \(t)")
                typed.append((d.id, t))
                trace.append("\(si) daily \(t)")
            case 80..<85:
                if let c = pages.first(where: { $0.kind == .collection }) {
                    if rng.chance(0.5) {
                        var schema = c.schema ?? []
                        schema.append(PropDef(key: "k\(rng.next() % 5)", name: "Col \(rng.next() % 5)", type: .text))
                        try await s.setSchema(c.id, schema)
                    } else {
                        var views = c.views ?? CollectionView.defaults
                        if views.count > 1 { views.swapAt(0, views.count - 1) } else { views += CollectionView.defaults }
                        try await s.setViews(c.id, views)
                    }
                    trace.append("\(si) collection \(c.id.suffix(6))")
                } else {
                    _ = try await s.createCollection(title: "Shelf")
                    trace.append("\(si) new collection")
                }
            case 85..<89:
                agentWrite()
            case 89..<93:
                let l = links[si]
                if l.online { l.disconnect(); trace.append("\(si) server off") } else { try await l.connect(); trace.append("\(si) server on") }
            case 93..<97:
                if peer.up { await peer.cut(); trace.append("peer off") } else if peers { await peer.connect(); trace.append("peer on") }
            default:
                for _ in 0..<10 { try await deliverOne() }
            }
        } catch StoreError.invalidMove {
        } catch StoreError.notFound {
        }
    }

    /// The agent API writing through the server (M8-4): a body change with a
    /// revision of the body before, its clock past every clock of the page (M8-19).
    /// `stale`: the agent read the page earlier (`baseUpdated`); the Worker merges its body from
    /// that version with the server's, the server's winning a conflict, the agent's losing text
    /// kept as a revision (M8-2).
    mutating func agentWrite(stale: Bool = false) {
        let alive = server.entities.filter { !$0.value.deleted && $0.value.entity == "page" && $0.value.fields["body"] != nil }
        guard let (id, e) = alive.sorted(by: { $0.key < $1.key }).randomElement(using: &rng),
              case .string(let body)? = e.fields["body"] else { return }
        let t = token()
        if stale {
            let older = server.log.filter { $0.id == id && $0.fields["body"] != nil && $0.fields["deleted"] == nil }.compactMap { op -> String? in
                if case .string(let b)? = op.fields["body"] { b } else { nil } }
            guard let base = rng.pick(Array(older.suffix(6))) else { return }
            let mine = base + "\nagent \(t)"
            let m = ParagraphMerge.merge(base: base, local: body, remote: mine, winner: .local)
            let latest = e.clocks.values.compactMap(HLC.init).max()?.wallMs ?? 0
            let hlc = HLC(wallMs: max(clock.now, latest + 1), counter: 0, node: "agent-fuzz")
            var ops: [SyncOp] = []
            if m.conflicts > 0 {
                ops.append(SyncOp(opId: "op-c-\(t)", entity: "revision", id: "rev-c-\(t)", fields: ["pageId": .string(id), "body": .string(mine),
                    "at": .number(Double(clock.now)), "reason": .string("conflict"), "device": .string("agent-fuzz")], hlc: hlc, device: "agent-fuzz"))
            }
            ops.append(SyncOp(opId: "op-r-\(t)", entity: "revision", id: "rev-\(t)", fields: ["pageId": .string(id), "body": .string(body),
                "at": .number(Double(clock.now)), "reason": .string("agent"), "device": .string("agent-fuzz")], hlc: hlc, device: "agent-fuzz"))
            ops.append(SyncOp(opId: "op-\(t)", entity: "page", id: id, fields: ["body": .string(m.text), "bodyBase": e.clocks["body"].map(JSONValue.string) ?? .null,
                                                                         BodyLineage.field: BodyLineage.encode(Self.serverLineage(e))], hlc: hlc, device: "agent-fuzz"))
            server.inject(ops)
            typed.append((id, t))
            trace.append("agent stale \(id.suffix(6)) \(t)")
            return
        }
        let latest = e.clocks.values.compactMap(HLC.init).max()?.wallMs ?? 0
        let hlc = HLC(wallMs: max(clock.now, latest + 1), counter: 0, node: "agent-fuzz")
        let rev = "rev-\(t)"
        server.inject([
            SyncOp(opId: "op-\(rev)", entity: "revision", id: rev,
                   fields: ["pageId": .string(id), "body": .string(body), "at": .number(Double(clock.now)), "reason": .string("agent"), "device": .string("agent-fuzz")],
                   hlc: hlc, device: "agent-fuzz"),
            SyncOp(opId: "op-\(t)", entity: "page", id: id, fields: ["body": .string(body + "\nagent \(t)"), "bodyBase": e.clocks["body"].map(JSONValue.string) ?? .null,
                                                                      BodyLineage.field: BodyLineage.encode(Self.serverLineage(e))],
                   hlc: hlc, device: "agent-fuzz"),
        ])
        typed.append((id, t))
        trace.append("agent \(id.suffix(6)) \(t)")
    }

    /// The full lineage of the server's body (what the Worker gives an agent's write, M9-c):
    /// its stored lineage when it came with that body, and the body itself.
    static func serverLineage(_ e: SimServer.Entity) -> BodyLineage.VV {
        let vv = e.clocks[BodyLineage.field] == e.clocks["body"] ? BodyLineage.decode(e.fields[BodyLineage.field]) : nil
        return BodyLineage.full(vv, e.clocks["body"])
    }

    /// Everything online until nothing moves (a bound catches anything resent forever).
    mutating func settle() async throws {
        for l in links { try await l.connect() }
        if peers { await peer.connect() }
        for round in 0..<2000 {
            if checkBudget("settle round \(round)") { return }
            for l in links { try await l.send() }
            await peer.push()
            let busy = links.contains { $0.busy } || peer.busy
            if !busy { trace.append("settled in \(round) rounds"); return }
            if let big = stores.flatMap({ $0.allPages() }).first(where: { $0.body.utf8.count > 20_000 }) {
                Issue.record("seed \(seed): a body keeps growing (\(big.id.suffix(6)), \(big.body.utf8.count) bytes) at round \(round)\n\(trace.suffix(40).joined(separator: "\n"))")
                return
            }
            if round >= 1995 {
                for l in links { print("STUCK up \(l.store.deviceId): \(l.store.pendingOps(includeInFlight: true).map { "\($0.entityId.suffix(6))[\($0.fields.keys.sorted().joined(separator: ","))]" })") }
                for l in links { print("STUCK down \(l.store.deviceId): \(Self.describe(l.inbox.first))") }
                print("STUCK peer a->b \(peer.aToB.sentOps.last.map { $0.map { "\($0.id.suffix(6))[\($0.fields.keys.sorted().joined(separator: ","))]@\($0.hlc)" } } ?? [])")
                print("STUCK peer b->a \(peer.bToA.sentOps.last.map { $0.map { "\($0.id.suffix(6))[\($0.fields.keys.sorted().joined(separator: ","))]@\($0.hlc)" } } ?? [])")
            }
            for l in links { l.deliverUp(); watch("settle up \(l.store.deviceId)") }
            for l in links { let m = l.inbox.first; try await l.deliverDown(); watch("settle down \(l.store.deviceId) \(Self.describe(m))") }
            try await peer.deliver(toB: true); watch("settle peer")
            try await peer.deliver(toB: false); watch("settle peer")
        }
        Issue.record("seed \(seed): never settled (something is resent forever)")
    }

    func check() {
        if let w = ProcessInfo.processInfo.environment["BIT_FUZZ_WATCHPAGE"] {
            for op in server.log where op.id.hasSuffix(w) {
                print("LOG \(op.seq ?? 0) \(op.hlc) \(op.device) \(op.fields.keys.sorted().joined(separator: ",")) sortKey=\(String(describing: op.fields["sortKey"]))")
            }
        }
        let snap = server.entities
        func ctx() -> String { "seed \(seed)\n" + trace.suffix(40).joined(separator: "\n") }

        // 4. No outbox rows left.
        for s in stores { #expect(s.outboxCount == 0, "\(s.deviceId) outbox \(s.outboxCount); \(ctx())") }
        // Nothing the fuzz makes is an op a device can't apply.
        for s in stores { #expect(s.parkedCount == 0, "\(s.deviceId) parked \(s.parkedCount) ops; \(ctx())") }

        // 1. Field by field, every store and the server.
        let livePages = snap.filter { $0.value.entity == "page" && !$0.value.deleted }
        func normalized(_ f: [String: JSONValue]) -> [String: JSONValue] {
            f.filter { !($0.key.hasPrefix(Page.propsPrefix) && $0.value == .null) && $0.key != Page.bodyBaseField && $0.key != BodyLineage.field }
        }
        for s in stores {
            let pages = Dictionary(uniqueKeysWithValues: s.allPages().map { ($0.id, $0) })
            #expect(Set(pages.keys) == Set(livePages.keys), "\(s.deviceId) pages differ from the server: \(Set(pages.keys).symmetricDifference(livePages.keys)); \(ctx())")
            for (id, e) in livePages {
                guard let p = pages[id] else { continue }
                let mine = normalized(p.syncFields()), theirs = normalized(e.fields)
                for key in Set(mine.keys).union(theirs.keys) where mine[key] != theirs[key] && theirs[key] != nil {
                    Issue.record("\(s.deviceId) \(id.suffix(6)).\(key): \(String(describing: mine[key])) vs server \(String(describing: theirs[key])); \(ctx())")
                }
                // 5. syncedBody is the server's body.
                if case .string(let body)? = e.fields["body"] {
                    #expect(p.syncedBody == body, "\(s.deviceId) \(id.suffix(6)) syncedBody; \(ctx())")
                }
            }
        }

        // 3. Revisions: the same synced set everywhere and on the server, no duplicate text per page.
        let serverRevs = Set(snap.filter { $0.value.entity == "revision" && !$0.value.deleted }.keys)
        // (Synced revisions of a page deleted for good stay, hidden, everywhere: the same set.)
        for s in stores {
            let revs = s.syncedRevisions()
            #expect(Set(revs.keys) == serverRevs, "\(s.deviceId) revisions differ: \(Set(revs.keys).symmetricDifference(serverRevs)); \(ctx())")
            var seen = Set<String>()
            for r in revs.values where r.reason == "sync" {
                #expect(seen.insert(r.page + "\n" + r.body).inserted, "\(s.deviceId) duplicate revision on \(r.page.suffix(6)); \(ctx())")
            }
        }

        // 2. No typed text lost.
        let deleted = Set(snap.filter { $0.value.deleted }.keys)
        for s in stores {
            let texts = s.allPages().map(\.body) + s.syncedRevisions().values.map(\.body) + s.allPages().flatMap { s.revisionBodies($0.id) }
            let all = texts.joined(separator: "\n")
            for (page, t) in typed where !deleted.contains(page) && !exempt.contains(t) {
                // Token boundaries: t1x2 must not match t1x23.
                let found = all.range(of: "\(t)(?![0-9])", options: .regularExpression) != nil
                #expect(found, "\(s.deviceId) lost \(t) of \(page.suffix(6)); \(ctx())")
            }
        }

        // 2b. Nothing typed once shows twice in a body (a merge duplicating text).
        for s in stores.prefix(1) {
            for p in s.allPages() {
                let tokens = p.body.matches(of: /t[0-9]+x[0-9]+/).map { String($0.output) }
            // Item 3 (M9-c): how often one token sits in two lines (two edits of one paragraph side by side).
            let sideBySide = Dictionary(grouping: tokens, by: { $0 }).filter { $0.value.count > 1 }.count
            if sideBySide > 0 { print("SIDEBYSIDE seed \(seed) page \(p.id.suffix(6)) \(sideBySide)") }
                let twice = Dictionary(grouping: tokens, by: { $0 }).filter { $0.value.count > 1 }.keys
                    // Two different edits of one paragraph kept side by side (no base had the
                    // paragraph, so it couldn't be a conflict): reported, not a failure; nothing is lost.
                    .filter { t in
                        let lines = p.body.components(separatedBy: "\n").filter { $0.contains(t) }
                        // The same line once as the title heading and once not, kept side by side; typing above it
                        // later makes the plain one the title too (`# `): side by side, not a duplicating merge.
                        let headed = Set(lines.filter { $0.hasPrefix("# ") }.map { $0.dropFirst(2) })
                        if lines.contains(where: { !$0.hasPrefix("# ") && headed.contains(Substring($0)) }) { return false }
                        return Set(lines).count < Fuzz.count(t, in: p.body)
                    }
                #expect(twice.isEmpty, "\(s.deviceId) \(p.id.suffix(6)) duplicated \(twice.sorted()): \(p.body.components(separatedBy: "\n").filter { l in twice.contains { l.contains($0) } }); \(ctx())")
            }
        }

        // 6. Nothing deleted for good is back (a daily note may be, through a newer full create: then the server has it too).
        for s in stores {
            for id in s.tombstones() where s.page(id) != nil {
                Issue.record("\(s.deviceId) has a tombstone and the page \(id.suffix(6)); \(ctx())")
            }
            for id in deleted { #expect(s.page(id) == nil, "\(s.deviceId) resurrected \(id.suffix(6)); \(ctx())") }
        }
    }
}
