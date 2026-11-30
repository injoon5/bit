import Foundation
import BitKit

/// `bit`: your notes for scripts and agents (M8-1).
///
///     bit <tool> [--argument value …] [--text]     one tool call, JSON out
///     bit mcp                                       MCP over stdio for agent hosts
///     bit tools | bit help [tool]
///
/// Common options: `--agent <name>` (who writes; default `cli`, or the MCP
/// host's name), `--database <path>` (another store, e.g. a scratch one;
/// also `BIT_DATABASE`), `--socket <path>` (talk to that socket only; also
/// `BIT_SOCKET`). The running app answers on its store's socket; when it
/// isn't running, reads open the database read-only and writes start it in
/// the background.
@main
enum BitCLI {
    static func main() async {
        var args = Array(CommandLine.arguments.dropFirst())
        let env = ProcessInfo.processInfo.environment
        var text = false
        var agentFlag: String?
        var socket = env["BIT_SOCKET"]
        var database = env["BIT_DATABASE"]
        var json: String?
        var rest: [String] = []
        while !args.isEmpty {
            let a = args.removeFirst()
            func value() -> String {
                guard !args.isEmpty else { fail("\(a) needs a value.", code: 2) }
                return args.removeFirst()
            }
            switch a {
            case "--text": text = true
            case "--agent": agentFlag = value()
            case "--socket": socket = value()
            case "--database": database = value()
            case "--json": json = value()
            case "-h", "--help": rest.insert("help", at: 0)
            case "--version": print(version); return
            default: rest.append(a)
            }
        }
        let databaseURL = database.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, relativeTo: cwd).standardizedFileURL }
        guard let command = rest.first else { print(usage); return }
        let words = Array(rest.dropFirst())

        switch command {
        case "help":
            if let name = words.first.map(toolName), let tool = Agent.tool(name) { print(help(tool)) } else { print(usage) }
        case "tools":
            for t in Agent.tools { print("\(t.name.padding(toLength: 18, withPad: " ", startingAt: 0))\(t.description)") }
        case "mcp":
            await MCP.run(agent: agentFlag.flatMap(Agent.cleanName), socket: socket, database: databaseURL)
        default:
            let name = toolName(command)
            guard let tool = Agent.tool(name) else { fail("No tool “\(command)”. `bit tools` lists them.", code: 2) }
            var arguments: JSONValue
            do {
                arguments = try parse(words, for: tool, json: json)
            } catch { fail("\(error)", code: 2) }
            let backend = Backend(agent: agentFlag.flatMap(Agent.cleanName) ?? "cli", socket: socket, database: databaseURL)
            do {
                let result = try await backend.call(name, arguments)
                print(text ? TextOutput.render(name, result) : result.encoded(pretty: true))
            } catch {
                if text {
                    FileHandle.standardError.write(Data("bit: \(error.message)\n".utf8))
                } else {
                    print(JSONValue.object(["error": error.json]).encoded(pretty: true))
                }
                exit(1)
            }
        }
    }

    static let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)

    static var version: String {
        guard let app = Backend.appURL(), let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let v = info["CFBundleShortVersionString"] as? String else { return "bit" }
        return "bit \(v)"
    }

    static func toolName(_ s: String) -> String { s.replacingOccurrences(of: "-", with: "_") }

    static func fail(_ message: String, code: Int32) -> Never {
        FileHandle.standardError.write(Data("bit: \(message)\n".utf8))
        exit(code)
    }

    struct UsageError: Error, CustomStringConvertible { var description: String }

    /// The argument each tool takes without a name (`bit search "garden"`).
    static let positional: [String: String] = [
        "search": "query", "read_page": "id", "list_tree": "parentId", "create_page": "title", "update_page": "id",
        "set_property": "id", "query_collection": "id", "append_daily": "text", "import": "dir", "export": "id",
    ]

    /// `--name value` pairs typed by the tool's schema: strings as given (`-`
    /// reads stdin), integers, booleans (alone: true), objects and lists as
    /// JSON, an untyped value (set_property's) as JSON when it reads as JSON.
    static func parse(_ words: [String], for tool: Agent.Tool, json: String?) throws -> JSONValue {
        var out: [String: JSONValue] = [:]
        if let json {
            guard let o = JSONValue(parsing: json == "-" ? stdin() : json)?.object else { throw UsageError(description: "--json takes an object.") }
            out = o
        }
        let props = tool.schema["properties"]?.object ?? [:]
        var words = words
        while !words.isEmpty {
            let w = words.removeFirst()
            var key: String
            var raw: String?
            if w.hasPrefix("--") {
                key = String(w.dropFirst(2))
                if let eq = key.firstIndex(of: "=") { raw = String(key[key.index(after: eq)...]); key = String(key[..<eq]) }
                key = camel(key)
            } else {
                guard let p = positional[tool.name], out[p] == nil else { throw UsageError(description: "Unexpected “\(w)”.") }
                key = p
                raw = w
                if tool.name == "read_page", !looksLikeId(w) { key = "title" }
            }
            guard let schema = props[key] else {
                throw UsageError(description: "\(tool.name) has no --\(key). `bit help \(tool.name)` lists its arguments.")
            }
            let type = schema["type"]?.string
            if raw == nil {
                if type == "boolean", words.first.map({ $0.hasPrefix("--") || !["true", "false"].contains($0) }) ?? true { out[key] = .bool(true); continue }
                guard !words.isEmpty else { throw UsageError(description: "--\(key) needs a value.") }
                raw = words.removeFirst()
            }
            let value = raw == "-" ? stdin() : raw!
            switch type {
            case "string":
                out[key] = .string(key == "dir" ? URL(fileURLWithPath: (value as NSString).expandingTildeInPath, relativeTo: cwd).standardizedFileURL.path : value)
            case "integer":
                guard let n = Int(value) else { throw UsageError(description: "--\(key) takes a number.") }
                out[key] = .number(Double(n))
            case "boolean":
                out[key] = .bool(value == "true" || value == "yes" || value == "1")
            case "object", "array":
                guard let v = JSONValue(parsing: value) else { throw UsageError(description: "--\(key) takes JSON.") }
                out[key] = v
            default:
                out[key] = JSONValue(parsing: value) ?? .string(value)
            }
        }
        return .object(out)
    }

    static func camel(_ s: String) -> String {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let first = parts.first else { return s }
        return String(first) + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    static func looksLikeId(_ s: String) -> Bool {
        s.hasPrefix("p:") || s.hasPrefix("[[") || s.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil
    }

    static func stdin() -> String {
        String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    }

    static func help(_ tool: Agent.Tool) -> String {
        var lines = ["bit \(tool.name) — \(tool.description)", ""]
        let required = Set(tool.schema["required"]?.array?.compactMap(\.string) ?? [])
        for (key, s) in (tool.schema["properties"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let type = s["type"]?.string ?? "value"
            lines.append("  --\(key) <\(type)>\(required.contains(key) ? " (required)" : "")  \(s["description"]?.string ?? "")")
        }
        if let p = positional[tool.name] { lines += ["", "  The first word without a name is --\(p)."] }
        return lines.joined(separator: "\n")
    }

    static let usage = """
        bit: your notes for scripts and agents.

          bit <tool> [--argument value …] [--text]   one tool call; JSON out (--text: readable)
          bit mcp                                     MCP over stdio, for agent hosts
          bit tools                                   the tools
          bit help <tool>                             a tool's arguments

        Options:
          --agent <name>      who writes (default cli; under MCP, the host's name)
          --database <path>   another store (BIT_DATABASE), e.g. a scratch one
          --socket <path>     talk to this socket only (BIT_SOCKET)
          --json <object|->   all arguments as JSON

        When bit isn't running, reads open the database read-only and writes start
        it in the background. Examples:
          bit search "garden #plants" --text
          bit read_page --title "Reading list"
          bit append_daily "- [ ] Call Mina"
          bit import ~/Vault --dry-run
        """
}
