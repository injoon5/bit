import Foundation
import GRDB
import Synchronization

/// The agent tools (M8, research/m8/plan.md) on a store: JSON arguments in,
/// JSON results out, or an `Agent.Failure`. The one implementation the Mac
/// app's socket and the `bit` tool's offline reads both call.
///
/// Writes go through the store as the agent (`Store.agent`): ops with the
/// device id `agent-<name>`, a revision (reason `agent`) before a body
/// changes. A whole-body replace with `baseUpdated` is merged per paragraph
/// (M1-8) with the body the agent read at that time, so it never overwrites
/// what you typed since.
public final class AgentTools: Sendable {
    public let store: Store
    /// Opened read-only (the database without the app): writes are refused.
    public let readOnly: Bool

    /// Bodies this instance handed out or wrote, by `id@updated`: the base
    /// of a later merge (`update_page` with `baseUpdated`).
    private let bases = Mutex<[String: String]>([:])
    private let baseOrder = Mutex<[String]>([])
    private static let baseLimit = 400

    public init(store: Store, readOnly: Bool = false) {
        self.store = store
        self.readOnly = readOnly
    }

    /// Runs one tool. `agent` names the caller (required for writes).
    public func call(_ name: String, _ arguments: JSONValue, agent: String?) async throws(Agent.Failure) -> JSONValue {
        guard let tool = Agent.tool(name) else { throw .init(.invalid, "No tool named “\(name)”.") }
        let args = arguments.object ?? [:]
        guard arguments.object != nil || arguments.isNull else { throw .init(.invalid, "Arguments must be an object.") }
        let dryRun = name == "import" && args["dryRun"]?.bool == true
        if tool.writes && !dryRun {
            if readOnly { throw .init(.readOnly, "bit isn't running, so this store is read-only.") }
            guard agent.flatMap(Agent.cleanName) != nil else { throw .init(.invalid, "Name the agent (`--agent <name>`) to write.") }
        }
        let who = agent.flatMap(Agent.cleanName)
        do {
            return try await Store.$agent.withValue(who) {
                try await self.run(name, args, dryRun: dryRun)
            }
        } catch let f as Agent.Failure {
            throw f
        } catch StoreError.notFound {
            throw .init(.notFound, "No such page.")
        } catch {
            throw .init(.invalid, "\(error)")
        }
    }

    private func run(_ name: String, _ a: [String: JSONValue], dryRun: Bool) async throws -> JSONValue {
        switch name {
        case "search": return search(a)
        case "read_page": return try readPage(a)
        case "list_tree": return try listTree(a)
        case "create_page": return try await createPage(a)
        case "update_page": return try await updatePage(a)
        case "set_property": return try await setProperty(a)
        case "query_collection": return try queryCollection(a)
        case "append_daily": return try await appendDaily(a)
        case "list_tags": return .array(store.allTags().map { .object(["tag": .string($0.tag), "count": .number(Double($0.count))]) })
        case "import": return try await AgentImport(store: store).run(a, dryRun: dryRun)
        case "export": return try export(a)
        default: throw Agent.Failure(.invalid, "No tool named “\(name)”.")
        }
    }

    // MARK: - Reads

    private func search(_ a: [String: JSONValue]) -> JSONValue {
        let query = a["query"]?.string ?? ""
        let limit = max(1, min(200, a["limit"]?.int ?? 20))
        return .array(store.search(query, limit: limit).map { r in
            .object(["id": .string(r.summary.id), "title": .string(r.summary.displayTitle), "path": .string(path(r.summary.id)),
                     "snippet": .string(r.snippet), "kind": .string(r.summary.kind.rawValue),
                     "updated": store.page(r.summary.id).map { .string(Agent.timestamp($0.updatedAt)) } ?? .null])
        })
    }

