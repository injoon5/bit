import Foundation
import BitKit

/// A page's properties grid (Q-E) apart from its controls, shared by the Mac
/// and iPhone grids: the rows it shows (a row of a collection: the
/// collection's columns; a loose page: its own, in its order), the vault's
/// registry (3-1) for a loose page's options and for Add Property, the
/// order of a loose page's rows (3-2) and the labels' menus.
public struct PropertyGrid {
    public typealias Item = (def: PropDef, value: PropValue?)

    public private(set) var page: Page?
    /// The page's collection, when the page is a row.
    public private(set) var collection: Page?
    /// The rows as the page has them (before registry options are added).
    private var raw: [Item] = []
    public private(set) var items: [Item] = []

    public init() {}

    public enum Update { case unchanged, values, rows }

    /// Takes the page and its collection: `.unchanged` when the grid shows the
    /// same; `.values` when only values changed (the same properties in the
    /// same order: a field being edited needs no rebuild); else `.rows`.
    public mutating func update(page: Page, collection: Page?) -> Update {
        let new = page.propertyRows(schema: collection?.schema)
        let same = page.id == self.page?.id && new.map(\.def) == raw.map(\.def) && new.map(\.value) == raw.map(\.value)
            && collection?.schema == self.collection?.schema
        self.page = page
        self.collection = collection
        guard !same else { return .unchanged }
        raw = new
        let shown = collection == nil ? Self.withRegistryOptions(new) : new
        let sameDefs = shown.map(\.def) == items.map(\.def)
        items = shown
        return sameDefs ? .values : .rows
    }

    /// A loose page's select and multi-select offer the options its name has
    /// across the vault (3-1, M5-5). Read only when the rows change.
    private static func withRegistryOptions(_ rows: [Item]) -> [Item] {
        guard rows.contains(where: { $0.def.type == .select || $0.def.type == .multiSelect }),
              let registry = CollectionSupport.store?.propertyRegistry() else { return rows }
        let byName = Dictionary(registry.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return rows.map { row in
            guard row.def.type == .select || row.def.type == .multiSelect, let info = byName[row.def.name.lowercased()] else { return row }
            var def = row.def
            def.options = info.options
            return (def, row.value)
        }
    }

    /// The collection a row's columns belong to (nil for a loose page).
    public var context: CollectionContext? { collection.map(CollectionContext.init(page:)) }
    public var onLoosePage: Bool { collection == nil }
    public var canReorder: Bool { onLoosePage && items.count > 1 }

    // MARK: - Values

    /// A control's edit; nil clears (a loose page keeps the property, typed and empty).
    public func set(_ value: PropValue?, _ def: PropDef) {
        guard let id = page?.id else { return }
        CollectionSupport.set(value, type: def.type, onLoosePage: onLoosePage, row: id, key: def.key)
    }

    // MARK: - Order (3-2)

    /// Shows the new order at once, then writes it (synced as `propOrder`).
    public mutating func reorder(_ keys: [String]) {
        guard let id = page?.id else { return }
        let byKey = Dictionary(items.map { ($0.def.key, $0) }, uniquingKeysWith: { a, _ in a })
        items = keys.compactMap { byKey[$0] }
        let rawByKey = Dictionary(raw.map { ($0.def.key, $0) }, uniquingKeysWith: { a, _ in a })
        raw = keys.compactMap { rawByKey[$0] }
        CollectionSupport.write { try await $0.setPropOrder(id, keys) }
    }

    /// Move Up / Move Down.
    public mutating func move(_ index: Int, by delta: Int) {
        var keys = items.map(\.def.key)
        let to = index + delta
        guard keys.indices.contains(index), keys.indices.contains(to) else { return }
        keys.swapAt(index, to)
        reorder(keys)
    }

    // MARK: - Menus

    /// A label's menu: a row's column menu (no Hide: the grid shows them
    /// all), or a loose property's, with the platform's `reorder` items.
    public func labelMenu(_ index: Int, reorder: [CollectionSupport.MenuItem], ask: @escaping CollectionSupport.Ask) -> [CollectionSupport.MenuItem] {
        guard index < items.count, let page else { return [] }
        let (def, value) = items[index]
        if let context { return CollectionSupport.propertyMenu(def, in: context, view: nil, ask: ask) }
        return CollectionSupport.loosePropertyMenu(pageId: page.id, def: def, value: value, reorder: reorder, ask: ask)
    }

    /// Registry names this page (or its collection) doesn't use yet, most used first.
    public func suggestions() -> [PropertyInfo] {
        let have = Set(items.map { $0.def.name.lowercased() })
        return (CollectionSupport.store?.propertyRegistry() ?? []).filter { !have.contains($0.id) }
    }

    /// Add Property: New Property… (`newProperty` asks for a name), then the
    /// vault's `limit` most used names this page lacks, one click away.
    public func addMenu(suggesting limit: Int, newProperty: @escaping () -> Void) -> [CollectionSupport.MenuItem] {
        var items: [CollectionSupport.MenuItem] = [.init("New Property…", symbol: "plus", action: newProperty)]
        let top = suggestions().prefix(limit)
        if !top.isEmpty {
            items.append(.separator)
            for info in top { items.append(.init(info.name, symbol: info.type.symbol) { addProperty(named: info.name, type: info.type) }) }
        }
        return items
    }

    /// Adds a property: a column for a row (every page in the collection gets
    /// it), a property at the end for a loose page. A known name brings its
    /// select options.
    public func addProperty(named name: String, type: PropType) {
        let n = PageText.nfc(name).trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let id = page?.id else { return }
        let options = (type == .select || type == .multiSelect)
            ? (CollectionSupport.store?.propertyRegistry().first { $0.id == n.lowercased() }?.options ?? []) : []
        if let context {
            guard !context.schema.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) else { return }
            CollectionSupport.saveSchema(context.schema + [PropDef(name: n, type: type, options: options)], in: context)
            return
        }
        CollectionSupport.write { try await $0.addProp(id, name: n, PropValue.empty(type)) }
    }
}
