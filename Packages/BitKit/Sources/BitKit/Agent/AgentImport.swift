import Foundation
import GRDB
import UniformTypeIdentifiers

/// Bulk import (M8-6): many markdown files in one call, e.g. an Obsidian
/// vault or a Notion export. The rules are pinned by the shared fixtures
/// (`Tests/Fixtures/agent/RULES.md`), which the Worker's `import` follows too.
///
/// - Every `.md` file is a page; its front matter becomes properties (M6-7).
/// - A folder holding pages is a parent page; a `.md` file of the same name
///   next to it is that page (a folder note, Notion's `Title <id>.md` + `Title <id>/`).
/// - Notion's ` <32 hex>` name suffixes are dropped from names.
/// - `[[Title]]`, `[[Title|alias]]`, `[[Title#Heading]]`, `[[#Heading]]`
///   and relative links to `.md` / `.csv` files become `[[Title|p:id]]` links
///   (heading links per M7-1); `![[Note]]` an embed; `![[a.png]]`, `![](a.png)`
///   attachments (`blob:`). Code is left alone.
/// - A CSV is a collection (a Notion database): its first column the rows'
///   titles, the others typed columns; its rows the `.md` pages in the folder
///   of the same name (their leading `Column: value` lines dropped).
/// - Each page keeps where it came from in the hidden property `_source`, so
///   importing the same path again skips it (an import can resume).
struct AgentImport {
    let store: Store

    /// More than this per attachment isn't imported (the server's blob cap, M3-16).
    static let attachmentLimit = 50 * 1024 * 1024

    // MARK: - Input

    enum Bytes {
        case data(Data)
        case file(URL)

        func load() -> Data? {
            switch self {
            case .data(let d): d
            case .file(let u): try? Data(contentsOf: u, options: .mappedIfSafe)
            }
        }

        var size: Int {
            switch self {
            case .data(let d): d.count
            case .file(let u): (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
        }
    }

    struct Input {
        var texts: [String: String] = [:]
        var attachments: [String: Bytes] = [:]
    }

    static func normalize(_ path: String) -> String {
        var p = PageText.nfc(path).replacingOccurrences(of: "\\", with: "/")
        while p.hasPrefix("./") { p.removeFirst(2) }
        while p.hasPrefix("/") { p.removeFirst() }
        return p
    }

    static func isText(_ path: String) -> Bool {
        ["md", "markdown", "csv"].contains((path as NSString).pathExtension.lowercased())
    }

    static func input(_ a: [String: JSONValue]) throws -> Input {
        var input = Input()
        if let dir = a["dir"]?.string {
            let root = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else {
                throw Agent.Failure(.notFound, "No folder at \(dir).")
            }
            for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let rel = normalize(String(url.standardizedFileURL.path.dropFirst(root.path.count)))
                if isText(rel) {
                    guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                    input.texts[rel] = text
                } else {
                    input.attachments[rel] = .file(url)
                }
            }
        }
        for f in a["files"]?.array ?? [] {
            guard let path = f["path"]?.string, let text = f["markdown"]?.string ?? f["text"]?.string else {
                throw Agent.Failure(.invalid, "files are [{path, markdown}].")
            }
            input.texts[normalize(path)] = text
        }
        for f in a["attachments"]?.array ?? [] {
            guard let path = f["path"]?.string else { throw Agent.Failure(.invalid, "attachments are [{path, base64}].") }
            if let b64 = f["base64"]?.string {
                guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { throw Agent.Failure(.invalid, "\(path): not base64.") }
                input.attachments[normalize(path)] = .data(data)
            } else if let file = f["file"]?.string {
                input.attachments[normalize(path)] = .file(URL(fileURLWithPath: file))
            } else {
                throw Agent.Failure(.invalid, "\(path): give base64 (or a local file).")
            }
        }
        // Hidden folders (`.obsidian/`, `.trash/`) aren't the vault.
        let hidden = { (p: String) in p.split(separator: "/").contains { $0.hasPrefix(".") } }
        input.texts = input.texts.filter { !hidden($0.key) }
        input.attachments = input.attachments.filter { !hidden($0.key) }
        guard !input.texts.isEmpty else { throw Agent.Failure(.invalid, "Nothing to import: give dir or files.") }
        return input
    }

    // MARK: - Names

    /// A path's last name as a page shows it: no extension, no Notion id.
    static func displayName(_ component: some StringProtocol, isFile: Bool) -> String {
        var name = String(component)
        if isFile { name = (name as NSString).deletingPathExtension }
        if let m = name.wholeMatch(of: /(.*\S) ([0-9a-f]{32})/) { name = String(m.output.1) }
        return name
    }