    private func readPage(_ a: [String: JSONValue]) throws -> JSONValue {
        let page = try resolve(a)
        let json = a["format"]?.string == "json"
        remember(page)
        var o = describe(page)
        o["body"] = .string(page.body)
        if !json {
            let parent = page.parentId.flatMap(store.page)
            o["markdown"] = .string(MarkdownExporter.frontMatter(page, schema: parent?.kind == .collection ? (parent?.schema ?? []) : nil,
                                                                  titles: { [store] in store.summary($0)?.title }) + page.body)
        }
        return .object(o)
    }

    private func listTree(_ a: [String: JSONValue]) throws -> JSONValue {
        let parent = try a["parentId"]?.string.map { try live(Self.pageId($0)) }
        let depth = max(1, min(5, a["depth"]?.int ?? 1))
        let all = store.summaries()
        var children: [String?: [PageSummary]] = [:]
        for s in all where s.kind == .note || s.kind == .collection { children[s.parentId, default: []].append(s) }
        let collections = Set(all.filter { $0.kind == .collection }.map(\.id))
        func level(_ id: String?, _ d: Int) -> JSONValue {
            .array((children[id] ?? []).map { s in
                var o: [String: JSONValue] = ["id": .string(s.id), "title": .string(s.displayTitle), "kind": .string(s.kind.rawValue)]
                if collections.contains(s.id) {
                    // Rows stay out of the tree (M4-22): a count instead.
                    o["rows"] = .number(Double(children[s.id]?.count ?? 0))
                } else if d < depth, let kids = children[s.id], !kids.isEmpty {
                    o["children"] = level(s.id, d + 1)
                }
                return .object(o)
            })
        }
        if let parent, parent.kind == .collection { throw Agent.Failure(.invalid, "A collection's rows: use query_collection.") }
        return level(parent?.id, 1)
    }

    private func queryCollection(_ a: [String: JSONValue]) throws -> JSONValue {
        let page = try live(try Self.pageId(a["id"]?.string ?? ""))
        guard page.kind == .collection else { throw Agent.Failure(.invalid, "“\(page.displayTitle)” isn't a collection.") }
        let schema = page.schema ?? []
        let views = CollectionView.complete(page.views)
        var view: CollectionView
        if a["filters"] != nil || a["sort"] != nil {
            view = CollectionView(kind: .table)
            for f in a["filters"]?.array ?? [] {
                guard let prop = f["property"]?.string ?? f["key"]?.string, let opName = f["op"]?.string,
                      let op = CollectionView.Filter.Op(rawValue: opName) else { throw Agent.Failure(.invalid, "A filter is {property, op, value?}.") }
                view.filters.append(.init(key: try columnKey(prop, schema), op: op, value: f["value"].flatMap { $0.string ?? $0.double.map(PropValue.format) }))
            }
            if let m = a["match"]?.string.flatMap(CollectionView.Match.init(rawValue:)) { view.match = m }
            if let s = a["sort"], let prop = s["property"]?.string {
                view.sort = .init(key: try columnKey(prop, schema), descending: s["descending"]?.bool ?? false)
            }
        } else if let name = a["view"]?.string {
            guard let v = views.first(where: { $0.id == name }) ?? views.first(where: { $0.title.lowercased() == name.lowercased() })
            else { throw Agent.Failure(.notFound, "No view “\(name)”; views: \(views.map(\.title).joined(separator: ", ")).") }
            view = v
        } else {
            view = views.first ?? CollectionView(kind: .table)
        }
        let rows = CollectionQuery.apply(view, schema: schema, rows: store.collectionRows(page.id))
        return .object(["columns": columns(schema), "view": .string(view.title),
                        "rows": .array(rows.map { row in
                            var props: [String: JSONValue] = [:]
                            for def in schema { if let v = row.value(def) { props[def.name] = v.plain } }
                            return .object(["id": .string(row.id), "title": .string(row.displayTitle), "props": .object(props)])
                        })])
    }

