import Foundation

/// `.md` + front matter export (PLAN §0.5, §16.7). One file per page, one
/// folder per page with children (`Essays.md` + `Essays/`), daily notes in
/// `Journal/`. Page links become relative markdown links, so the folder reads
/// well in any editor; ids stay in the front matter.
public enum MarkdownExporter {

    public struct File: Sendable, Hashable {
        public var path: String      // relative, `/`-separated
        public var contents: String
    }

    /// Files for `pages`. Pass `rootId` to export one page and its subtree.
    public static func files(for pages: [Page], rootId: String? = nil) -> [File] {
        let live = pages.filter { $0.trashedAt == nil && $0.kind != .template && $0.kind != .search }
        let byId = Dictionary(live.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var children: [String?: [Page]] = [:]
        for p in live where p.kind != .daily {
            // A page whose parent isn't exported goes to the top level.
            let parent = p.parentId.flatMap { byId[$0] != nil ? $0 : nil }
            children[parent, default: []].append(p)
        }
        for k in children.keys { children[k]?.sort { ($0.sortKey, $0.id) < ($1.sortKey, $1.id) } }

        var paths: [String: String] = [:]
        func assign(_ list: [Page], dir: String) {
            var used = Set<String>()
            for p in list {
                var name = fileName(p.displayTitle)
                var n = 2
                while used.contains(name.lowercased()) { name = "\(fileName(p.displayTitle)) (\(n))"; n += 1 }
                used.insert(name.lowercased())
                paths[p.id] = dir + name + ".md"
                if let kids = children[p.id], !kids.isEmpty { assign(kids, dir: dir + name + "/") }
            }
        }
        if let rootId, let root = byId[rootId] {
            if root.kind == .daily {
                paths[root.id] = "Journal/\(root.dailyDate ?? root.id).md"
            } else {
                assign([root], dir: "")
            }
        } else {
            assign(children[nil] ?? [], dir: "")
            for p in live where p.kind == .daily { paths[p.id] = "Journal/\(p.dailyDate ?? p.id).md" }
        }

        return paths.keys.sorted().compactMap { id in
            guard let page = byId[id], let path = paths[id] else { return nil }
            let body = rewriteLinks(page.body, from: path, paths: paths)
            let schema = page.parentId.flatMap { byId[$0] }.flatMap { $0.kind == .collection ? ($0.schema ?? []) : nil }
            return File(path: path, contents: frontMatter(page, schema: schema, titles: { byId[$0]?.title }) + body)
        }
    }

    /// Writes the export into `directory` (created if needed).
    public static func write(_ files: [File], to directory: URL) throws {
        let fm = FileManager.default
        for f in files {
            let url = directory.appendingPathComponent(f.path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(f.contents.utf8).write(to: url, options: .atomic)
        }
    }

    /// Zips a folder with `NSFileCoordinator`'s `.forUploading` (no zip code of
    /// our own; works on macOS and iOS). Returns the zip's URL in `destination`.
    public static func zip(_ directory: URL, to destination: URL) throws -> URL {
        var result: Result<URL, Error> = .failure(CocoaError(.fileWriteUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading, error: &coordinationError) { zipped in
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zipped, to: destination)
                result = .success(destination)
            } catch { result = .failure(error) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }

    // MARK: - Pieces

    public static func fileName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        // NFC: macOS file names can come back decomposed, which Windows shows as loose jamo.
        var s = PageText.nfc(title).unicodeScalars.map { bad.contains($0) ? "-" : String($0) }.joined()
        s = s.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".")))
        if s.isEmpty { s = PageText.untitled }
        return String(s.prefix(120))
    }

    static func frontMatter(_ p: Page, schema: [PropDef]? = nil, titles: (String) -> String? = { _ in nil }) -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["---", "id: \(p.id)", "title: \(quotedString(p.displayTitle))"]
        if p.kind != .note { lines.append("kind: \(p.kind.rawValue)") }
        if let d = p.dailyDate { lines.append("date: \(d)") }
        lines.append("created: \(iso.string(from: p.createdAt))")
        lines.append("updated: \(iso.string(from: p.updatedAt))")
        if let icon = p.icon { lines.append("icon: \(icon)") }
        if let color = p.iconColor { lines.append("color: \(color)") }
        if p.pinned { lines.append("pinned: true") }
        if let f = p.font { lines.append("font: \(f)") }
        if let w = p.width { lines.append("width: \(w)") }
        // Properties (M4): by name, in the collection's column order.
        for (def, value) in p.propertyRows(schema: schema) {
            guard let value, !value.isEmpty || value.type == .checkbox else { continue }
            lines.append("\(yamlKey(def.name)): \(yamlValue(value, titles: titles))")
        }
        lines.append("---")
        return lines.joined(separator: "\n") + "\n"
    }

    static func yamlKey(_ s: String) -> String {
        let plain = !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-" || $0 == " " }
            && !s.hasPrefix(" ") && !s.hasPrefix("-")
        return plain ? s : quotedString(s)
    }

    static func yamlValue(_ v: PropValue, titles: (String) -> String? = { _ in nil }) -> String {
        switch v.type {
        // A page link (M6-5): `"[[Title]]"` per page, by its current title; import reads it back.
        case .page: return "[" + v.pageRefs.map { quotedString("[[" + (titles($0.id) ?? $0.title) + "]]") }.joined(separator: ", ") + "]"
        case .number: return v.number.map(PropValue.format) ?? "null"
        case .checkbox: return v.bool ? "true" : "false"
        case .date: return v.string.map(LineParser.isISODate) == true ? v.string! : quotedString(v.display)
        case .multiSelect: return "[" + v.strings.map(quotedString).joined(separator: ", ") + "]"
        default: return quotedString(v.display)
        }
    }

    /// `[[Title|p:id]]` → `[Title](relative/path.md)`; embeds keep their `!`.
    /// Links to pages outside the export become plain text.
    static func rewriteLinks(_ body: String, from path: String, paths: [String: String]) -> String {
        let units = Array(body.utf16)
        let doc = MarkdownDocument(text: units)
        var out = ""
        var cursor = 0
        for line in doc.lines {
            for run in line.style.runs where run.style.contains(.link) {
                guard let payload = run.payload, let target = PageLink.target(payload) else { continue }
                // The whole `[[…]]` span: from its opening marker to its closing one.
                let markers = line.style.markers
                guard let open = markers.last(where: { $0.kind == .inline && $0.range.upperBound <= run.range.lowerBound }),
                      let close = markers.first(where: { $0.kind == .inline && $0.range.lowerBound >= run.range.upperBound && $0.range.count == 2 })
                else { continue }
                let spanStart = line.start + open.range.lowerBound
                let spanEnd = line.start + close.range.upperBound
                guard spanStart >= cursor else { continue }
                let title = String(decoding: units[(line.start + run.range.lowerBound)..<(line.start + run.range.upperBound)], as: UTF16.self)
                let isEmbed = run.style.contains(.embed)
                out += String(decoding: units[cursor..<spanStart], as: UTF16.self)
                if let file = paths[target.id] {
                    // A heading link (M7-1): `[Title › Heading](Title.md#heading)`, the anchor other viewers use.
                    let anchor = target.heading.map { "#" + PageHeadings.slug($0) } ?? ""
                    out += (isEmbed ? "!" : "") + "[\(title)](\(relative(file, from: path))\(anchor))"
                } else {
                    out += title
                }
                cursor = spanEnd
            }
        }
        out += String(decoding: units[cursor...], as: UTF16.self)
        return out
    }

    static func relative(_ target: String, from source: String) -> String {
        let s = source.split(separator: "/").dropLast()
        let t = target.split(separator: "/")
        var common = 0
        while common < s.count, common < t.count - 1, s[s.startIndex + common] == t[common] { common += 1 }
        let ups = Array(repeating: "..", count: s.count - common)
        let rest = t[common...].map(String.init)
        let path = (ups + rest).joined(separator: "/")
        return path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "()"))) ?? path
    }
}