    /// The Notion id in a name or link (` <32 hex>`), if any.
    static func notionId(_ s: String) -> String? {
        s.firstMatch(of: /(?:^| |%20)([0-9a-f]{32})(?:\.md|\.csv|\/|$)/).map { String($0.output.1) }
    }

    static func dir(_ path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "" }
        return String(path[...slash])
    }

    static func last(_ path: String) -> String {
        let p = path.hasSuffix("/") ? String(path.dropLast()) : path
        return p.lastIndex(of: "/").map { String(p[p.index(after: $0)...]) } ?? p
    }

    /// `base` + a relative `link`, with `.` and `..` resolved; nil past the root.
    static func join(_ base: String, _ link: String) -> String? {
        var parts = base.split(separator: "/").map(String.init)
        for c in link.split(separator: "/", omittingEmptySubsequences: true) {
            if c == "." { continue }
            if c == ".." { if parts.isEmpty { return nil }; parts.removeLast(); continue }
            parts.append(String(c))
        }
        return parts.joined(separator: "/")
    }

    static func sortKey(_ name: String) -> String { PageText.nfc(name).lowercased() }

    // MARK: - The plan

    enum Kind: Equatable { case note, collection }

    final class Node {
        let source: String
        let kind: Kind
        /// The `.md` file's path, if the page comes from one.
        let file: String?
        let sortName: String
        var parent: Node?
        var children: [Node] = []
        var id = ""
        var existing = false
        var title = ""
        var aliases: [String] = []
        var body = ""
        var props: [(name: String, value: PropValue)] = []
        var icon: String?, iconColor: String?, font: String?, width: String?
        var schema: [PropDef]?
        /// A CSV row's values, by column key.
        var rowProps: [String: PropValue]?
        var linksResolved: [String] = []
        var linksUnresolved: [String] = []
        var filesResolved: [String] = []
        var filesUnresolved: [String] = []

        init(source: String, kind: Kind, file: String?, sortName: String) {
            self.source = source
            self.kind = kind
            self.file = file
            self.sortName = sortName
        }

        var isRow: Bool { parent?.kind == .collection }
    }

    struct CSVTable {
        var path: String
        var folder: String
        var header: [String]
        var rows: [[String]]
    }

    // MARK: - Run

    func run(_ a: [String: JSONValue], dryRun: Bool) async throws -> JSONValue {
        let input = try Self.input(a)
        let parentId = try a["parentId"]?.string.map { try AgentTools.pageId($0) }
        var rootSchema: [PropDef]?
        if let parentId {
            guard let p = store.page(parentId), p.trashedAt == nil else { throw Agent.Failure(.notFound, "No page with id \(parentId).") }
            if p.kind == .collection { rootSchema = p.schema ?? [] }
        }
        let (existing, vaultTitles, registry) = try await store.pool.read { db in
            (try Self.existingSources(db), try Store.titleIndex(db), try Store.registry(db))
        }
        let plan = try Self.plan(input, existing: existing, vaultTitles: vaultTitles, rootSchema: rootSchema,
                                 types: Dictionary(registry.map { ($0.name, $0.type) }, uniquingKeysWith: { a, _ in a }))

        // Attachments first (each once), so the pages that show them have them.
        var shas: [String: String] = [:]
        for path in plan.attachments.sorted() {
            guard let bytes = input.attachments[path], let data = bytes.load() else { continue }
            if dryRun { shas[path] = Store.sha256(data); continue }
            let md = try await store.addBlob(data, mime: Self.mime(path), name: Self.last(path))
            shas[path] = BlobRef.sha(of: String(md[md.range(of: "](")!.upperBound...].dropLast()))
        }
        for n in plan.nodes where !n.existing { n.body = n.body.replacing(/\x{00}blob:([^\x{00}]+)\x{00}/) { m in
            BlobRef.source(shas[String(m.output.1)] ?? "") } }

        if !dryRun {
            let pages = plan.nodes.filter { !$0.existing }.map { n in NewPage(n, parentId: parentId, rootSchema: rootSchema) }
            try await store.write { tx in
                var keys: [String: [String]] = [:]
                var next: [String: Int] = [:]
                func key(for parent: String?) throws -> String {
                    let k = parent ?? ""
                    if keys[k] == nil {
                        let last = try Store.siblingKeys(parentId: parent, excluding: nil, db: tx.db).last?.key
                        keys[k] = FractionalIndex.sequence(after: last, count: pages.filter { $0.parentId == parent }.count)
                    }
                    let i = next[k, default: 0]
                    next[k] = i + 1
                    return keys[k]![i]
                }
                for n in pages {
                    var page = Page(id: n.id, parentId: n.parentId, sortKey: try key(for: n.parentId), kind: n.kind,
                                    body: PageText.normalizedBody(n.body), createdAt: tx.now)
                    page.props = n.props
                    page.propOrder = n.propOrder
                    page.icon = n.icon
                    page.iconColor = n.iconColor
                    page.font = n.font
                    page.width = n.width
                    if n.kind == .collection {
                        page.schema = n.schema ?? []
                        page.views = CollectionView.defaults
                    }
                    try Store.commit(&page, old: nil, tx: tx)
                }
            }
        }

        let created = plan.nodes.filter { !$0.existing }.count
        // A dry run makes no pages, so its links to them have no ids: `[[Title]]`.
        let planned = Set(plan.nodes.filter { !$0.existing }.map(\.id))
        return .object([
            "dryRun": .bool(dryRun), "created": .number(Double(created)), "skipped": .number(Double(plan.nodes.count - created)),
            "files": .array(plan.nodes.map { n in
                var o: [String: JSONValue] = [
                    "path": .string(n.source), "title": .string(n.title.isEmpty ? PageText.untitled : n.title),
                    "kind": .string(n.kind == .collection ? "collection" : "note"),
                    "parent": n.parent.map { .string($0.source) } ?? .null,
                    "props": Self.withoutPlannedIds(.object(Dictionary(n.props.map { ($0.name, $0.value.plain) }, uniquingKeysWith: { a, _ in a })
                        .merging(Self.plainRow(n)) { _, row in row }), planned: dryRun ? planned : []),
                    "links": .object(["resolved": .array(n.linksResolved.map(JSONValue.string)), "unresolved": .array(n.linksUnresolved.map(JSONValue.string))]),
                    "attachments": .object(["resolved": .array(n.filesResolved.map(JSONValue.string)), "unresolved": .array(n.filesUnresolved.map(JSONValue.string))]),
                ]
                if !dryRun || n.existing { o["id"] = .string(n.id) }
                if n.existing { o["skipped"] = .bool(true) }
                if let schema = n.schema {
                    o["columns"] = .array(schema.map { .object(["name": .string($0.name), "type": .string($0.type.rawValue), "options": .array($0.options.map(JSONValue.string))]) })
                }
                return .object(o)
            }),
        ])
    }