    private func export(_ a: [String: JSONValue]) throws -> JSONValue {
        let rootId = try a["id"]?.string.map { try live(Self.pageId($0)).id }
        let name = MarkdownExporter.fileName(rootId.flatMap { store.summary($0)?.displayTitle } ?? "bit \(DailyNotes.today())")
        let files = MarkdownExporter.files(for: store.pagesForExport(), rootId: rootId)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bit-export-\(UUID().uuidString)")
        let folder = base.appendingPathComponent(name)
        try MarkdownExporter.write(files, to: folder)
        let zip = try MarkdownExporter.zip(folder, to: base.appendingPathComponent("\(name).zip"))
        try? FileManager.default.removeItem(at: folder)
        return .object(["path": .string(zip.path), "files": .number(Double(files.count))])
    }

    // MARK: - Writes

    private func createPage(_ a: [String: JSONValue]) async throws -> JSONValue {
        let parentId = try a["parentId"]?.string.map { try live(Self.pageId($0)).id }
        let collection = a["kind"]?.string == "collection"
        if let k = a["kind"]?.string, k != "note", k != "collection" { throw Agent.Failure(.invalid, "kind is note or collection.") }
        var page: Page
        if let markdown = a["markdown"]?.string {
            page = try await store.importMarkdown(markdown, fileName: a["title"]?.string, parentId: parentId)
            if collection { try await store.setCollection(page.id, true) }
        } else if let title = a["title"]?.string {
            page = collection ? try await store.createCollection(title: title, parentId: parentId)
                              : try await store.createPage(title: title, parentId: parentId)
        } else {
            throw Agent.Failure(.invalid, "Give a title or markdown.")
        }
        page = store.page(page.id) ?? page
        remember(page)
        return .object(["id": .string(page.id), "title": .string(page.displayTitle), "updated": .string(Agent.timestamp(page.updatedAt))])
    }

    private func updatePage(_ a: [String: JSONValue]) async throws -> JSONValue {
        let id = try live(try Self.pageId(a["id"]?.string ?? "")).id
        let given = ["body", "append", "replace"].filter { a[$0] != nil }
        guard given.count == 1 else { throw Agent.Failure(.invalid, "Give one of body, append or replace.") }
        let baseUpdated = a["baseUpdated"]?.string
        if let b = baseUpdated, Agent.date(fromTimestamp: b) == nil { throw Agent.Failure(.invalid, "baseUpdated is the `updated` read_page returned.") }
        let baseMs = baseUpdated.flatMap(Agent.date(fromTimestamp:)).map(Agent.milliseconds)
        let base: String? = baseMs.flatMap { ms in bases.withLock { $0[Self.baseKey(id, ms)] } }
        let body = a["body"]?.string
        let append = a["append"]?.string
        let find = a["replace"]?["find"]?.string, with = a["replace"]?["with"]?.string
        if a["replace"] != nil, find == nil || with == nil || find!.isEmpty { throw Agent.Failure(.invalid, "replace is {find, with}.") }
        if given == ["body"], body == nil { throw Agent.Failure(.invalid, "body is a string.") }
        if given == ["append"], append == nil { throw Agent.Failure(.invalid, "append is a string.") }

        let outcome = Outcome()
        let page = try await store.modify(id) { page, tx in
            if let body {
                let new = Self.droppingOwnFrontMatter(body, id: page.id)
                if let baseUpdated, let baseMs, Agent.milliseconds(page.updatedAt) != baseMs {
                    // Changed since the agent read it: merge, yours winning a conflict (M1-8).
                    guard let base else {
                        throw Agent.Failure(.conflict, "The page changed since \(baseUpdated) (now \(Agent.timestamp(page.updatedAt))); read it again.")
                    }
                    let merge = ParagraphMerge.merge(base: base, local: page.body, remote: PageText.normalizedBody(new), winner: .local)
                    if merge.conflicts > 0 {
                        try Store.keepRevision(pageId: page.id, body: PageText.normalizedBody(new), reason: .conflict, device: tx.device, tx: tx)
                    }
                    outcome.value.withLock { $0 = (true, merge.conflicts) }
                    page.setBody(merge.text, now: tx.now)
                } else {
                    page.setBody(new, now: tx.now)
                }
            } else if let append {
                page.setBody(Self.appending(append, to: page.body), now: tx.now)
            } else if let find, let with {
                guard let r = page.body.range(of: find) else { throw Agent.Failure(.notFound, "“\(find)” isn't in the page.") }
                page.setBody(page.body.replacingCharacters(in: r, with: with), now: tx.now)
            }
        }
        remember(page)
        let o = outcome.value.withLock { $0 }
        var result: [String: JSONValue] = ["id": .string(page.id), "updated": .string(Agent.timestamp(page.updatedAt)), "merged": .bool(o.merged)]
        if o.conflicts > 0 { result["conflicts"] = .number(Double(o.conflicts)) }
        return .object(result)
    }