/// A collection as CSV (M4, 13-2): Name, then the columns in schema order,
/// rows in the view's sort and filter. RFC 4180 quoting; multi-select values
/// joined with "; "; checkboxes as TRUE/FALSE; a UTF-8 BOM so spreadsheets
/// read Korean correctly.
public enum CollectionCSV {
    public static func csv(_ snap: CollectionSnapshot, view: CollectionView? = nil) -> String {
        let schema = snap.schema
        let rows = view.map { CollectionQuery.apply($0, schema: schema, rows: snap.rows) } ?? snap.rows.sorted { ($0.sortKey, $0.id) < ($1.sortKey, $1.id) }
        func field(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        func cell(_ v: PropValue?, _ def: PropDef) -> String {
            guard let v else { return def.type == .checkbox ? "FALSE" : "" }
            switch def.type {
            case .checkbox: return v.bool ? "TRUE" : "FALSE"
            case .multiSelect: return v.strings.joined(separator: "; ")
            case .number: return v.number.map(PropValue.format) ?? ""
            default: return v.display
            }
        }
        var lines = [(["Name"] + schema.map(\.name)).map(field).joined(separator: ",")]
        for r in rows {
            lines.append(([r.displayTitle] + schema.map { cell(r.value($0), $0) }).map(field).joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
}

/// `s` in double quotes with `\` and `"` escaped: a YAML string in front
/// matter and a Typst string in print alike.
func quotedString(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