    /// A page to write, out of the plan.
    struct NewPage: Sendable {
        var id: String
        var parentId: String?
        var kind: PageKind
        var body: String
        var props: [String: PropValue]
        var propOrder: [String]?
        var icon: String?, iconColor: String?, font: String?, width: String?
        var schema: [PropDef]?

        init(_ n: Node, parentId root: String?, rootSchema: [PropDef]?) {
            id = n.id
            parentId = n.parent?.id ?? root
            kind = n.kind == .collection ? .collection : .note
            body = n.body
            var props: [String: PropValue] = [:]
            var order: [String] = []
            for (name, value) in n.props where props[name] == nil { props[name] = value; order.append(name) }
            let schema = n.parent?.schema ?? (n.parent == nil ? rootSchema : nil)
            self.props = Store.rekey(props, from: nil, to: schema)
            if let row = n.rowProps { self.props.merge(row) { _, csv in csv } }
            propOrder = schema == nil && !order.isEmpty ? order : nil
            self.props[Page.sourceKey] = .text(n.source)
            icon = n.icon; iconColor = n.iconColor; font = n.font; width = n.width
            self.schema = n.schema
        }
    }

    static func withoutPlannedIds(_ v: JSONValue, planned: Set<String>) -> JSONValue {
        guard !planned.isEmpty else { return v }
        switch v {
        case .string(let s):
            guard let ref = PageRef(markdown: s), planned.contains(ref.id) else { return v }
            return .string("[[\(ref.title)]]")
        case .array(let a): return .array(a.map { withoutPlannedIds($0, planned: planned) })
        case .object(let o): return .object(o.mapValues { withoutPlannedIds($0, planned: planned) })
        default: return v
        }
    }

    static func plainRow(_ n: Node) -> [String: JSONValue] {
        guard let row = n.rowProps, let schema = n.parent?.schema else { return [:] }
        var o: [String: JSONValue] = [:]
        for def in schema { if let v = row[def.key] { o[def.name] = v.plain } }
        return o
    }

    static func mime(_ path: String) -> String {
        UTType(filenameExtension: (path as NSString).pathExtension.lowercased())?.preferredMIMEType ?? "application/octet-stream"
    }