    private func setProperty(_ a: [String: JSONValue]) async throws -> JSONValue {
        let page = try live(try Self.pageId(a["id"]?.string ?? ""))
        guard let name = a["name"]?.string?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { throw Agent.Failure(.invalid, "name is the property's name.") }
        guard !Page.isHidden(name) else { throw Agent.Failure(.invalid, "“\(name)” is reserved.") }
        guard let raw = a["value"] else { throw Agent.Failure(.invalid, "value is required (null removes).") }
        let parent = page.parentId.flatMap(store.page)
        let schema = parent?.kind == .collection ? (parent?.schema ?? []) : nil
        let key: String
        var type: PropType?
        if let schema {
            guard let def = schema.first(where: { $0.name.lowercased() == name.lowercased() }) else {
                throw Agent.Failure(.invalid, "“\(parent!.displayTitle)” has no column “\(name)”; columns: \(schema.map(\.name).joined(separator: ", ")).")
            }
            key = def.key
            type = def.type
        } else {
            key = page.props.keys.first { $0.lowercased() == name.lowercased() } ?? name
            type = page.props[key]?.type ?? store.propertyRegistry().first { $0.name.lowercased() == name.lowercased() }?.type
        }
        let value: PropValue? = raw.isNull ? nil : try typed(raw, as: type)
        let loose = schema == nil
        let updated = try await store.modify(page.id) { p, _ in
            if let value {
                if loose, p.props[key] == nil, p.propOrder != nil || !p.props.isEmpty { p.propOrder = p.orderedPropKeys() + [key] }
                p.props[key] = value
            } else {
                p.props.removeValue(forKey: key)
                if let order = p.propOrder { p.propOrder = order.filter { $0 != key } }
            }
        }
        return .object(["id": .string(updated.id), "props": props(updated)])
    }

    private func appendDaily(_ a: [String: JSONValue]) async throws -> JSONValue {
        guard let text = a["text"]?.string, !text.isEmpty else { throw Agent.Failure(.invalid, "text is the lines to add.") }
        let iso = a["date"]?.string ?? DailyNotes.today()
        guard LineParser.isISODate(iso) else { throw Agent.Failure(.invalid, "date is ISO, like 2026-12-03.") }
        let day = try await store.dailyPage(iso)
        let page = try await store.modify(day.id) { page, tx in page.setBody(Self.appending(text, to: page.body), now: tx.now) }
        remember(page)
        return .object(["id": .string(page.id), "date": .string(iso), "updated": .string(Agent.timestamp(page.updatedAt))])
    }

    // MARK: - Pieces

