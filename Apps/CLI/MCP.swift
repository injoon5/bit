import Foundation
import Synchronization
import BitKit

/// `bit mcp`: MCP over stdio (one JSON-RPC message per line), the tools
/// sent to the app's socket like `bit <tool>`. Logs go to stderr.
enum MCP {
    static func run(agent: String?, socket: String?, database: URL?) async {
        let name = Mutex<String?>(agent)
        let backends = Mutex<Backend?>(nil)
        let call: AgentMCP.Call = { tool, arguments throws(Agent.Failure) in
            // Who writes: --agent, else the host's own name (`clientInfo.name`).
            let backend = backends.withLock { b in
                if let b { return b }
                let made = Backend(agent: name.withLock { $0 } ?? "mcp", socket: socket, database: database)
                b = made
                return made
            }
            return try await backend.call(tool, arguments)
        }
        let out = FileHandle.standardOutput
        do {
            for try await line in FileHandle.standardInput.bytes.lines {
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                guard let message = JSONValue(parsing: line) else {
                    out.write(Data((JSONValue.object(["jsonrpc": .string("2.0"), "id": .null,
                                                      "error": .object(["code": .number(-32700), "message": .string("Not JSON.")])]).encoded() + "\n").utf8))
                    continue
                }
                let answer = await AgentMCP.handle(message, serverVersion: BitCLI.version, clientName: { host in
                    name.withLock { if $0 == nil { $0 = Agent.cleanName(host) } }
                }, call: call)
                if let answer { out.write(Data((answer.encoded() + "\n").utf8)) }
            }
        } catch {
            FileHandle.standardError.write(Data("bit mcp: \(error)\n".utf8))
        }
    }
}