    /// Live pages an import made, by the path they came from.
    static func existingSources(_ db: Database) throws -> [String: (id: String, title: String)] {
        var out: [String: (String, String)] = [:]
        for row in try Row.fetchAll(db, sql: """
            SELECT id, title, json_extract(props, '$._source.value') AS source FROM page
            WHERE trashedAt IS NULL AND props != '{}' AND json_extract(props, '$._source.value') IS NOT NULL
            """) {
            out[row["source"]] = (row["id"], row["title"])
        }
        return out
    }

    // MARK: - Planning (no writes)

    struct Plan {
        var nodes: [Node]
        /// The attachment paths pages refer to.
        var attachments: Set<String>
    }

    static func plan(_ input: Input, existing: [String: (id: String, title: String)], vaultTitles: [String: PageRef],
                     rootSchema: [PropDef]?, types: [String: PropType]) throws -> Plan {
        // Databases: a CSV (Notion prefers `X_all.csv` over `X.csv`) and the folder of its rows.
        var csvPaths = input.texts.keys.filter { $0.lowercased().hasSuffix(".csv") }
        csvPaths = csvPaths.filter { p in !(csvPaths.contains(String(p.dropLast(4)) + "_all.csv")) }
        var tables: [String: CSVTable] = [:]   // by row folder
        for p in csvPaths.sorted() {
            let rows = CSV.parse(input.texts[p]!)
            guard let header = rows.first, !header.isEmpty else { continue }
            let stem = p.hasSuffix("_all.csv") ? String(p.dropLast(8)) : String(p.dropLast(4))
            tables[stem + "/"] = CSVTable(path: p, folder: stem + "/", header: header.map { PageText.nfc($0).trimmingCharacters(in: .whitespaces) },
                                          rows: Array(rows.dropFirst()).filter { $0.contains { !$0.isEmpty } })
        }
        let mdPaths = input.texts.keys.filter { ["md", "markdown"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
        let mdSet = Set(mdPaths)

        var nodes: [String: Node] = [:]       // by source
        var folderNodes: [String: Node] = [:] // by folder path ("a/b/")
        var collections: [String: Node] = [:] // by row folder
        var roots: [Node] = []

        func parentNode(ofDir dir: String) -> Node? {
            guard !dir.isEmpty else { return nil }
            if let c = collections[dir] { return c }
            if let f = folderNodes[dir] { return f }
            let up = Self.dir(String(dir.dropLast()))
            let name = Self.last(dir)
            // A folder note: `a/b.md` next to `a/b/`.
            for ext in ["md", "markdown"] where mdSet.contains(up + name + "." + ext) {
                let note = node(forFile: up + name + "." + ext)
                folderNodes[dir] = note
                return note
            }
            let n = Node(source: dir, kind: .note, file: nil, sortName: displayName(name, isFile: false))
            folderNodes[dir] = n
            attach(n, to: parentNode(ofDir: up))
            return n
        }
        func attach(_ n: Node, to parent: Node?) {
            n.parent = parent
            if let parent { parent.children.append(n) } else { roots.append(n) }
        }
        func node(forFile path: String) -> Node {
            if let n = nodes[path] { return n }
            let n = Node(source: path, kind: .note, file: path, sortName: displayName(last(path), isFile: true))
            nodes[path] = n
            attach(n, to: parentNode(ofDir: dir(path)))
            return n
        }

        // Collections, then every page, parents first.
        for (folder, t) in tables.sorted(by: { $0.key < $1.key }) {
            let n = Node(source: t.path, kind: .collection, file: nil, sortName: displayName(last(t.path).replacingOccurrences(of: "_all.csv", with: ".csv"), isFile: true))
            nodes[t.path] = n
            collections[folder] = n
        }
        for (folder, t) in tables.sorted(by: { $0.key < $1.key }) { attach(collections[folder]!, to: parentNode(ofDir: dir(t.path))) }
        for p in mdPaths { _ = node(forFile: p) }

        // Titles and aliases first (links need every page's), from front matter and the title line.
        for n in nodes.values where n.file != nil {
            let imported = FrontMatter.page(from: input.texts[n.file!]!, fallbackTitle: n.sortName)
            n.title = PageText.title(fromBody: PageText.normalizedBody(imported.body))
            n.aliases = imported.props.filter { ["aliases", "alias"].contains($0.name.lowercased()) }.flatMap { $0.value.strings }
        }
        for n in folderNodes.values where n.file == nil { n.title = n.sortName }

        // Collections: columns from the CSV; rows matched to the pages in their folder by title.
        for (folder, t) in tables {
            let c = collections[folder]!
            c.title = c.sortName
            let columns = Array(t.header.dropFirst())
            let schema = CSV.columns(columns, values: t.rows.map { Array($0.dropFirst()) })
            c.schema = schema
            var free = c.children.filter { $0.file != nil }
            var ordered: [Node] = []
            for (i, row) in t.rows.enumerated() {
                let name = PageText.nfc(row.first ?? "").trimmingCharacters(in: .whitespaces)
                var values: [String: PropValue] = [:]
                for (j, def) in schema.enumerated() {
                    let raw = j + 1 < row.count ? row[j + 1] : ""
                    if let v = CSV.value(raw, def) { values[def.key] = v }
                }
                let match = free.firstIndex { $0.title.lowercased() == name.lowercased() || $0.sortName.lowercased() == name.lowercased() }
                let n: Node
                if let match {
                    n = free.remove(at: match)
                    n.body = Self.strippingRowLines(input.texts[n.file!]!, columns: Set(columns))
                } else {
                    n = Node(source: "\(t.path)#\(i + 1)", kind: .note, file: nil, sortName: name)
                    n.title = name
                    n.body = name.isEmpty ? "" : "# \(name)\n"
                    n.parent = c
                    nodes[n.source] = n
                }
                n.rowProps = values
                ordered.append(n)
            }
            c.children = ordered + free.sorted { (sortKey($0.sortName), $0.source) < (sortKey($1.sortName), $1.source) }
        }

        // Order: siblings by name, rows in CSV order; ids for new pages, existing ones reused.
        var order: [Node] = []
        func visit(_ list: [Node], sorted: Bool) {
            let list = sorted ? list.sorted { (sortKey($0.sortName), $0.source) < (sortKey($1.sortName), $1.source) } : list
            for n in list {
                order.append(n)
                visit(n.children, sorted: n.kind != .collection)
            }
        }
        visit(roots, sorted: true)
        var stamp = Date()
        for n in order {
            if let e = existing[n.source] {
                n.id = e.id
                n.existing = true
                n.title = e.title
            } else {
                n.id = PageID.make(now: stamp)
                stamp = stamp.addingTimeInterval(0.001)
            }
        }

        // Link targets.
        var byPath: [String: Node] = [:]
        var byName: [String: Node] = [:]
        var byTitle: [String: Node] = [:]
        var byNotionId: [String: Node] = [:]
        for n in order {
            if let f = n.file {
                byPath[f.lowercased()] = n
                byPath[(f as NSString).deletingPathExtension.lowercased()] = n
                if byName[n.sortName.lowercased()] == nil { byName[n.sortName.lowercased()] = n }
            } else if n.kind == .collection {
                byPath[n.source.lowercased()] = n
            }
            if let id = notionId(n.source) { byNotionId[id] = n }
        }
        for n in order where !n.title.isEmpty {
            if byTitle[n.title.lowercased()] == nil { byTitle[n.title.lowercased()] = n }
        }
        for n in order { for a in n.aliases where byTitle[a.lowercased()] == nil { byTitle[a.lowercased()] = n } }
        var filesByPath: [String: String] = [:]
        var filesByName: [String: String] = [:]
        for p in input.attachments.keys.sorted() {
            filesByPath[p.lowercased()] = p
            if filesByName[last(p).lowercased()] == nil { filesByName[last(p).lowercased()] = p }
        }

        var used = Set<String>()
        for n in order where !n.existing {
            let resolver = Resolver(node: n, byPath: byPath, byName: byName, byTitle: byTitle, byNotionId: byNotionId, vault: vaultTitles,
                                    filesByPath: filesByPath, filesByName: filesByName, sizes: input.attachments.mapValues(\.size))
            if let file = n.file {
                let schema = n.parent?.schema ?? (n.parent == nil ? rootSchema : nil)
                var colTypes: [String: PropType] = [:]
                if let schema { for def in schema { colTypes[def.name] = def.type } }
                let text = n.rowProps != nil ? n.body : input.texts[file]!
                let imported = FrontMatter.page(from: text, fallbackTitle: n.sortName, types: schema != nil ? colTypes : types) { title in
                    resolver.page(title).map { PageRef(id: $0.id, title: $0.title) }
                }
                n.props = imported.props
                n.icon = imported.icon
                n.iconColor = imported.iconColor
                n.font = imported.font
                n.width = imported.width
                n.body = resolver.rewrite(imported.body)
            } else if n.body.isEmpty {
                n.body = n.title.isEmpty ? "" : "# \(n.title)\n"
            }
            n.linksResolved = resolver.resolved
            n.linksUnresolved = resolver.unresolved
            n.filesResolved = resolver.filesResolved
            n.filesUnresolved = resolver.filesUnresolved
            used.formUnion(resolver.filesResolved)
        }
        return Plan(nodes: order, attachments: used)
    }

    /// A Notion row page without the `Column: value` lines Notion writes
    /// under its title (the CSV has them), and the blank line after them.
    static func strippingRowLines(_ text: String, columns: Set<String>) -> String {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.hasPrefix("#") else { return text }
        var i = 1
        while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
        let start = i
        while i < lines.count, let colon = lines[i].range(of: ": "), columns.contains(PageText.nfc(String(lines[i][..<colon.lowerBound]))) { i += 1 }
        guard i > start else { return text }
        if i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
        lines.removeSubrange(start..<i)
        return lines.joined(separator: "\n")
    }

    // MARK: - Links

    final class Resolver {
        let node: Node
        let byPath: [String: Node], byName: [String: Node], byTitle: [String: Node], byNotionId: [String: Node]
        let vault: [String: PageRef]
        let filesByPath: [String: String], filesByName: [String: String]
        let sizes: [String: Int]
        var resolved: [String] = []
        var unresolved: [String] = []
        var filesResolved: [String] = []
        var filesUnresolved: [String] = []

        init(node: Node, byPath: [String: Node], byName: [String: Node], byTitle: [String: Node], byNotionId: [String: Node],
             vault: [String: PageRef], filesByPath: [String: String], filesByName: [String: String], sizes: [String: Int]) {
            self.node = node
            self.byPath = byPath; self.byName = byName; self.byTitle = byTitle; self.byNotionId = byNotionId
            self.vault = vault
            self.filesByPath = filesByPath; self.filesByName = filesByName
            self.sizes = sizes
        }

        var folder: String { node.file.map(AgentImport.dir) ?? AgentImport.dir(node.source) }

        /// A page a wiki link names: a path (from the root, then this file's
        /// folder), a file name, an imported title or alias, a page the vault has.
        func page(_ target: String) -> (id: String, title: String)? {
            let t = PageText.nfc(target).trimmingCharacters(in: .whitespaces)
            let k = t.lowercased()
            for p in [k, AgentImport.join(folder, t)?.lowercased()].compactMap({ $0 }) {
                if let n = byPath[p] ?? byPath[p + ".md"] { return (n.id, n.title) }
            }
            if let n = byName[AgentImport.last(k)] ?? byTitle[k] { return (n.id, n.title) }
            if let r = vault[k] { return (r.id, r.title) }
            return nil
        }

        /// A page a relative markdown link names (`a%20b.md`, Notion's `Title <id>.md`).
        func linkedPage(_ dest: String) -> (id: String, title: String)? {
            let path = dest.removingPercentEncoding ?? dest
            if let j = AgentImport.join(folder, path)?.lowercased(), let n = byPath[j] { return (n.id, n.title) }
            if let n = byPath[path.lowercased()] { return (n.id, n.title) }
            if let id = AgentImport.notionId(path), let n = byNotionId[id] { return (n.id, n.title) }
            return nil
        }

        func file(_ ref: String) -> String? {
            let r = PageText.nfc(ref.removingPercentEncoding ?? ref)
            let hit = AgentImport.join(folder, r).flatMap { filesByPath[$0.lowercased()] } ?? filesByPath[r.lowercased()]
                ?? filesByName[AgentImport.last(r).lowercased()]
            guard let hit, (sizes[hit] ?? 0) <= AgentImport.attachmentLimit else { return nil }
            return hit
        }

        func note(_ list: inout [String], _ s: String) { if !list.contains(s) { list.append(s) } }

        /// The body with its links and embeds rewritten; code blocks and
        /// code spans as they are.
        func rewrite(_ body: String) -> String {
            var out: [String] = []
            var fence: String?
            for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
                let trimmed = line.drop { $0 == " " }
                if let f = fence {
                    if trimmed.hasPrefix(f) { fence = nil }
                    out.append(String(line))
                    continue
                }
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    fence = String(trimmed.prefix(3))
                    out.append(String(line))
                    continue
                }
                out.append(rewriteLine(String(line)))
            }
            return out.joined(separator: "\n")
        }

        private func rewriteLine(_ line: String) -> String {
            // Outside code spans only.
            var result = ""
            var rest = Substring(line)
            while let tick = rest.firstIndex(of: "`") {
                result += rewriteText(String(rest[..<tick]))
                let run = rest[tick...].prefix { $0 == "`" }
                let after = rest[run.endIndex...]
                if let close = after.range(of: String(run)) {
                    result += rest[tick..<close.upperBound]
                    rest = rest[close.upperBound...]
                } else {
                    result += rest[tick...]
                    rest = ""
                }
            }
            return result + rewriteText(String(rest))
        }

        nonisolated(unsafe) static let pattern = /(!?)\[\[([^\[\]\n]+?)\]\]|(!?)\[([^\[\]\n]*)\]\(([^()\n]+?)\)/

        private func rewriteText(_ text: String) -> String {
            text.replacing(Self.pattern) { m in
                let whole = String(m.output.0)
                if let inner = m.output.2 {
                    return wiki(String(inner).replacingOccurrences(of: "\\|", with: "|"), embed: !(m.output.1 ?? "").isEmpty) ?? whole
                }
                return markdownLink(label: String(m.output.4 ?? ""), dest: String(m.output.5 ?? ""), image: !(m.output.3 ?? "").isEmpty) ?? whole
            }
        }

        /// `[[target#heading|label]]` and `![[…]]`.
        private func wiki(_ inner: String, embed: Bool) -> String? {
            if inner.contains("|p:") { return nil }   // already a bit link
            var target = inner
            var label: String?
            if let bar = inner.firstIndex(of: "|") {
                target = String(inner[..<bar])
                label = String(inner[inner.index(after: bar)...]).trimmingCharacters(in: .whitespaces)
            }
            var heading: String?
            if let hash = target.firstIndex(of: "#") {
                heading = String(target[target.index(after: hash)...]).trimmingCharacters(in: .whitespaces)
                target = String(target[..<hash])
            }
            if let caret = target.firstIndex(of: "^") { target = String(target[..<caret]) }
            if let h = heading, h.hasPrefix("^") { heading = nil }
            target = target.trimmingCharacters(in: .whitespaces)
            if heading?.isEmpty == true { heading = nil }

            let ext = (target as NSString).pathExtension.lowercased()
            if !ext.isEmpty, !["md", "markdown", "csv"].contains(ext) {
                // A file: an attachment, its label a width (`|200`, `|200x100`).
                guard let path = file(target) else { note(&filesUnresolved, target); return nil }
                note(&filesResolved, path)
                let width = label.flatMap { $0.wholeMatch(of: /\d+(x\d+)?/) != nil ? $0 : nil }
                return "![\(Self.clean(AgentImport.last(path)))\(width.map { "|" + $0 } ?? "")](\u{0}blob:\(path)\u{0})"
            }
            if target.isEmpty {
                // `[[#Heading]]`: this page.
                guard let heading else { return nil }
                note(&resolved, "#" + heading)
                return label.map { "[[\(Self.clean($0))|p:\(node.id)#\(PageLink.cleanHeading(heading))]]" }
                    ?? PageLink.markdown(id: node.id, title: nil, heading: heading)
            }
            guard let page = page(target) else { note(&unresolved, target); return nil }
            note(&resolved, target)
            if embed { return "!" + PageLink.markdown(id: page.id, title: page.title) }
            if let heading {
                return label.map { "[[\(Self.clean($0))|p:\(page.id)#\(PageLink.cleanHeading(heading))]]" }
                    ?? PageLink.markdown(id: page.id, title: page.title, heading: heading)
            }
            return PageLink.markdown(id: page.id, title: label ?? page.title)
        }

        /// `[label](dest)` to a `.md` or `.csv` file, `![alt](file)`.
        private func markdownLink(label: String, dest raw: String, image: Bool) -> String? {
            var dest = raw.trimmingCharacters(in: .whitespaces)
            if dest.hasPrefix("<"), dest.hasSuffix(">") { dest = String(dest.dropFirst().dropLast()) }
            // A title after the address (`a.png "Title"`) isn't part of it.
            if let sp = dest.range(of: " \""), dest.hasSuffix("\"") { dest = String(dest[..<sp.lowerBound]) }
            if dest.contains("://") || dest.hasPrefix("mailto:") || dest.hasPrefix("#") || dest.hasPrefix("blob:") { return nil }
            if let hash = dest.firstIndex(of: "#") { dest = String(dest[..<hash]) }
            let ext = ((dest.removingPercentEncoding ?? dest) as NSString).pathExtension.lowercased()
            if ["md", "markdown", "csv"].contains(ext) {
                guard let page = linkedPage(dest) else { note(&unresolved, dest.removingPercentEncoding ?? dest); return nil }
                note(&resolved, dest.removingPercentEncoding ?? dest)
                return (image ? "!" : "") + PageLink.markdown(id: page.id, title: label.isEmpty ? page.title : label)
            }
            guard image else { return nil }
            guard let path = file(dest) else { note(&filesUnresolved, dest.removingPercentEncoding ?? dest); return nil }
            note(&filesResolved, path)
            return "![\(Self.clean(label.isEmpty ? AgentImport.last(path) : label))](\u{0}blob:\(path)\u{0})"
        }

        static func clean(_ s: String) -> String {
            s.replacingOccurrences(of: "]", with: ")").replacingOccurrences(of: "\n", with: " ")
        }
    }
}

