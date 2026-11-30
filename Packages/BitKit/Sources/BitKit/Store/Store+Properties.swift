import Foundation
import GRDB

/// A property name used somewhere in the vault (3-1).
public struct PropertyInfo: Sendable, Hashable, Identifiable {
    public var name: String
    public var type: PropType
    /// For select and multi-select: the schema's options first, then values in use.
    public var options: [String]
    /// Pages and collections using it.
    public var uses: Int
    public var id: String { name.lowercased() }
}

extension Store {

    /// Every property name in the vault (3-1): loose pages' properties and
    /// collections' columns, grouped by name (any case). The type is the one
    /// most used; select options are the columns' options, then values in use.
    public nonisolated func propertyRegistry() -> [PropertyInfo] {
        (try? pool.read { db in try Self.registry(db) }) ?? []
    }

    static func registry(_ db: Database) throws -> [PropertyInfo] {
        struct Acc { var name: String; var types: [PropType: Int] = [:]; var options: [String] = []; var uses = 0 }
        var acc: [String: Acc] = [:]
        func note(_ name: String, _ type: PropType, weight: Int = 1, options: [String] = []) {
            let k = name.lowercased()
            var a = acc[k] ?? Acc(name: name)
            a.types[type, default: 0] += weight
            a.uses += 1
            for o in options where !o.isEmpty && !a.options.contains(o) { a.options.append(o) }
            acc[k] = a
        }
        let collections = try Page.fetchAll(db, sql: "SELECT * FROM page WHERE kind = 'collection' AND trashedAt IS NULL")
        var columns: [String: [PropDef]] = [:]
        for c in collections {
            columns[c.id] = c.schema ?? []
            for def in c.schema ?? [] { note(def.name, def.type, weight: 2, options: def.options) }
        }
        let rows = try Row.fetchAll(db, sql: "SELECT parentId, props FROM page WHERE trashedAt IS NULL AND kind != 'template' AND props != '{}'")
        for row in rows {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data((row["props"] as String).utf8)) else { continue }
            if let parent: String = row["parentId"], let schema = columns[parent] {
                // A row: values in use add options to its columns' names.
                for def in schema where def.type.hasOptions {
                    guard let v = props[def.key], var a = acc[def.name.lowercased()] else { continue }
                    for o in v.strings where !o.isEmpty && !a.options.contains(o) { a.options.append(o) }
                    acc[def.name.lowercased()] = a
                }
                continue
            }
            for (name, v) in props where !Page.isHidden(name) {
                note(name, v.type, options: v.type.hasOptions ? v.strings : [])
            }
        }
        return acc.values.map { a in
            let type = a.types.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key ?? .text
            return PropertyInfo(name: a.name, type: type, options: type.hasOptions ? a.options : [], uses: a.uses)
        }.sorted { ($1.uses, $0.name.lowercased()) < ($0.uses, $1.name.lowercased()) }
    }

    /// A loose page's property order (3-2). Keys not in `keys` keep name order after it.
    public func setPropOrder(_ id: String, _ keys: [String]) async throws {
        try await modify(id) { page, _ in
            var seen = Set<String>()
            page.propOrder = keys.filter { page.props[$0] != nil && seen.insert($0).inserted }
        }
    }

    /// Adds a property to a loose page at the end (registry type and options
    /// apply in the UI); a key that exists keeps its value.
    public func addProp(_ id: String, name: String, _ value: PropValue) async throws {
        try await modify(id) { page, _ in
            guard page.props[name] == nil else { return }
            let order = page.orderedPropKeys()
            page.props[name] = value
            page.propOrder = order + [name]
        }
    }
}

extension Store {

    /// Name aliases (4-3) of every page that has some, for `[[` completion.
    public nonisolated func aliases() -> [String: [String]] {
        let rows = (try? pool.read { db in
            try Row.fetchAll(db, sql: "SELECT id, props FROM page WHERE trashedAt IS NULL AND props != '{}'").map { ($0["id"] as String, $0["props"] as String) }
        }) ?? []
        var result: [String: [String]] = [:]
        for (id, json) in rows {
            guard let props = try? JSONDecoder().decode([String: PropValue].self, from: Data(json.utf8)) else { continue }
            let values = Self.aliases(in: props)
            if !values.isEmpty { result[id] = values }
        }
        return result
    }

    /// A page's name aliases (4-3): its `Aliases` property (multi-select or
    /// comma-separated text; also `alias`, `별칭`).
    static func aliases(in props: [String: PropValue]) -> [String] {
        let names: Set<String> = ["aliases", "alias", "별칭"]
        return props.filter { names.contains($0.key.lowercased()) }.values.flatMap { v in
            v.type == .multiSelect ? v.strings : v.display.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }.filter { !$0.isEmpty }
    }
}

extension Page {
    /// A loose page's keys: `propOrder` first, then the rest by name.
    public func orderedPropKeys() -> [String] {
        let order = (propOrder ?? []).filter { props[$0] != nil && !Self.isHidden($0) }
        let rest = props.keys.filter { !order.contains($0) && !Self.isHidden($0) }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return order + rest
    }
}

extension Page {
    /// The hidden property an import keeps the source path in (M8-6), so a
    /// re-import skips what is done. Never shown, exported or in the registry.
    public static let sourceKey = "_source"

    /// Properties the grids, export and the registry leave out.
    public static func isHidden(_ key: String) -> Bool { key == sourceKey }
}
