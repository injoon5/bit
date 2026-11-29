import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What both platforms' collection views share (M4, D9): the store they
/// write through, which view each collection shows, and the sort, filter and
/// property menus as data (mapped to `NSMenu` / `UIMenu`, stock both ways).
public enum CollectionSupport {

    /// Set by the app at launch.
    nonisolated(unsafe) public static var store: Store?
    /// The week's first day for calendar views (Settings ▸ Journal, M4-26;
    /// `Calendar.firstWeekday`: 2 = Monday). Set by the app at launch.
    nonisolated(unsafe) public static var firstWeekday: @MainActor () -> Int = { 2 }

    // MARK: - The current view (local, per device)

    public static func currentViewId(_ collection: String) -> String? {
        UserDefaults.standard.string(forKey: "BitCollectionView." + collection)
    }

    public static func setCurrentViewId(_ id: String, for collection: String) {
        UserDefaults.standard.set(id, forKey: "BitCollectionView." + collection)
    }

    /// Screenshots and benchmarks (`-BitCollectionKind gallery`): every
    /// collection that has a view of this kind shows it. Set by the app at launch.
    public static var forcedKind: CollectionView.Kind?

    public static func currentView(_ snap: CollectionSnapshot) -> CollectionView {
        let views = snap.views
        if let kind = forcedKind, let v = views.first(where: { $0.kind == kind }) { return v }
        return views.first { $0.id == currentViewId(snap.page.id) } ?? views[0]
    }

    /// The view of a kind (creating it if the collection has none of that kind).
    public static func view(_ kind: CollectionView.Kind, in snap: CollectionSnapshot) -> CollectionView {
        snap.views.first { $0.kind == kind } ?? CollectionView(kind: kind)
    }

    // MARK: - Writes

    public static func write(_ work: @escaping @Sendable (Store) async throws -> Void) {
        guard let store else { return }
        Task { try? await work(store) }
    }

    /// Saves one view (replacing it by id, or adding it).
    public static func save(_ view: CollectionView, in snap: CollectionSnapshot) {
        var views = snap.views
        if let i = views.firstIndex(where: { $0.id == view.id }) { views[i] = view } else { views.append(view) }
        let id = snap.page.id, all = views
        write { try await $0.setViews(id, all) }
    }

    public static func saveSchema(_ schema: [PropDef], in snap: CollectionSnapshot) {
        let id = snap.page.id
        write { try await $0.setSchema(id, schema) }
    }

    public static func setValue(_ value: PropValue?, row: String, key: String) {
        write { try await $0.setProp(row, key: key, value) }
    }

    /// A new option typed into a select cell joins the column's options.
    public static func addOption(_ option: String, to key: String, in snap: CollectionSnapshot) {
        var schema = snap.schema
        guard let i = schema.firstIndex(where: { $0.key == key }), !schema[i].options.contains(option), !option.isEmpty else { return }
        schema[i].options.append(option)
        saveSchema(schema, in: snap)
    }

    // MARK: - Menus as data

    public struct MenuItem {
        public var title: String
        public var symbol: String?
        public var checked = false
        public var destructive = false
        public var children: [MenuItem]? = nil
        /// Shown inline (a section) instead of as a submenu.
        public var inline = false
        public var action: (() -> Void)?

        public init(_ title: String, symbol: String? = nil, checked: Bool = false, destructive: Bool = false,
                    children: [MenuItem]? = nil, inline: Bool = false, action: (() -> Void)? = nil) {
            self.title = title; self.symbol = symbol; self.checked = checked; self.destructive = destructive
            self.children = children; self.inline = inline; self.action = action
        }
    }

    static func sortKeys(_ snap: CollectionSnapshot) -> [(key: String, name: String)] {
        [("title", "Name")] + snap.schema.map { ($0.key, $0.name) } + [("created", "Created"), ("updated", "Edited")]
    }

