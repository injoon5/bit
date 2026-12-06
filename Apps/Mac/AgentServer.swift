import Foundation
import BitKit

/// The agent socket: agents and the `bit` tool talk to this app over
/// a Unix socket next to its store (`agent.sock` for your notes, `<database>.sock`
/// for a scratch store). Event-driven, so it costs nothing while idle.
enum AgentServer {
    private static var server: AgentSocketServer?

    static func start() {
        guard server == nil else { return }
        let url = AgentSocket.url(forDatabase: App.store.url)
        let tools = AgentTools(store: App.store)
        let s = AgentSocketServer(path: url.path) { line, session in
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
