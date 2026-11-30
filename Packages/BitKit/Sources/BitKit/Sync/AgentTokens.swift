import Foundation

/// Agent tokens (M8-3, Settings ▸ Agents): bearer tokens for the Worker's
/// agent API and remote MCP endpoint, minted by a signed-in device, shown
/// once, stored hashed by the Vault, revocable. Only when the server lists
/// the feature `agents`.
extension HTTPSyncTransport {

    public static let agentsFeature = "agents"

    public struct AgentToken: Codable, Sendable, Hashable, Identifiable {
        public enum Scope: String, Codable, Sendable, CaseIterable {
            case read, write
        }
        public var id: String
        public var name: String
        public var scope: Scope
        /// Milliseconds since 1970.
        public var createdAt: Double
        public var lastUsed: Double?
    }

    /// A token just minted: the secret is in `token`, and only here.
    public struct MintedAgentToken: Codable, Sendable, Hashable {
        public var id: String
        public var name: String
        public var scope: AgentToken.Scope
        public var token: String
    }

    public func agentTokens() async throws -> [AgentToken] {
        struct List: Decodable { var agents: [AgentToken] }
        return try await get("api/agents", as: List.self).agents
    }

    public func mintAgentToken(name: String, scope: AgentToken.Scope) async throws -> MintedAgentToken {
        var r = request("api/agents")
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONEncoder().encode(["name": name, "scope": scope.rawValue])
        let (data, response) = try await session.data(for: r)
        try Self.check(response, expect: [201])
        return try JSONDecoder().decode(MintedAgentToken.self, from: data)
    }

    public func revokeAgentToken(_ id: String) async throws {
        var r = request("api/agents/\(id)")
        r.httpMethod = "DELETE"
        let (_, response) = try await session.data(for: r)
        try Self.check(response, expect: [204, 404])
    }

    /// The remote MCP endpoint an agent host connects to (Streamable HTTP).
    public var mcpURL: URL { base.appendingPathComponent("mcp") }
}
