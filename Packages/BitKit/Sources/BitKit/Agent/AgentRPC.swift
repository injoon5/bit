import Foundation
import Synchronization

/// The local socket's protocol (M8-1): newline-delimited JSON-RPC 2.0, one
/// request per line, one tool call per request. A client names itself first
/// (`{"method": "hello", "params": {"agent": "claude-code"}}`); then each
/// tool is a method (`{"method": "read_page", "params": {"title": "Plan"}}`).
/// A tool's error comes back as a JSON-RPC error whose `data` is the
/// contract's `{code, message}`.
public enum AgentRPC {

    /// One connection: who it said it is.
    public final class Session: Sendable {
        private let name = Mutex<String?>(nil)
        public init(agent: String? = nil) { name.withLock { $0 = agent } }
        public var agent: String? { name.withLock { $0 } }
        func set(_ agent: String?) { name.withLock { $0 = agent } }
    }

    public static let version = "1"

    /// The answer to one request line (nil for a notification).
    public static func handle(_ line: Data, tools: AgentTools, session: Session) async -> Data? {
        guard let request = try? JSONDecoder().decode(JSONValue.self, from: line), request.object != nil else {
            return encode(.object(["jsonrpc": .string("2.0"), "id": .null,
                                   "error": .object(["code": .number(-32700), "message": .string("Not JSON.")])]))
        }
        let id = request["id"]
        guard let method = request["method"]?.string else {
            return reply(id, error: -32600, "No method.")
        }
        let params = request["params"] ?? .null
        let answer: JSONValue
        switch method {
        case "hello":
            guard let raw = params["agent"]?.string, let name = Agent.cleanName(raw) else { return reply(id, error: -32602, "hello names the agent: {\"agent\": \"claude-code\"}.") }
            session.set(name)
            answer = .object(["server": .string("bit"), "version": .string(version), "agent": .string(name),
                              "readOnly": .bool(tools.readOnly), "database": .string(tools.store.url.path)])
        case "tools":
            answer = .array(Agent.tools.map { .object(["name": .string($0.name), "description": .string($0.description), "inputSchema": $0.schema, "writes": .bool($0.writes)]) })
        default:
            guard Agent.tool(method) != nil else { return reply(id, error: -32601, "No method “\(method)”.") }
            do {
                answer = try await tools.call(method, params, agent: session.agent)
            } catch {
                return reply(id, error: error.rpcCode, error.message, data: error.json)
            }
        }
        guard let id else { return nil }
        return encode(.object(["jsonrpc": .string("2.0"), "id": id, "result": answer]))
    }

    static func reply(_ id: JSONValue?, error code: Int, _ message: String, data: JSONValue? = nil) -> Data? {
        guard let id else { return nil }
        var e: [String: JSONValue] = ["code": .number(Double(code)), "message": .string(message)]
        if let data { e["data"] = data }
        return encode(.object(["jsonrpc": .string("2.0"), "id": id, "error": .object(e)]))
    }

    static func encode(_ v: JSONValue) -> Data { Data((v.encoded() + "\n").utf8) }
}

// MARK: - MCP (stdio)

/// MCP for agent hosts (`bit mcp`, M8-1): initialize, tools/list (the
/// contract's tools with JSON schemas), tools/call. The tools run wherever
/// `call` sends them (the app's socket, or the database read-only).
public enum AgentMCP {
    public static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    public typealias Call = @Sendable (_ tool: String, _ arguments: JSONValue) async throws(Agent.Failure) -> JSONValue

    /// The answer to one message (nil for a notification). `clientName`
    /// gets the host's `clientInfo.name` from `initialize`.
    public static func handle(_ message: JSONValue, serverVersion: String, clientName: @Sendable (String) -> Void,
                              call: Call) async -> JSONValue? {
        let id = message["id"]
        guard let method = message["method"]?.string else { return nil }
        func result(_ r: JSONValue) -> JSONValue? {
            id.map { .object(["jsonrpc": .string("2.0"), "id": $0, "result": r]) }
        }
        func error(_ code: Int, _ text: String) -> JSONValue? {
            id.map { .object(["jsonrpc": .string("2.0"), "id": $0, "error": .object(["code": .number(Double(code)), "message": .string(text)])]) }
        }
        let params = message["params"] ?? .null
        switch method {
        case "initialize":
            if let name = params["clientInfo"]?["name"]?.string { clientName(name) }
            let asked = params["protocolVersion"]?.string ?? protocolVersions[0]
            return result(.object([
                "protocolVersion": .string(protocolVersions.contains(asked) ? asked : protocolVersions[0]),
                "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
                "serverInfo": .object(["name": .string("bit"), "title": .string("bit"), "version": .string(serverVersion)]),
                "instructions": .string("""
                    Your notes in bit. Pages are markdown: the first line is the title; links are [[Title|p:id]], dates @2026-12-03, \
                    tags #tag. Read a page before changing it and pass its `updated` as `baseUpdated` when you replace its body, \
                    so nothing typed since is lost. Every change keeps the earlier version.
                    """),
            ]))
        case "ping":
            return result(.object([:]))
        case "tools/list":
            return result(.object(["tools": .array(Agent.tools.map { t in
                .object(["name": .string(t.name), "description": .string(t.description), "inputSchema": t.schema,
                         "annotations": .object(["readOnlyHint": .bool(!t.writes), "destructiveHint": .bool(false),
                                                 "idempotentHint": .bool(!t.writes), "openWorldHint": .bool(false)])])
            })]))
        case "tools/call":
            guard let name = params["name"]?.string, Agent.tool(name) != nil else { return error(-32602, "Unknown tool.") }
            do {
                let r = try await call(name, params["arguments"] ?? .object([:]))
                var o: [String: JSONValue] = ["content": .array([.object(["type": .string("text"), "text": .string(r.encoded())])]), "isError": .bool(false)]
                if r.object != nil { o["structuredContent"] = r }
                return result(.object(o))
            } catch {
                return result(.object(["content": .array([.object(["type": .string("text"), "text": .string(JSONValue.object(["error": error.json]).encoded())])]),
                                       "isError": .bool(true)]))
            }
        default:
            if method.hasPrefix("notifications/") { return nil }
            return error(-32601, "Method not found: \(method)")
        }
    }
}