// MARK: - CSV (a Notion database)

enum CSV {
    /// RFC 4180: quoted fields with `""`, CRLF or LF, a BOM.
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var chars = text.hasPrefix("\u{FEFF}") ? Substring(text.dropFirst()) : Substring(text)
        while let c = chars.first {
            chars = chars.dropFirst()
            if quoted {
                if c == "\"" {
                    if chars.first == "\"" { field.append("\""); chars = chars.dropFirst() } else { quoted = false }
                } else { field.append(c) }
                continue
            }
            switch c {
            case "\"": quoted = true
            case ",": row.append(field); field = ""
            case "\n", "\r\n", "\r":
                row.append(field); field = ""
                rows.append(row); row = []
            default: field.append(c)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// Columns typed by their values: all numbers a number, all dates a date,
    /// all Yes/No a checkbox, all web addresses a URL; a column named Tags, or
    /// with comma lists that repeat, a multi-select; repeated short values a
    /// select (options in first-seen order); else text.
    static func columns(_ names: [String], values: [[String]]) -> [PropDef] {
        names.enumerated().map { i, name in
            let column = values.map { i < $0.count ? $0[i].trimmingCharacters(in: .whitespaces) : "" }.filter { !$0.isEmpty }
            return PropDef(name: name, type: type(name, column), options: [])
        }.enumerated().map { i, def in
            var def = def
            if def.type.hasOptions {
                let column = values.map { i < $0.count ? $0[i] : "" }
                var seen: [String] = []
                for v in column { for o in pieces(v, def.type) where !seen.contains(o) { seen.append(o) } }
                def.options = seen
            }
            return def
        }
    }

    static func type(_ name: String, _ values: [String]) -> PropType {
        if PageTags.isTagsProperty(name) { return .multiSelect }
        guard !values.isEmpty else { return .text }
        if values.allSatisfy({ Double($0.replacingOccurrences(of: ",", with: "")) != nil && !$0.contains(", ") }) { return .number }
        if values.allSatisfy({ date($0) != nil }) { return .date }
        if values.allSatisfy({ ["yes", "no", "true", "false"].contains($0.lowercased()) }) { return .checkbox }
        if values.allSatisfy({ ($0.hasPrefix("https://") || $0.hasPrefix("http://")) && !$0.contains(" ") }) { return .url }
        let short = values.allSatisfy { $0.count <= 40 }
        if short, values.contains(where: { $0.contains(", ") }) {
            let all = values.flatMap { pieces($0, .multiSelect) }
            if Set(all).count < all.count { return .multiSelect }
        }
        if short, !values.contains(where: { $0.contains(", ") }), Set(values).count < values.count { return .select }
        return .text
    }

    static func pieces(_ v: String, _ type: PropType) -> [String] {
        let t = PageText.nfc(v).trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        return type == .multiSelect ? t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : [t]
    }

    static func value(_ raw: String, _ def: PropDef) -> PropValue? {
        let t = PageText.nfc(raw).trimmingCharacters(in: .whitespaces)
        switch def.type {
        case .checkbox: return .checkbox(["yes", "true"].contains(t.lowercased()))
        case _ where t.isEmpty: return nil
        case .number: return Double(t.replacingOccurrences(of: ",", with: "")).map { .number($0) }
        case .date: return date(t).map { .date($0) }
        case .multiSelect: return .multi(pieces(t, .multiSelect))
        case .select: return .select(t)
        case .url: return .url(t)
        default: return .text(t)
        }
    }

    /// An ISO day, `2026/11/03`, or Notion's `November 3, 2026` (a time after it is dropped).
    static func date(_ s: String) -> String? {
        if LineParser.isISODate(String(s.prefix(10))), s.count == 10 || s.dropFirst(10).first == "T" || s.dropFirst(10).first == " " { return String(s.prefix(10)) }
        if let m = s.wholeMatch(of: /(\d{4})\/(\d{1,2})\/(\d{1,2})/) {
            return DailyNotes.iso(year: Int(m.output.1)!, month: Int(m.output.2)!, day: Int(m.output.3)!)
        }
        let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        if let m = s.wholeMatch(of: /([A-Za-z]+) (\d{1,2}), (\d{4})(?: \d{1,2}:\d{2}(?: ?[AP]M)?)?(?: \(.*\))?/),
           let month = months.firstIndex(where: { $0.hasPrefix(m.output.1.lowercased()) && m.output.1.count >= 3 }) {
            return DailyNotes.iso(year: Int(m.output.3)!, month: month + 1, day: Int(m.output.2)!)
        }
        return nil
    }
}
