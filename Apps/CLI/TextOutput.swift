import Foundation
import BitKit

/// `--text`: a readable form of a tool's answer (JSON for what has none).
enum TextOutput {
    static func render(_ tool: String, _ r: JSONValue) -> String {
        switch tool {
        case "read_page":
            return r["markdown"]?.string ?? r["body"]?.string ?? r.encoded(pretty: true)
        case "search":
            return (r.array ?? []).map { hit in
                let path = hit["path"]?.string ?? ""
                let snippet = hit["snippet"]?.string ?? ""
                return "\(path)  \(hit["id"]?.string ?? "")" + (snippet.isEmpty ? "" : "\n    \(snippet)")
            }.joined(separator: "\n")
        case "list_tree":
            var lines: [String] = []
            func walk(_ list: [JSONValue], _ depth: Int) {
                for n in list {
                    let rows = n["rows"]?.int.map { "  (\($0) rows)" } ?? ""
                    lines.append(String(repeating: "  ", count: depth) + (n["title"]?.string ?? "") + rows + "  " + (n["id"]?.string ?? ""))
                    walk(n["children"]?.array ?? [], depth + 1)
                }
            }
            walk(r.array ?? [], 0)
            return lines.joined(separator: "\n")
        case "list_tags":
            return (r.array ?? []).map { "#\($0["tag"]?.string ?? "")  \($0["count"]?.int ?? 0)" }.joined(separator: "\n")
        case "query_collection":
            let columns = (r["columns"]?.array ?? []).compactMap { $0["name"]?.string }
            let head = (["Title"] + columns).joined(separator: "\t")
            let rows = (r["rows"]?.array ?? []).map { row in
                ([row["title"]?.string ?? ""] + columns.map { cell(row["props"]?[$0]) }).joined(separator: "\t")
            }
            return ([head] + rows).joined(separator: "\n")
        case "import":
            let files = (r["files"]?.array ?? []).map { f in
                var line = "\(f["skipped"]?.bool == true ? "skip" : (r["dryRun"]?.bool == true ? "would" : "made"))  \(f["path"]?.string ?? "")  →  \(f["title"]?.string ?? "")"
                let missing = (f["links"]?["unresolved"]?.array ?? []) + (f["attachments"]?["unresolved"]?.array ?? [])
                if !missing.isEmpty { line += "\n      unresolved: " + missing.compactMap(\.string).joined(separator: ", ") }
                return line
            }
            return (files + ["\(r["created"]?.int ?? 0) made, \(r["skipped"]?.int ?? 0) skipped"]).joined(separator: "\n")
        case "export":
            return r["path"]?.string ?? r.encoded(pretty: true)
        default:
            return r.encoded(pretty: true)
        }
    }

    static func cell(_ v: JSONValue?) -> String {
        switch v {
        case .string(let s)?: s
        case .number(let n)?: PropValue.format(n)
        case .bool(let b)?: b ? "Yes" : "No"
        case .array(let a)?: a.compactMap(\.string).joined(separator: ", ")
        default: ""
        }
    }
}
