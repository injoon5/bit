import Foundation

/// A WebSocket connection to the Vault Durable Object (`/api/sync?since=`).
/// M0 transport only: no reconnect policy or auth yet (M2).
public actor SyncSocket {

    public nonisolated let messages: AsyncStream<ServerMessage>
    private let continuation: AsyncStream<ServerMessage>.Continuation
    private let task: URLSessionWebSocketTask
    private var pingTask: Task<Void, Never>?

    /// - Parameter base: e.g. `ws://127.0.0.1:8787`
    public init(base: URL, since: Int, session: URLSession = .shared) {
        var components = URLComponents(url: base.appendingPathComponent("api/sync"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "since", value: String(since))]
        task = session.webSocketTask(with: components.url!)
        (messages, continuation) = AsyncStream.makeStream(of: ServerMessage.self)
    }

    public func connect() {
        task.resume()
        receive()
        // "ping" is answered by the Durable Object's auto-response, so it never wakes it.
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                try? await self?.sendRaw("ping")
            }
        }
    }

    public func push(_ ops: [SyncOp]) async throws {
        struct Push: Encodable { let type = "push"; let ops: [SyncOp] }
        let data = try JSONEncoder().encode(Push(ops: ops))
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    public func close() {
        pingTask?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        continuation.finish()
    }

    private func sendRaw(_ text: String) async throws {
        try await task.send(.string(text))
    }

    private func receive() {
        task.receive { [weak self] result in
            guard let self else { return }
            Task { await self.handle(result) }
        }
    }

    private func handle(_ result: Result<URLSessionWebSocketTask.Message, any Error>) {
        switch result {
        case .success(let message):
            let data: Data
            switch message {
            case .string(let s): data = Data(s.utf8)
            case .data(let d): data = d
            @unknown default: data = Data()
            }
            if data != Data("pong".utf8), let decoded = try? JSONDecoder().decode(ServerMessage.self, from: data) {
                continuation.yield(decoded)
            }
            receive()
        case .failure:
            continuation.finish()
        }
    }
}