    /// A page by `id`, or by `title` (or alias); trashed pages don't count.
    private func resolve(_ a: [String: JSONValue]) throws -> Page {
        if let id = a["id"]?.string { return try live(Self.pageId(id)) }
        guard let title = a["title"]?.string.map({ PageText.nfc($0).trimmingCharacters(in: .whitespaces) }), !title.isEmpty else {
            throw Agent.Failure(.invalid, "Give an id or a title.")
        }
        let key = title.lowercased()
        let aliases = store.aliases()
        let matches = store.summaries().filter { s in
            s.kind != .template && (s.title.lowercased() == key || s.dailyDate == title || aliases[s.id]?.contains { $0.lowercased() == key } == true)
        }
        guard !matches.isEmpty else { throw Agent.Failure(.notFound, "No page titled “\(title)”.") }
        // An exact title beats an alias.
        let exact = matches.filter { $0.title.lowercased() == key || $0.dailyDate == title }
        let pick = exact.count == 1 ? exact : matches
        guard pick.count == 1 else {
            throw Agent.Failure(.ambiguous, "\(pick.count) pages are titled “\(title)”; pass an id.",
                                candidates: pick.map { .object(["id": .string($0.id), "title": .string($0.displayTitle), "path": .string(path($0.id))]) })
        }
        return try live(pick[0].id)
    }

    private func live(_ id: String) throws -> Page {
        guard let p = store.page(id), p.trashedAt == nil else { throw Agent.Failure(.notFound, "No page with id \(id).") }
        return p
    }

    /// An id as given: plain, `p:id`, or a whole `[[Title|p:id]]` link.
    static func pageId(_ s: String) throws -> String {
        let t = s.trimmingCharacters(in: .whitespaces)
        if let ref = PageRef(markdown: t) { return ref.id }
        if t.hasPrefix("p:") { return String(t.dropFirst(2)) }
        guard !t.isEmpty else { throw Agent.Failure(.invalid, "id is a page id.") }
        return t
    }

    private func path(_ id: String) -> String {
        (store.ancestors(of: id) + [store.summary(id)].compactMap { $0 }).map(\.displayTitle).joined(separator: " › ")
    }

    private func describe(_ page: Page) -> [String: JSONValue] {
        var o: [String: JSONValue] = [
            "id": .string(page.id), "title": .string(page.displayTitle), "path": .string(path(page.id)), "kind": .string(page.kind.rawValue),
            "parentId": page.parentId.map(JSONValue.string) ?? .null, "props": props(page), "updated": .string(Agent.timestamp(page.updatedAt)),
        ]
        if let d = page.dailyDate { o["date"] = .string(d) }
        if page.kind == .collection {
            o["columns"] = columns(page.schema ?? [])
            o["views"] = .array(CollectionView.complete(page.views).map { .object(["id": .string($0.id), "name": .string($0.title), "kind": .string($0.kind.rawValue)]) })
        }
        return o
    }

    /// Properties by name (a row's by its columns' names), plain values.
    private func props(_ page: Page) -> JSONValue {
        let parent = page.parentId.flatMap(store.page)
        let schema = parent?.kind == .collection ? (parent?.schema ?? []) : nil
        var o: [String: JSONValue] = [:]
        for (def, value) in page.propertyRows(schema: schema) { if let value { o[def.name] = value.plain } }
        return .object(o)
    }

    private func columns(_ schema: [PropDef]) -> JSONValue {
        .array(schema.map { def in
            var o: [String: JSONValue] = ["name": .string(def.name), "type": .string(def.type.rawValue)]
            if def.type.hasOptions { o["options"] = .array(def.options.map(JSONValue.string)) }
            return .object(o)
        })
    }

    private func columnKey(_ name: String, _ schema: [PropDef]) throws -> String {
        if ["title", "created", "updated"].contains(name.lowercased()) { return name.lowercased() }
        guard let def = schema.first(where: { $0.name.lowercased() == name.lowercased() || $0.key == name }) else {
            throw Agent.Failure(.invalid, "No column “\(name)”; columns: \(schema.map(\.name).joined(separator: ", ")).")
        }
        return def.key
    }

