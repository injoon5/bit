import Foundation
import BitKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What both platforms' collection views share (M4, D9): the store they
/// write through, which view each collection shows, the sort, filter and
/// property menus as data (mapped to `NSMenu` / `UIMenu`, stock both ways),
/// and the rules for editing a value.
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

    public static func currentView(_ ctx: CollectionContext) -> CollectionView {
        let views = ctx.views
        if let kind = forcedKind, let v = views.first(where: { $0.kind == kind }) { return v }
        return views.first { $0.id == currentViewId(ctx.pageId) } ?? views[0]
    }

    /// A view tab by kind: the first view of that kind becomes the one this device shows.
    public static func switchView(to kind: CollectionView.Kind, in ctx: CollectionContext) {
        guard let view = ctx.views.first(where: { $0.kind == kind }) else { return }
        setCurrentViewId(view.id, for: ctx.pageId)
    }

    /// A view tab (M6-1): that view becomes the one this device shows.
    public static func switchView(toId id: String, in ctx: CollectionContext) {
        guard ctx.views.contains(where: { $0.id == id }) else { return }
        setCurrentViewId(id, for: ctx.pageId)
    }

    // MARK: - Named views (M6-1)

    public static func saveViews(_ views: [CollectionView], in ctx: CollectionContext) {
        let id = ctx.pageId
        write { try await $0.setViews(id, views) }
    }

    /// New View: one of `kind` at the end, shown on this device.
    public static func newView(_ kind: CollectionView.Kind, in ctx: CollectionContext) {
        let (views, view) = CollectionViews.adding(kind, to: ctx.views)
        setCurrentViewId(view.id, for: ctx.pageId)
        saveViews(views, in: ctx)
    }

    public static func duplicateView(_ view: CollectionView, in ctx: CollectionContext) {
        guard let (views, copy) = CollectionViews.duplicating(view.id, in: ctx.views) else { return }
        setCurrentViewId(copy.id, for: ctx.pageId)
        saveViews(views, in: ctx)
    }

    public static func renameView(_ view: CollectionView, to name: String, in ctx: CollectionContext) {
        saveViews(CollectionViews.renaming(view.id, to: name, in: ctx.views), in: ctx)
    }

    /// Delete View: never the last one; the device shows the one before it.
    public static func deleteView(_ view: CollectionView, in ctx: CollectionContext) {
        guard let views = CollectionViews.deleting(view.id, in: ctx.views) else { return }
        if currentViewId(ctx.pageId) == view.id || currentViewId(ctx.pageId) == nil {
            let i = ctx.views.firstIndex { $0.id == view.id } ?? 0
            setCurrentViewId(views[max(0, min(i - 1, views.count - 1))].id, for: ctx.pageId)
        }
        saveViews(views, in: ctx)
    }

    public static func moveView(from: Int, to: Int, in ctx: CollectionContext) {
        saveViews(CollectionViews.moving(from: from, to: to, in: ctx.views), in: ctx)
    }

    /// A view's menu: Rename…, Duplicate, Delete (not the last view).
    public static func viewMenu(_ view: CollectionView, in ctx: CollectionContext, ask: @escaping Ask) -> [MenuItem] {
        [
            MenuItem("Rename View…", symbol: "pencil") {
                ask(Prompt("Rename View", value: view.title)) { name in renameView(view, to: name, in: ctx) }
            },
            MenuItem("Duplicate View", symbol: "plus.square.on.square") { duplicateView(view, in: ctx) },
            .separator,
            MenuItem("Delete View", symbol: "trash", destructive: true, action: ctx.views.count > 1 ? { deleteView(view, in: ctx) } : nil),
        ]
    }

    /// New View: one item per kind.
    public static func newViewMenu(_ ctx: CollectionContext) -> [MenuItem] {
        CollectionView.Kind.allCases.map { kind in MenuItem(kind.title, symbol: kind.symbol) { newView(kind, in: ctx) } }
    }

    // MARK: - Rows a view shows (M6-2, M6-3)

    /// The view's rows, filtered (relative dates against the snapshot's day
    /// and Settings ▸ Journal's week start) and sorted.
    @MainActor
    public static func rows(_ snap: CollectionSnapshot, view: CollectionView) -> [CollectionRow] {
        CollectionQuery.apply(view, schema: snap.schema, rows: snap.rows, day: day(snap))
    }

    @MainActor
    public static func day(_ snap: CollectionSnapshot) -> CollectionQuery.Day {
        CollectionQuery.Day(today: snap.today, firstWeekday: firstWeekday())
    }

    /// Group By: None, then every select, multi-select and checkbox column.
    public static func groupMenu(_ ctx: CollectionContext, view: CollectionView) -> [MenuItem] {
        let defs = ctx.schema.filter(CollectionQuery.canGroup(by:))
        let current = CollectionQuery.groupDef(view, schema: ctx.schema)?.key
        var items = [MenuItem("None", checked: current == nil) { var v = view; v.group = nil; save(v, in: ctx) }]
        if !defs.isEmpty { items.append(.separator) }
        items += defs.map { def in
            MenuItem(def.name, symbol: def.type.symbol, checked: current == def.key) { var v = view; v.group = def.key; save(v, in: ctx) }
        }
        return items
    }

    /// Which groups are folded (per device, per view).
    public static func foldedGroups(_ view: CollectionView, in collection: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: "BitCollectionFolds.\(collection).\(view.id)") ?? [])
    }

    public static func setFolded(_ folded: Bool, group: String, view: CollectionView, in collection: String) {
        var set = foldedGroups(view, in: collection)
        if folded { set.insert(group) } else { set.remove(group) }
        UserDefaults.standard.set(set.isEmpty ? nil : Array(set).sorted(), forKey: "BitCollectionFolds.\(collection).\(view.id)")
    }

    // MARK: - Row templates (M6-4)

    /// Edit Row Template… (makes it on first use and opens it), Remove Row Template.
    public static func templateMenu(_ ctx: CollectionContext, hasTemplate: Bool, open: @escaping @MainActor @Sendable (String) -> Void) -> [MenuItem] {
        let id = ctx.pageId
        var items = [MenuItem("Edit Row Template…", symbol: "doc.badge.gearshape") {
            write { store in
                let page = try await store.makeRowTemplate(for: id)
                await MainActor.run { open(page.id) }
            }
        }]
        if hasTemplate {
            items.append(MenuItem("Remove Row Template", symbol: "trash") { write { try await $0.removeRowTemplate(of: id) } })
        }
        return items
    }

    // MARK: - Tags and page links (M6-5, M6-6)

    /// A select's or multi-select's choices: its options and values; a Tags
    /// property's also every tag the vault knows (M6-6).
    public static func choices(_ def: PropDef, value: PropValue?) -> [String] {
        let own = def.choices(value)
        guard PageTags.isTagsProperty(def.name), let store else { return own }
        return store.tagSuggestions(adding: own)
    }

    /// A page id's current title (page-link values show it, M6-5).
    public static func title(of id: String) -> String? { store?.summary(id)?.title }

    /// Opens a page from a value (a page link's token). Set by the app.
    nonisolated(unsafe) public static var openPage: @MainActor (String) -> Void = { _ in }

    // MARK: - Writes

    /// Runs a write on the store; a failure is logged (the views show what the store has).
    public static func write(_ work: @escaping @Sendable (Store) async throws -> Void) {
        guard let store else { return }
        Task {
            do { try await work(store) } catch { failed(error) }
        }
    }

    public static func failed(_ error: any Error) {
        print("bit: collection write failed: \(error)")
    }

    public static func save(_ view: CollectionView, in ctx: CollectionContext) {
        var views = ctx.views
        if let i = views.firstIndex(where: { $0.id == view.id }) { views[i] = view } else { views.append(view) }
        let id = ctx.pageId, all = views
        write { try await $0.setViews(id, all) }
    }

    public static func saveSchema(_ schema: [PropDef], in ctx: CollectionContext) {
        let id = ctx.pageId
        write { try await $0.setSchema(id, schema) }
    }

    /// A calendar without a date property gets one (and then uses it): Date,
    /// Due or When, whichever name is free.
    public static func addDateProperty(in ctx: CollectionContext) {
        let names = Set(ctx.schema.map { $0.name.lowercased() })
        let name = ["Date", "Due", "When"].first { !names.contains($0.lowercased()) } ?? "Date \(ctx.schema.count + 1)"
        saveSchema(ctx.schema + [PropDef(name: name, type: .date)], in: ctx)
    }

    public static func setValue(_ value: PropValue?, row: String, key: String) {
        write { try await $0.setProp(row, key: key, value) }
    }

    /// A control's edit of a value; nil clears it (`PropValue.cleared`: a
    /// loose page keeps the property, typed and empty; a row drops the value).
    public static func set(_ value: PropValue?, type: PropType, onLoosePage: Bool, row: String, key: String) {
        setValue(value ?? PropValue.cleared(type, onLoosePage: onLoosePage), row: row, key: key)
    }

    /// Text typed into a value's field, once editing ends.
    public enum Typed {
        /// Not a number: the field shows the old value again.
        case invalid
        /// What the field holds now (written if it changed).
        case value(PropValue?)
    }

    /// Commits text typed into `def`'s field (`PropValue.parse`, then the clear rule).
    @discardableResult
    public static func commit(_ text: String, def: PropDef, old: PropValue?, onLoosePage: Bool, row: String) -> Typed {
        let new: PropValue?
        switch PropValue.parse(text, as: def.type) {
        case .invalid: return .invalid
        case .empty: new = PropValue.cleared(def.type, onLoosePage: onLoosePage)
        case .value(let v): new = v
        }
        if new != old { setValue(new, row: row, key: def.key) }
        return .value(new)
    }

    /// New options typed into a select or multi-select cell join the column's options.
    public static func addOptions(_ options: [String], to key: String, in ctx: CollectionContext) {
        var schema = ctx.schema
        guard let i = schema.firstIndex(where: { $0.key == key }) else { return }
        let before = schema[i].options
        for o in options where !o.isEmpty && !schema[i].options.contains(o) { schema[i].options.append(o) }
        guard schema[i].options != before else { return }
        saveSchema(schema, in: ctx)
    }

    // MARK: - Prompts

    /// A question with one text field (rename, a new property or option, a select's options).
    public struct Prompt {
        public enum Field { case line, lines }
        public var title: String
        public var value: String
        public var field: Field
        public init(_ title: String, value: String = "", field: Field = .line) { self.title = title; self.value = value; self.field = field }
    }

    /// Asks a prompt; `done` gets the answer (NFC), not called on Cancel.
    public typealias Ask = (_ prompt: Prompt, _ done: @escaping (String) -> Void) -> Void

    #if os(macOS)
    public static func ask(_ prompt: Prompt, in window: NSWindow?, done: @escaping (String) -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let multiline = prompt.field == .lines
        let field = NSTextField(string: prompt.value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: multiline ? 96 : 24)
        if multiline { field.usesSingleLineMode = false; field.cell?.wraps = true; field.lineBreakMode = .byWordWrapping }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { done(PageText.nfc(field.stringValue)) }
        }
    }
    #else
    public static func ask(_ prompt: Prompt, from host: UIViewController?, done: @escaping (String) -> Void) {
        let alert = UIAlertController(title: prompt.title, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = prompt.value; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done(PageText.nfc(alert.textFields?.first?.text ?? "")) })
        host?.present(alert, animated: true)
    }
    #endif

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

        public static var separator: MenuItem { MenuItem("", inline: true) }
    }

    static func sortKeys(_ ctx: CollectionContext) -> [(key: String, name: String)] {
        [("title", "Name")] + ctx.schema.map { ($0.key, $0.name) } + [("created", "Created"), ("updated", "Edited")]
    }

    /// Sort By: a property (the same one again flips the direction), then the direction, then None.
    public static func sortMenu(_ ctx: CollectionContext, view: CollectionView) -> [MenuItem] {
        var items = sortKeys(ctx).map { k in
            MenuItem(k.name, checked: view.sort?.key == k.key) {
                var v = view
                v.toggleSort(k.key)
                save(v, in: ctx)
            }
        }
        if let sort = view.sort {
            items.append(.separator)
            items.append(MenuItem("Ascending", checked: !sort.descending) { var v = view; v.sort?.descending = false; save(v, in: ctx) })
            items.append(MenuItem("Descending", checked: sort.descending) { var v = view; v.sort?.descending = true; save(v, in: ctx) })
            items.append(MenuItem("Don’t Sort") { var v = view; v.sort = nil; save(v, in: ctx) })
        }
        return items
    }

    /// Filter: per property, the conditions that fit its type; Clear Filters last.
    public static func filterMenu(_ ctx: CollectionContext, view: CollectionView) -> [MenuItem] {
        func toggle(_ f: CollectionView.Filter) -> () -> Void {
            {
                var v = view
                if let i = v.filters.firstIndex(of: f) { v.filters.remove(at: i) }
                else {
                    v.filters.removeAll { $0.key == f.key }        // one condition per property
                    v.filters.append(f)
                }
                save(v, in: ctx)
            }
        }
        var items: [MenuItem] = ctx.schema.map { def in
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
            items.append(.separator)
            items.append(MenuItem("Clear Filters") { var v = view; v.filters = []; save(v, in: ctx) })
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
        default: f.op.title(for: nil).capitalized
        }
    }

    /// A filter in words: "Status is Done", "Due is overdue", "Name contains tea".
    public static func describe(_ f: CollectionView.Filter, schema: [PropDef]) -> String {
        let def = schema.first { $0.key == f.key }
        let name = f.key == "title" ? "Name" : def?.name ?? f.key
        var value = f.value ?? ""
        if def?.type == .page, let ref = PageRef(markdown: value) { value = title(of: ref.id) ?? ref.title }
        return f.op.takesValue ? "\(name) \(f.op.title(for: def?.type)) \(value)" : "\(name) \(f.op.title(for: def?.type))"
    }

    /// Add Property: one item per type, each asking for the name.
    public static func addPropertyMenu(_ ctx: CollectionContext, ask: @escaping Ask) -> [MenuItem] {
        PropType.allCases.map { type in
            MenuItem(type.title, symbol: type.symbol) {
                ask(Prompt("New \(type.title) Property", value: type.title)) { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    saveSchema(ctx.schema + [PropDef(name: n, type: type)], in: ctx)
                }
            }
        }
    }

    /// A column's menu: rename, type, options, hide (when `view` is given: the view it hides from), delete.
    public static func propertyMenu(_ def: PropDef, in ctx: CollectionContext, view: CollectionView?, ask: @escaping Ask) -> [MenuItem] {
        func update(_ change: @escaping (inout PropDef) -> Void) {
            var schema = ctx.schema
            guard let i = schema.firstIndex(where: { $0.key == def.key }) else { return }
            change(&schema[i])
            saveSchema(schema, in: ctx)
        }
        var items: [MenuItem] = [
            MenuItem("Rename…", symbol: "pencil") { ask(Prompt("Rename Property", value: def.name)) { n in if !n.isEmpty { update { $0.name = n } } } },
            MenuItem("Type", symbol: def.type.symbol, children: PropType.allCases.map { t in
                MenuItem(t.title, symbol: t.symbol, checked: def.type == t) { update { $0.type = t } }
            }),
        ]
        if def.type.hasOptions {
            items.append(MenuItem("Edit Options…", symbol: "list.bullet") {
                ask(Prompt("Options (one per line)", value: def.options.joined(separator: "\n"), field: .lines)) { text in
                    let options = text.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    update { $0.options = options }
                }
            })
        }
        if let view {
            items.append(MenuItem("Hide in This View", symbol: "eye.slash") {
                var v = view
                v.visible = (v.visible ?? ctx.schema.map(\.key)).filter { $0 != def.key }
                save(v, in: ctx)
            })
        }
        items.append(.separator)
        items.append(MenuItem("Delete Property", symbol: "trash", destructive: true) {
            saveSchema(ctx.schema.filter { $0.key != def.key }, in: ctx)
        })
        return items
    }

    /// A loose page's property label (Q-E): Rename…, Type, the platform's
    /// reorder items, Remove Property.
    public static func loosePropertyMenu(pageId id: String, def: PropDef, value: PropValue?, reorder: [MenuItem], ask: @escaping Ask) -> [MenuItem] {
        [
            MenuItem("Rename…", symbol: "pencil") {
                ask(Prompt("Rename Property", value: def.name)) { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    write { try await $0.renameProp(id, from: def.key, to: n) }
                }
            },
            MenuItem("Type", symbol: def.type.symbol, children: PropType.allCases.map { t in
                MenuItem(t.title, symbol: t.symbol, checked: def.type == t) {
                    setValue(value?.coerced(to: t) ?? PropValue(type: t, value: .null), row: id, key: def.key)
                }
            }),
        ] + reorder + [
            .separator,
            MenuItem("Remove Property", symbol: "trash", destructive: true) { setValue(nil, row: id, key: def.key) },
        ]
    }

    /// Hidden properties of a view, to show again.
    public static func hiddenMenu(_ ctx: CollectionContext, view: CollectionView) -> [MenuItem] {
        guard let visible = view.visible else { return [] }
        return ctx.schema.filter { !visible.contains($0.key) }.map { def in
            MenuItem("Show “\(def.name)”", symbol: "eye") {
                var v = view
                v.visible = (v.visible ?? []) + [def.key]
                if Set(v.visible!) == Set(ctx.schema.map(\.key)) { v.visible = nil }
                save(v, in: ctx)
            }
        }
    }

    /// "2 Filters", for the filter button's title.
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

    /// A select's or multi-select's value menu (the iPhone grids): its
    /// choices (a multi-select stays open while you toggle), then New Option….
    public static func optionsMenu(_ def: PropDef, value: PropValue?, in ctx: CollectionContext?, ask: @escaping Ask,
                                   set: @escaping (PropValue?) -> Void) -> UIMenu {
        let chosen = Set(value?.strings ?? [])
        let multi = def.type == .multiSelect
        // Made when the menu opens, not with the cell: a Tags column's choices
        // read every tag in the store, which made each row of a big table
        // query the database while scrolling (audit: 67 % of a 5,000-row sweep).
        let options = UIDeferredMenuElement.uncached { done in
            done(choices(def, value: value).map { o in
                UIAction(title: o, attributes: multi ? .keepsMenuPresented : [], state: chosen.contains(o) ? .on : .off) { _ in
                    set(def.choosing(o, in: value))
                }
            })
        }
        let new = UIAction(title: "New Option…", image: UIImage(systemName: "plus")) { _ in
            ask(Prompt("New Option")) { name in
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                if let ctx { addOptions([n], to: def.key, in: ctx) }
                set(def.adding(n, to: value))
            }
        }
        return UIMenu(title: def.name, children: [UIMenu(options: .displayInline, children: [options]), new])
    }
    #endif

    // MARK: - Cell text

    /// A value as one line of text (lists, gallery cards, iPhone grid).
    public static func text(_ v: PropValue?) -> String {
        guard let v else { return "" }
        switch v.type {
        case .checkbox: return v.bool ? "✓" : ""
        case .page: return v.display(titles: title(of:))
        case .date: return ValueDates.words(v.display)
        default: return v.formatted
        }
    }

    /// A row's line under its title (lists, cards): its first `max` values
    /// that aren't empty. A checked box shows as its column's name, or as ✓
    /// (`checkedAsName: false`: the Mac gallery, iPhone `bit-view` blocks).
    public static func metaLine(_ row: CollectionRow, columns: [PropDef], max: Int, checkedAsName: Bool = true) -> String {
        columns.prefix(max).compactMap { def -> String? in
            let t = text(row.value(def))
            return t.isEmpty ? nil : (checkedAsName && def.type == .checkbox ? def.name : t)
        }.joined(separator: ", ")
    }
}
