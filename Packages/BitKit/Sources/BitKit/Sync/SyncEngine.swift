import Foundation

/// Keeps one store in sync with the Vault. There is no UI for
/// any of this: no spinners, no "last synced". It just runs.
///
/// - **Bootstrap:** a store that has never synced (`lastSeq == 0`), or one the
///   server compacted past (`reset`), loads the snapshot first.
/// - **Receive:** the WebSocket sends the backlog after `lastSeq`, then live
///   ops. `SyncState` only advances `lastSeq` over a contiguous run; a gap
///   reconnects with `?since=lastSeq`. The store applies ops and `lastSeq` in
///   one transaction, then the engine tells the server how far it got
///   (for log compaction).
/// - **Send:** about a second after local writes settle, unsent outbox rows go
///   out in seq order (marked in flight); acks delete them. On every
///   (re)connect, in-flight rows are sent again: the server dedupes by opId.
/// - **Transport:** reconnects with exponential backoff (1 s … 60 s, jittered).
///   After a drop it asks whether the device token is still valid; if not,
///   it stops and calls `onUnauthorized` (signed out, e.g. revoked elsewhere).
public actor SyncEngine {

    private let store: Store
    private let transport: any SyncTransport
    private var state = SyncState()
    private var runTask: Task<Void, Never>?
    private var watchTask: Task<Void, Never>?
    private var sendTask: Task<Void, Never>?
    private var connection: (any SyncConnection)?
    private var resendInFlight = true
    private var awaiting: [String: ContinuousClock.Instant] = [:]
    private var caughtUp = false
    /// What the server accepts beyond the base protocol, asked before every connect; without
    /// an answer the engine doesn't connect (it tries again later), so a
    /// transient failure never strips fields from what it sends.
    private var serverFeatures: Set<String> = []
    private var uploadingBlobs = false
    private var lastAckedToServer = 0
    private var onUnauthorized: (@Sendable () -> Void)?
    /// How long local writes settle before they are sent.
    let sendDelay: Duration

    /// Seconds before the first retry (doubles up to 60× this).
    let initialBackoff: Double

    public init(store: Store, transport: any SyncTransport, sendDelay: Duration = .milliseconds(800), initialBackoff: Double = 1) {
        self.store = store
        self.transport = transport
        self.sendDelay = sendDelay
        self.initialBackoff = initialBackoff
    }

    public func setOnUnauthorized(_ handler: @escaping @Sendable () -> Void) {
        onUnauthorized = handler
    }

    /// Optional trace for testing (`-BitSyncLog YES`); never shown in the UI.
    private var log: (@Sendable (String) -> Void)?
    public func setLog(_ handler: @escaping @Sendable (String) -> Void) { log = handler }

    /// Starts syncing (idempotent). Call when the app comes to the foreground.
    public func start() {
        guard runTask == nil else { return }
        generation += 1
        let gen = generation
        runTask = Task { await self.run(gen) }
        watchTask = Task { [store] in
            for await _ in store.localChanges {
                guard !Task.isCancelled else { return }
                await self.scheduleSend()
            }
        }
    }

    /// Stops and closes the socket (background, sign-out). Unsent ops stay in the outbox.
    public func stop() async {
        generation += 1
        napTask?.cancel()
        runTask?.cancel()
        watchTask?.cancel()
        sendTask?.cancel()
        runTask = nil
        watchTask = nil
        sendTask = nil
        await connection?.close()
        connection = nil
        caughtUp = false
    }

    /// Connects, sends everything, applies the backlog, and returns once the
    /// outbox is empty and the backlog is in (or after `timeout`). For a
    /// launch catch-up or background app refresh. Returns whether it got there.
    @discardableResult
    public func syncOnce(timeout: Duration = .seconds(20)) async -> Bool {
        let wasRunning = runTask != nil
        start()
        let ok = await waitUntilIdle(timeout: timeout)
        if !wasRunning { await stop() }
        return ok
    }

    /// True once connected, caught up with the backlog, and nothing is waiting to be sent or acked.
    public func waitUntilIdle(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if connection != nil, caughtUp, awaiting.isEmpty, store.unheldOutboxCount == 0 { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    // MARK: - Connection loop

    /// Each `start()` gets a new generation; a loop from an older one (stopped
    /// while it was awaiting) must never touch the current connection.
    private var generation = 0
    private var napTask: Task<Void, any Error>?
    /// The next retry's delay, in `initialBackoff`s (doubles up to 60).
    private var backoff = 1.0

    /// Skip the backoff wait and reconnect now (network back, wake, a nearby device that reaches
    /// the server). No-op while connected. The backoff starts over: before, it kept its
    /// doubled delay, so one failed early try left the next a minute away.
    public func reconnectNow() {
        backoff = 1
        napTask?.cancel()
    }

    private func run(_ gen: Int) async {
        backoff = 1
        func current() -> Bool { gen == generation && !Task.isCancelled }
        while current() {
            var conn: (any SyncConnection)?
            do {
                if store.lastSeq == 0 {
                    let snap = try await transport.snapshot()
                    guard current() else { return }
                    if !snap.entities.isEmpty || !snap.unreadable.isEmpty || snap.seq > 0 {
                        try await store.applySnapshot(snap.entities, seq: snap.seq, unreadable: snap.unreadable)
                    }
                }
                guard current() else { return }
                state = SyncState(lastSeq: store.lastSeq)
                caughtUp = false
                awaiting = [:]
                resendInFlight = true
                serverFeatures = try await transport.features()
                let c = try await transport.connect(since: state.lastSeq)
                conn = c
                guard current() else { await c.close(); return }
                connection = c
                log?("connected since=\(state.lastSeq)")
                events: for await event in c.messages {
                    guard current() else { break events }
                    switch event {
                    case .unauthorized:
                        throw SyncError.unauthorized
                    case .message(let message):
                        backoff = 1
                        if try await handle(message) == .reconnect { break events }
                    }
                }
                await c.close()
                guard current() else { return }
                connection = nil
                caughtUp = false
                try await transport.checkToken()
            } catch SyncError.unauthorized {
                await conn?.close()
                guard current() else { return }
                await stop()
                onUnauthorized?()
                return
            } catch {
                await conn?.close()
                guard current() else { return }
                connection = nil
                caughtUp = false
            }
            let delay = backoff * initialBackoff * Double.random(in: 0.8...1.2)
            log?("disconnected; retry in \(String(format: "%.1f", delay)) s")
            backoff = min(backoff * 2, 60)
            let nap = Task { try await Task.sleep(for: .seconds(delay)) }
            napTask = nap
            _ = try? await nap.value
            napTask = nil
        }
    }

    private enum Next { case `continue`, reconnect }

    private func handle(_ message: ServerMessage) async throws -> Next {
        switch message {
        case .ops(let ops, let head):
            let fresh = state.apply(message)
            if !fresh.isEmpty || store.lastSeq != state.lastSeq {
                let r = try await store.applyRemote(fresh, lastSeq: state.lastSeq)
                if !fresh.isEmpty {
                    log?("received \(fresh.count) ops lastSeq=\(state.lastSeq) merged=\(r.merged.count) conflicts=\(r.conflicts) recovered=\(r.recovered.count) rehomed=\(r.rehomed.count) parked=\(r.parked)")
                }
            }
            if state.hasGap { return .reconnect }   // a missed broadcast: ask again with ?since=
            if state.lastSeq >= head, !caughtUp {
                caughtUp = true
                // Connected and caught up: send what's waiting (in-flight rows again).
                await send()
            }
            await ackToServer()
        case .ack(let acks):
            let now = ContinuousClock.now
            var roundTripMs = 0.0
            for a in acks {
                if let sent = awaiting.removeValue(forKey: a.opId) { roundTripMs = (now - sent) / .milliseconds(1) }
            }
            log?("acked \(acks.count) ops, last round trip \(String(format: "%.1f", roundTripMs)) ms")
            try await store.acknowledge(acks)
            _ = state.apply(message)
            try await store.setLastSeq(state.lastSeq)
            if store.pendingOps(includeInFlight: false, limit: 1).isEmpty == false { await send() }
            await ackToServer()
        case .reset:
            // The server compacted its log past our lastSeq: bootstrap from the snapshot.
            try await store.setLastSeq(0)
            return .reconnect
        case .error:
            break
        }
        return .continue
    }

    private func ackToServer() async {
        guard let connection, state.lastSeq > lastAckedToServer else { return }
        lastAckedToServer = state.lastSeq
        try? await connection.ack(seq: state.lastSeq)
    }

    // MARK: - Sending

    private func scheduleSend() {
        guard sendTask == nil else { return }
        sendTask = Task {
            try? await Task.sleep(for: sendDelay)
            self.sendTask = nil
            await self.send()
        }
    }

    /// Uploads attachments the server doesn't have yet, oldest first. One the server refuses
    /// for good (too large, a hash mismatch) is marked and skipped, so it never holds back the
    /// ones after it; any other failure (offline, a 5xx) stops the pass until the next send.
    func uploadBlobs() async {
        guard serverFeatures.contains("blobs"), !uploadingBlobs else { return }
        uploadingBlobs = true
        defer { uploadingBlobs = false }
        for info in store.pendingBlobUploads() {
            guard let data = try? Data(contentsOf: store.blobFile(info.sha)) else { continue }
            do {
                try await transport.putBlob(info.sha, data: data, mime: info.mime)
                try await store.markBlobUploaded(info.sha)
                log?("uploaded blob \(info.sha.prefix(8)) (\(data.count) bytes)")
            } catch let error as SyncError where error.isRefusal {
                log?("blob \(info.sha.prefix(8)) refused: \(error)")
                try? await store.markBlobRefused(info.sha)
            } catch {
                log?("blob upload failed: \(error)")
                return
            }
        }
    }

    /// Downloads an attachment this device doesn't have (an image another device added).
    public func fetchBlob(_ sha: String) async -> Bool {
        if store.localBlob(sha) != nil { return true }
        guard let (data, mime) = try? await transport.getBlob(sha) else { return false }
        try? await store.saveDownloadedBlob(sha, data: data, mime: mime)
        return store.localBlob(sha) != nil
    }

    /// Pushes outbox rows not already waiting for an ack, in chunks that stay
    /// under the WebSocket message limit (1 MiB on Cloudflare).
    private func send() async {
        defer { Task { await uploadBlobs() } }
        guard let connection, caughtUp else { return }
        // Pages and values the server would reject wait in the outbox until it lists their feature.
        let heldPages = store.pageIds(ofKinds: SyncFeatures.heldKinds(supported: serverFeatures))
        var held = Set<String>()
        defer { store.setHeldCount(held.count) }
        while true {
            let rows = store.pendingOps(includeInFlight: resendInFlight, limit: 200 + held.count)
                .filter { awaiting[$0.opId] == nil && !held.contains($0.opId) }
            resendInFlight = false
            guard !rows.isEmpty else { return }
            var chunk: [SyncOp] = []
            var bytes = 0
            var unsupported: [String] = []
            var heldNow = 0
            for var row in rows {
                if row.sentAt == nil {
                    let keys = SyncFeatures.heldFields(row.op, heldPages: heldPages, supported: serverFeatures)
                    if keys.count == row.fields.count {
                        held.insert(row.opId)
                        heldNow += 1
                        continue
                    }
                    // Some fields wait (a page-link value next to a body edit): they move to a row of their own.
                    if !keys.isEmpty {
                        guard let rest = try? await store.holdBack(row.opId, keys: keys) else { held.insert(row.opId); heldNow += 1; continue }
                        row = rest
                    }
                }
                // Fields and entities the server doesn't know yet stay home (SyncFeatures).
                guard let op = SyncFeatures.filter(row.op, supported: serverFeatures) else { unsupported.append(row.opId); continue }
                let size = (try? JSONEncoder().encode(op).count) ?? 0
                if !chunk.isEmpty && bytes + size > 700_000 { break }
                chunk.append(op)
                bytes += size
            }
            if !unsupported.isEmpty {
                try? await store.acknowledge(unsupported.map { SyncAck(opId: $0, seq: nil, error: "unsupported by the server") })
            }
            if chunk.isEmpty { if !unsupported.isEmpty || heldNow > 0 { continue } else { return } }
            do {
                try await store.markSent(chunk.map(\.opId))
                let now = ContinuousClock.now
                for op in chunk { awaiting[op.opId] = now }
                try await connection.push(chunk)
                log?("pushed \(chunk.count) ops")
            } catch {
                // The socket is going away; these rows stay in flight and go again on reconnect.
                return
            }
            if chunk.count + unsupported.count + heldNow == rows.count { return }
        }
    }
}
