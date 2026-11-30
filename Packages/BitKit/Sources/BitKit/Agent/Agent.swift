import Foundation

/// The agent API (M8, PLAN §7): the same tools locally (the Mac app's
/// socket, the `bit` command-line tool, `bit mcp`) and remotely (the Worker).
/// `AgentTools` runs them on a `Store`; this file holds what both ends of a
/// local connection share: names, errors, the contract's schemas.
public enum Agent {

    /// Ops an agent writes carry the device id `agent-<name>` (M8-2).
    public static let devicePrefix = "agent-"

    public static func deviceId(_ name: String) -> String { devicePrefix + name }

    /// The agent's name in a device id, nil for a device's own.
    public static func name(fromDevice device: String) -> String? {
        device.hasPrefix(devicePrefix) ? String(device.dropFirst(devicePrefix.count)) : nil
    }

    /// An agent's name as it names itself (an MCP host's `clientInfo.name`,
    /// `--agent`): letters, digits, `-` and `_`, at most 40, lowercase; other
    /// characters become `-`. Empty: nil.
    public static func cleanName(_ raw: String) -> String? {
        var out = ""
        for ch in raw.lowercased().unicodeScalars {
            let ok = ch.isASCII && (CharacterSet.alphanumerics.contains(ch) || ch == "-" || ch == "_")
            if ok { out.unicodeScalars.append(ch) } else if !out.hasSuffix("-") { out.append("-") }
        }
        let trimmed = String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40))
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A tool's error (`{error: {code, message}}` in the contract).
    public struct Failure: Error, Sendable, Equatable {
        public enum Code: String, Sendable {
            case notFound = "not_found", ambiguous, readOnly = "read_only", invalid, conflict
        }
        public var code: Code
        public var message: String
        /// For `ambiguous`: the pages a title matched (`{id, title, path}`).
        public var candidates: [JSONValue]?

        public init(_ code: Code, _ message: String, candidates: [JSONValue]? = nil) {
            self.code = code
            self.message = message
            self.candidates = candidates
        }

        /// `{code, message, candidates?}`: what goes inside `error`.
        public var json: JSONValue {
            var o: [String: JSONValue] = ["code": .string(code.rawValue), "message": .string(message)]
            if let candidates { o["candidates"] = .array(candidates) }
            return .object(o)
        }

        public init?(json: JSONValue) {
            guard let code = json["code"]?.string.flatMap(Code.init(rawValue:)) else { return nil }
            self.init(code, json["message"]?.string ?? code.rawValue, candidates: json["candidates"]?.array)
        }

        /// The JSON-RPC error code the local socket answers with.
        public var rpcCode: Int {
            switch code {
            case .invalid: -32602
            case .notFound: -32001
            case .ambiguous: -32002
            case .readOnly: -32003
            case .conflict: -32004
            }
        }
    }

    // MARK: - The contract (research/m8/plan.md)

    public struct Tool: Sendable {
        public var name: String
        public var description: String
        /// JSON Schema of the arguments (MCP `inputSchema`).
        public var schema: JSONValue
        /// Changes the vault (refused on a read-only store and through a read-only token).
        public var writes: Bool
    }

    public static let tools: [Tool] = [
        Tool(name: "search", description: "Search pages by words (bit's search: any order, Korean spacing and initials work) and #tags. Title matches first, then recent.",
             schema: object(["query": string("Words and #tags."), "limit": integer("At most this many results (default 20).")], required: ["query"]),
             writes: false),
        Tool(name: "read_page", description: "Read one page by id or title: its markdown (front matter with its properties, then the body), properties, parent and when it changed. Pass `updated` back as `baseUpdated` when you replace the body.",
             schema: object(["id": string("The page id."), "title": string("Or the page's title (or an alias); several matches are an `ambiguous` error listing them."),
                             "format": .object(["type": .string("string"), "enum": .array([.string("markdown"), .string("json")]),
                                                "description": .string("markdown (default): front matter + body in `markdown`; json: the body and properties only.")])]),
             writes: false),
        Tool(name: "list_tree", description: "The page tree: pages and collections under a parent (default the top level), with their children to a depth. Collection rows are not listed (query_collection lists them).",
             schema: object(["parentId": string("The parent page (default the top level)."), "depth": integer("Levels to include, 1 to 5 (default 1).")]),
             writes: false),
        Tool(name: "create_page", description: "Create a page from a title or from markdown (front matter becomes properties; the first line is the title). Under a collection it is a row.",
             schema: object(["title": string("The title."), "markdown": string("Or the page's markdown, front matter allowed."),
                             "parentId": string("The parent page or collection (default the top level)."),
                             "kind": .object(["type": .string("string"), "enum": .array([.string("note"), .string("collection")])])]),
             writes: true),
        Tool(name: "update_page", description: "Change a page's text: replace the whole body (merged per paragraph with what changed since `baseUpdated`, so nothing typed since you read is lost), append lines at the end, or replace the first match of a text.",
             schema: object(["id": string("The page id."),
                             "body": string("The whole new body, its first line the title."),
                             "baseUpdated": string("The `updated` you read the page at; the body is merged with changes made since."),
                             "append": string("Lines to add at the end."),
                             "replace": object(["find": string("Text to find (the first match)."), "with": string("What replaces it.")], required: ["find", "with"],
                                               description: "{find, with}: replace the first match (an error when there's none).")],
                            required: ["id"]),
             writes: true),
        Tool(name: "set_property", description: "Set one property of a page (a collection row: its column, by name). The value is typed by the column or the vault's property of that name; null removes it.",
             schema: object(["id": string("The page id."), "name": string("The property's name."),
                             "value": .object(["description": .string("A string, number, boolean, list of strings, or null to remove. Dates are ISO (2026-12-03); page links `[[Title|p:id]]` or titles.")])],
                            required: ["id", "name", "value"]),
             writes: true),
        Tool(name: "query_collection", description: "A collection's rows as a view shows them (filtered and sorted), or with your own filters and sort.",
             schema: object(["id": string("The collection's id."), "view": string("A view's id or name (default the first)."),
                             "filters": .object(["type": .string("array"), "description": .string("[{property, op, value?}]; ops: is, isNot, contains, doesNotContain, isEmpty, isNotEmpty, checked, unchecked, lessThan, greaterThan, lessOrEqual, greaterOrEqual, before, after, today, thisWeek, past, next7Days, overdue.")]),
                             "match": .object(["type": .string("string"), "enum": .array([.string("all"), .string("any")])]),
                             "sort": object(["property": string("A column, or title, created, updated."), "descending": .object(["type": .string("boolean")])], required: ["property"])],
                            required: ["id"]),
             writes: false),
        Tool(name: "append_daily", description: "Add lines at the end of a day's note (default today), made from the daily template if it doesn't exist.",
             schema: object(["text": string("Lines to add."), "date": string("The day, ISO (2026-12-03); default today.")], required: ["text"]),
             writes: true),
        Tool(name: "list_tags", description: "Every tag (inline #tags and Tags properties) with how many pages have it, most used first.",
             schema: object([:]), writes: false),
        Tool(name: "import", description: "Import many markdown files at once (an Obsidian vault, a Notion export): front matter becomes properties, folders parent pages, [[links]] and relative .md links resolve to the imported pages, image and PDF embeds become attachments, a Notion database CSV a collection. Files already imported (same path) are skipped, so an import can resume. dryRun reports everything without writing.",
             schema: object(["dir": string("Local only: a folder to import (absolute path), read by bit."),
                             "files": .object(["type": .string("array"), "description": .string("[{path, markdown}]: relative paths with `/`; CSV files too (a Notion database).")]),
                             "attachments": .object(["type": .string("array"), "description": .string("[{path, base64}] (local: [{path, file}] with an absolute file path also works).")]),
                             "parentId": string("Import under this page (default the top level)."),
                             "dryRun": .object(["type": .string("boolean"), "description": .string("Report what would be made, write nothing.")])]),
             writes: true),
        Tool(name: "export", description: "Export a page and its subpages (or everything) as markdown files with front matter, zipped. Returns the zip's path.",
             schema: object(["id": string("The page (default everything).")]), writes: false),
    ]

    public static func tool(_ name: String) -> Tool? { tools.first { $0.name == name } }

    private static func object(_ properties: [String: JSONValue], required: [String] = [], description: String? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": .string("object"), "properties": .object(properties)]
        if let description { o["description"] = .string(description) }
        if !required.isEmpty { o["required"] = .array(required.map(JSONValue.string)) }
        return .object(o)
    }

    private static func string(_ d: String) -> JSONValue { .object(["type": .string("string"), "description": .string(d)]) }
    private static func integer(_ d: String) -> JSONValue { .object(["type": .string("integer"), "description": .string(d)]) }

    // MARK: - Times

    /// `updated` in results and `baseUpdated` in arguments: ISO 8601 in UTC
    /// with milliseconds (`2026-11-30T09:12:33.120Z`). Pass it back as given.
    public static func timestamp(_ date: Date) -> String {
        let ms = milliseconds(date)
        let seconds = Date(timeIntervalSince1970: Double(ms.quotient(1000)))
        let text = seconds.formatted(Date.ISO8601FormatStyle())
        return String(text.dropLast()) + String(format: ".%03dZ", Int(ms - ms.quotient(1000) * 1000))
    }

    public static func date(fromTimestamp s: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(s)) ?? (try? Date.ISO8601FormatStyle().parse(s))
    }

    /// A time to the millisecond (what the database keeps), the same however it was written.
    public static func milliseconds(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
}

private extension Int64 {
    /// Floor division (times before 1970 too).
    func quotient(_ d: Int64) -> Int64 { self >= 0 ? self / d : -((-self + d - 1) / d) }
}

// MARK: - JSON

extension JSONValue {
    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var double: Double? { if case .number(let n) = self { return n }; return nil }
    public var int: Int? { double.flatMap { $0.isFinite ? Int(exactly: $0.rounded()) : nil } }
    public var isNull: Bool { self == .null }

    /// Compact JSON text (keys sorted, so output is stable).
    public func encoded(pretty: Bool = false) -> String {
        let e = JSONEncoder()
        e.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    public init?(parsing text: String) {
        guard let v = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
        self = v
    }
}

extension PropValue {
    /// The value as plain JSON for agents: text, select, URL and date a
    /// string; number a number; checkbox a boolean; multi-select a list;
    /// page link a list of `[[Title|p:id]]`.
    public var plain: JSONValue {
        switch type {
        case .number: number.map(JSONValue.number) ?? .null
        case .checkbox: .bool(bool)
        case .multiSelect, .page: .array(strings.map(JSONValue.string))
        default: value == .null ? .null : .string(display)
        }
    }
}