    /// Sort By: a property (the same one again flips the direction), then the direction, then None.
    public static func sortMenu(_ snap: CollectionSnapshot, view: CollectionView) -> [MenuItem] {
        var items = sortKeys(snap).map { k in
            MenuItem(k.name, checked: view.sort?.key == k.key) {
                var v = view
                v.sort = .init(key: k.key, descending: v.sort?.key == k.key ? !(v.sort!.descending) : false)
                save(v, in: snap)
            }
        }
        if let sort = view.sort {
            items.append(MenuItem("", inline: true, action: nil))
            items.append(MenuItem("Ascending", checked: !sort.descending) { var v = view; v.sort?.descending = false; save(v, in: snap) })
            items.append(MenuItem("Descending", checked: sort.descending) { var v = view; v.sort?.descending = true; save(v, in: snap) })
            items.append(MenuItem("Don’t Sort") { var v = view; v.sort = nil; save(v, in: snap) })
        }
        return items
    }

    /// Filter: per property, the conditions that fit its type; Clear Filters last.
    public static func filterMenu(_ snap: CollectionSnapshot, view: CollectionView) -> [MenuItem] {
        func toggle(_ f: CollectionView.Filter) -> () -> Void {
            {
                var v = view
                if let i = v.filters.firstIndex(of: f) { v.filters.remove(at: i) }
                else {
                    v.filters.removeAll { $0.key == f.key }        // one condition per property
                    v.filters.append(f)
                }
                save(v, in: snap)
            }
        }
        var items: [MenuItem] = snap.schema.map { def in
            var conditions: [CollectionView.Filter] = []
            switch def.type {
            case .checkbox:
                conditions = [.init(key: def.key, op: .checked), .init(key: def.key, op: .unchecked)]
            case .select, .multiSelect:
                conditions = def.options.map { .init(key: def.key, op: .is, value: $0) }
                    + [.init(key: def.key, op: .isEmpty), .init(key: def.key, op: .isNotEmpty)]
            default:
                conditions = [.init(key: def.key, op: .isEmpty), .init(key: def.key, op: .isNotEmpty)]
            }
            let children = conditions.map { f in
                MenuItem(label(f), checked: view.filters.contains(f), action: toggle(f))
            }
            return MenuItem(def.name, symbol: def.type.symbol, checked: view.filters.contains { $0.key == def.key }, children: children)
        }
        if !view.filters.isEmpty {
            items.append(MenuItem("", inline: true, action: nil))
            items.append(MenuItem("Clear Filters") { var v = view; v.filters = []; save(v, in: snap) })
        }
        return items
    }

    static func label(_ f: CollectionView.Filter) -> String {
        switch f.op {
        case .is: f.value ?? ""
        case .isNot: "Not \(f.value ?? "")"
        case .isEmpty: "Is Empty"
        case .isNotEmpty: "Is Not Empty"
        case .checked: "Checked"
        case .unchecked: "Unchecked"
        }
    }

    /// Add Property: one item per type; `named` asks for the name.
    public static func addPropertyMenu(_ snap: CollectionSnapshot, named ask: @escaping (_ type: PropType, _ done: @escaping (String) -> Void) -> Void) -> [MenuItem] {
        PropType.allCases.map { type in
            MenuItem(type.title, symbol: type.symbol) {
                ask(type) { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    var schema = snap.schema
                    schema.append(PropDef(name: n, type: type, options: type == .select || type == .multiSelect ? [] : []))
                    saveSchema(schema, in: snap)
                }
            }
        }
    }

    /// A column's menu: rename, type, options, hide, delete.
    public static func propertyMenu(_ def: PropDef, snap: CollectionSnapshot, view: CollectionView,
                                    ask: @escaping (_ title: String, _ current: String, _ done: @escaping (String) -> Void) -> Void) -> [MenuItem] {
        func update(_ change: @escaping (inout PropDef) -> Void) {
            var schema = snap.schema
            guard let i = schema.firstIndex(where: { $0.key == def.key }) else { return }
            change(&schema[i])
            saveSchema(schema, in: snap)
        }
        var items: [MenuItem] = [
            MenuItem("Rename…", symbol: "pencil") { ask("Rename Property", def.name) { n in if !n.isEmpty { update { $0.name = n } } } },
            MenuItem("Type", symbol: def.type.symbol, children: PropType.allCases.map { t in
                MenuItem(t.title, symbol: t.symbol, checked: def.type == t) { update { $0.type = t } }
            }),
        ]
        if def.type == .select || def.type == .multiSelect {
            items.append(MenuItem("Edit Options…", symbol: "list.bullet") {
                ask("Options (one per line)", def.options.joined(separator: "\n")) { text in
                    let options = text.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    update { $0.options = options }
                }
            })
        }
        items.append(MenuItem("Hide in This View", symbol: "eye.slash") {
            var v = view
            v.visible = (v.visible ?? snap.schema.map(\.key)).filter { $0 != def.key }
            save(v, in: snap)
        })
        items.append(MenuItem("", inline: true))
        items.append(MenuItem("Delete Property", symbol: "trash", destructive: true) {
            saveSchema(snap.schema.filter { $0.key != def.key }, in: snap)
        })
        return items
    }