    /// A plain JSON value as a property of `type` (nil: inferred from the value).
    private func typed(_ raw: JSONValue, as type: PropType?) throws -> PropValue {
        func refs(_ strings: [String]) -> [PageRef] {
            strings.compactMap { s in
                if let r = PageRef(markdown: s) { return r }
                let k = s.lowercased()
                return store.summaries().first { $0.title.lowercased() == k }.map { PageRef(id: $0.id, title: $0.title) }
            }
        }
        let inferred: PropValue
        switch raw {
        case .bool(let b): inferred = .checkbox(b)
        case .number(let n): inferred = .number(n)
        case .array(let items):
            let strings = items.compactMap { $0.string ?? $0.double.map(PropValue.format) }
            let links = refs(strings)
            inferred = !strings.isEmpty && strings.allSatisfy({ PageRef(markdown: $0) != nil }) ? .pages(links) : .multi(strings)
        case .string(let s):
            if LineParser.isISODate(s) { inferred = .date(s) }
            else if (s.hasPrefix("https://") || s.hasPrefix("http://")) && !s.contains(" ") { inferred = .url(s) }
            else if let r = PageRef(markdown: s) { inferred = .pages([r]) }
            else { inferred = .text(PageText.nfc(s)) }
        default: throw Agent.Failure(.invalid, "A value is a string, number, boolean or list.")
        }
        guard let type, type != inferred.type else { return inferred }
        switch (type, raw) {
        case (.page, _):
            let strings = raw.array?.compactMap(\.string) ?? [raw.string ?? ""]
            let links = strings.flatMap { s in PageRef.all(in: s).isEmpty ? [s] : PageRef.all(in: s).map(\.markdown) }
            let found = refs(links)
            guard found.count == links.count, !found.isEmpty else { throw Agent.Failure(.notFound, "No page titled “\(strings.joined(separator: ", "))”.") }
            return .pages(found)
        case (_, .string(let s)):
            switch PropValue.parse(s, as: type) {
            case .value(let v): return v
            case .empty: return .empty(type)
            case .invalid: throw Agent.Failure(.invalid, "“\(s)” isn't a \(type.title.lowercased()).")
            }
        default:
            let v = inferred.coerced(to: type)
            if v.value == .null, inferred.value != .null { throw Agent.Failure(.invalid, "That value isn't a \(type.title.lowercased()).") }
            return v
        }
    }

    /// Lines added after the last line (one newline between).
    static func appending(_ text: String, to body: String) -> String {
        var b = body
        if !b.isEmpty, !b.hasSuffix("\n") { b += "\n" }
        let t = text.hasSuffix("\n") ? text : text + "\n"
        return b + t
    }

    /// A body sent back as `read_page`'s markdown: our own front matter
    /// (an `id:` of this page) is dropped; properties change with set_property.
    static func droppingOwnFrontMatter(_ text: String, id: String) -> String {
        let (fields, body) = FrontMatter.parse(text)
        guard fields.contains(where: { $0.key == "id" && $0.value == .text(id) }) else { return text }
        return String(body.drop { $0 == "\n" })
    }

    static func baseKey(_ id: String, _ ms: Int64) -> String { "\(id)@\(ms)" }

    /// What a merge did, out of the write's closure.
    private final class Outcome: Sendable {
        let value = Mutex<(merged: Bool, conflicts: Int)>((false, 0))
    }

    private func remember(_ page: Page) {
        let key = Self.baseKey(page.id, Agent.milliseconds(page.updatedAt))
        bases.withLock { $0[key] = page.body }
        let drop: [String] = baseOrder.withLock { order in
            order.append(key)
            guard order.count > Self.baseLimit else { return [] }
            let gone = Array(order.prefix(order.count - Self.baseLimit))
            order.removeFirst(gone.count)
            return gone
        }
        if !drop.isEmpty { bases.withLock { d in for k in drop { d.removeValue(forKey: k) } } }
    }
}
