import Foundation

/// A WebSocket to the Vault (`/api/sync?since=`), with the device token in the
/// upgrade request.
actor SyncSocket: SyncConnection {

    public nonisolated let messages: AsyncStream<ConnectionEvent>
    private let continuation: AsyncStream<ConnectionEvent>.Continuation
    private let task: URLSessionWebSocketTask
    private var pingTask: Task<Void, Never>?

    public init(request: URLRequest, session: URLSession = .shared) {
        task = session.webSocketTask(with: request)
        task.maximumMessageSize = 8 * 1024 * 1024
        (messages, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
    }

    public func connect() {
        task.resume()
        receive()
        // "ping" is answered by the Durable Object's auto-response, so it never wakes it.
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(25))
                guard !Task.isCancelled else { return }
                try? await self?.send(text: "ping")
            }
        }
    }

    public func push(_ ops: [SyncOp]) async throws {
        struct Push: Encodable { let type = "push"; let ops: [SyncOp] }
        try await send(text: String(decoding: try JSONEncoder().encode(Push(ops: ops)), as: UTF8.self))
    }

    public func ack(seq: Int) async throws {
        try await send(text: #"{"type":"ack","seq":\#(seq)}"#)
    }

    public func close() {
        pingTask?.cancel()
        task.cancel(with: .normalClosure, reason: nil)
        continuation.finish()
    }

    private func send(text: String) async throws {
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
                continuation.yield(.message(decoded))
            }
            receive()
        case .failure:
            if task.closeCode.rawValue == 4001 { continuation.yield(.unauthorized) }
            pingTask?.cancel()
            continuation.finish()
        }
    }
}