    /// Hidden properties of a view, to show again.
    public static func hiddenMenu(_ snap: CollectionSnapshot, view: CollectionView) -> [MenuItem] {
        guard let visible = view.visible else { return [] }
        return snap.schema.filter { !visible.contains($0.key) }.map { def in
            MenuItem("Show “\(def.name)”", symbol: "eye") {
                var v = view
                v.visible = (v.visible ?? []) + [def.key]
                if Set(v.visible!) == Set(snap.schema.map(\.key)) { v.visible = nil }
                save(v, in: snap)
            }
        }
    }

    /// The columns a view shows, in order.
    public static func columns(_ snap: CollectionSnapshot, view: CollectionView) -> [PropDef] {
        guard let visible = view.visible else { return snap.schema }
        return snap.schema.filter { visible.contains($0.key) }
    }

    /// "2 filters", for the filter button's title.
    public static func filterTitle(_ view: CollectionView) -> String {
        view.filters.isEmpty ? "Filter" : view.filters.count == 1 ? "1 Filter" : "\(view.filters.count) Filters"
    }

    // MARK: - Platform menus

    #if os(macOS)
    public static func nsMenu(_ items: [MenuItem]) -> NSMenu {
        let menu = NSMenu()
        for item in items {
            if item.inline && item.title.isEmpty { menu.addItem(.separator()); continue }
            if let children = item.children {
                let sub = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
                sub.submenu = nsMenu(children)
                if let s = item.symbol { sub.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
                sub.state = item.checked ? .on : .off
                menu.addItem(sub)
                continue
            }
            let mi = MenuClosure.item(item.title) { item.action?() }
            if let s = item.symbol { mi.image = NSImage(systemSymbolName: s, accessibilityDescription: nil) }
            mi.state = item.checked ? .on : .off
            if item.action == nil { mi.isEnabled = false; mi.action = nil }
            menu.addItem(mi)
        }
        return menu
    }
    #else
    public static func uiMenu(_ items: [MenuItem], title: String = "") -> UIMenu {
        var sections: [[UIMenuElement]] = [[]]
        for item in items {
            if item.inline && item.title.isEmpty { sections.append([]); continue }
            if let children = item.children {
                let sub = uiMenu(children, title: item.title)
                sections[sections.count - 1].append(UIMenu(title: item.title, image: item.symbol.flatMap { UIImage(systemName: $0) }, children: sub.children))
                continue
            }
            var attributes: UIMenuElement.Attributes = item.destructive ? .destructive : []
            if item.action == nil { attributes.insert(.disabled) }
            let action = item.action
            sections[sections.count - 1].append(UIAction(title: item.title, image: item.symbol.flatMap { UIImage(systemName: $0) },
                                                         attributes: attributes, state: item.checked ? .on : .off) { _ in action?() })
        }
        let children: [UIMenuElement] = sections.count == 1 ? sections[0] : sections.filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) }
        return UIMenu(title: title, children: children)
    }
    #endif

    // MARK: - Cell text

    /// A value as one line of text (lists, gallery cards, iPhone grid).
    public static func text(_ v: PropValue?) -> String {
        guard let v else { return "" }
        switch v.type {
        case .checkbox: return v.bool ? "✓" : ""
        default: return v.formatted
        }
    }
}
