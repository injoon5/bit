import Foundation
import BitKit

/// The agent socket (M8-1): agents and the `bit` tool talk to this app over
/// a Unix socket next to its store (`agent.sock` for your notes, `<database>.sock`
/// for a scratch store). Event-driven, so it costs nothing while idle.
enum AgentServer {
    private static var server: AgentSocketServer?

    static func start() {
        guard server == nil else { return }
        let url = AgentSocket.url(forDatabase: App.store.url)
        let tools = AgentTools(store: App.store)
        let soak = LaunchOptions.current.soak && LaunchOptions.current.isScratch
        let s = AgentSocketServer(path: url.path) { line, session in
            if soak, let answer = await Soak.handle(line) { return answer }
            return await AgentRPC.handle(line, tools: tools, session: session)
        }
        do {
            try s.start()
            server = s
        } catch {
            // Another bit on the same store answers already (or the folder is gone): agents use that one.
            print("bit: agent socket: \(error)")
        }
    }

    /// At quit: the socket file goes, so the `bit` tool reads the database directly.
    static func stop() {
        server?.stop()
        server = nil
    }
}

/// `-BitSoak YES` on a scratch store: what the sync soak needs besides the agent tools, as
/// `soak.*` methods on the same socket (research/perf/results-soak.md). Never on your notes.
/// `soak.move {id, parent, index}`, `soak.trash {id}`, `soak.restore {id}`,
/// `soak.deleteForever {id}`, `soak.peers {on}`.
enum Soak {
    static func handle(_ line: Data) async -> Data? {
        guard let request = try? JSONDecoder().decode(JSONValue.self, from: line),
              let method = request["method"]?.string, method.hasPrefix("soak.") else { return nil }
        let p = request["params"] ?? .null
        let id = p["id"]?.string ?? ""
        var result: JSONValue = .object(["ok": .bool(true)])
        do {
            switch method {
            case "soak.move": try await App.store.move(id, toParent: p["parent"]?.string, index: p["index"]?.int ?? 0)
            case "soak.trash": try await App.store.trash(id)
            case "soak.restore": try await App.store.restore(id)
            case "soak.deleteForever": try await App.store.deleteForever(id)
            case "soak.peers":
                let on = p["on"]?.bool ?? true
                await MainActor.run { PeerController.shared.setActive(on) }
            default: result = .object(["error": .string("No method \(method).")])
            }
        } catch {
            result = .object(["error": .string(String(describing: error))])
        }
        let reply: JSONValue = .object(["jsonrpc": .string("2.0"), "id": request["id"] ?? .null, "result": result])
        return Data((reply.encoded() + "\n").utf8)
    }
}
