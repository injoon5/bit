#if os(macOS)
import AppKit
import BitKit

/// A view's filters on the Mac (M6-3): a stock `NSPredicateEditor`, as
/// Finder's smart folders have it, with All / Any as its compound row and a
/// row per filter (property, op, value). Each property has a row template
/// per kind of value (none, text, a number, a date, an option, a page), so
/// the editor's merged popups offer exactly `Filter.ops(for:)`. Changes save
/// as they happen. The predicates are only how the editor holds the filters
/// (`FilterPredicates`): nothing evaluates them.
public final class FilterEditorController: NSViewController {
    private var context: CollectionContext
    private var collectionView: CollectionView
    private let editor = NSPredicateEditor()
    private let scroll = NSScrollView()
    private var applying = false

    public init(context: CollectionContext, view: CollectionView) {
        self.context = context
        self.collectionView = view
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override func loadView() {
        editor.rowTemplates = FilterPredicates.templates(context.schema)
        editor.nestingMode = .compound
        editor.canRemoveAllRows = false
        editor.target = self
        editor.action = #selector(changed)
        scroll.documentView = editor
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let clear = NSButton(title: "Clear Filters", target: self, action: #selector(clearAll))
        clear.controlSize = .small
        clear.bezelStyle = .push
        let root = NSView()
        for v in [scroll, clear] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            clear.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            clear.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            clear.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
        view = root
        load()
        NotificationCenter.default.addObserver(self, selector: #selector(valueChanged(_:)), name: FilterValueRelay.didChange, object: nil)
    }

    @objc private func valueChanged(_ note: Notification) {
        guard let v = note.object as? NSView, v.isDescendant(of: editor) else { return }
        editor.reloadPredicate()
        changed()
    }

    /// The editor's rows as it shows them and what it reads back (`-BitShow filters`).
    public func report() -> [String] {
        _ = view
        var out = ["rows=\(editor.numberOfRows) templates=\(editor.rowTemplates.count) size=\(preferredContentSize)"]
        for r in 0..<editor.numberOfRows {
            let titles = editor.displayValues(forRow: r).map { v -> String in
                switch v {
                case let item as NSMenuItem: return item.title
                case let str as String: return str
                case let field as NSTextField: return "[\(field.stringValue)]"
                case let d as NSDatePicker: return "[\(DailyNotes.isoDate(d.dateValue))]"
                default: return "\(type(of: v))"
                }
            }
            out.append("row \(r): " + titles.joined(separator: " "))
        }
        let back = FilterPredicates.filters(from: editor.predicate, schema: context.schema)
        out.append("reads back: match=\(back.match) " + back.filters.map { CollectionSupport.describe($0, schema: context.schema) }.joined(separator: "; "))
        out.append("view has: match=\(collectionView.match) " + collectionView.filters.map { CollectionSupport.describe($0, schema: context.schema) }.joined(separator: "; "))
        return out
    }

    /// The view's filters into the editor (no filter yet: one empty row to start from).
    private func load() {
        applying = true
        var predicate = FilterPredicates.predicate(collectionView, schema: context.schema)
        if predicate.subpredicates.isEmpty, let first = FilterPredicates.starter(context.schema) {
            predicate = NSCompoundPredicate(type: predicate.compoundPredicateType, subpredicates: [first])
        }
        editor.objectValue = predicate
        applying = false
        fit()
    }

    /// The popover grows with the rows (up to 12, then the editor scrolls).
    private func fit() {
        let rows = CGFloat(min(max(editor.numberOfRows, 2), 12))
        let height = rows * editor.rowHeight + 2
        scroll.frame.size.height = height
        let width = max(560, editor.fittingSize.width)
        preferredContentSize = NSSize(width: width, height: height + 8 + 8 + 22 + 10)
        if let constraint = scroll.constraints.first(where: { $0.firstAttribute == .height }) {
            constraint.constant = height
        } else {
            scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        }
        editor.frame.size = NSSize(width: width, height: CGFloat(editor.numberOfRows) * editor.rowHeight)
    }

    @objc private func changed() {
        guard !applying else { return }
        save(FilterPredicates.filters(from: editor.predicate, schema: context.schema))
        fit()
    }

    @objc private func clearAll() {
        save((CollectionView.Match.all, []))
        load()
    }

    private func save(_ result: (match: CollectionView.Match, filters: [CollectionView.Filter])) {
        guard result.match != collectionView.match || result.filters != collectionView.filters else { return }
        collectionView.match = result.match
        collectionView.filters = result.filters
        CollectionSupport.save(collectionView, in: context)
    }
}

/// Filters as predicates and back, and the editor's row templates. A
/// filter is `<key> == {op, value}`; the compound is All (AND) or Any (OR).
nonisolated public enum FilterPredicates {
    public typealias Filter = CollectionView.Filter
    public typealias Op = Filter.Op

    static func encode(_ f: Filter) -> NSPredicate {
        var constant: [String: String] = ["op": f.op.rawValue]
        if let v = f.value { constant["value"] = v }
        return NSComparisonPredicate(leftExpression: NSExpression(forKeyPath: f.key), rightExpression: NSExpression(forConstantValue: constant),
                                     modifier: .direct, type: .equalTo, options: [])
    }

    static func decode(_ p: NSPredicate) -> Filter? {
        guard let c = p as? NSComparisonPredicate, c.leftExpression.expressionType == .keyPath,
              let constant = c.rightExpression.constantValue as? [String: String], let op = constant["op"].flatMap(Op.init(rawValue:)) else { return nil }
        return Filter(key: c.leftExpression.keyPath, op: op, value: constant["value"])
    }

    /// A view's filters as the editor's compound (filters on columns that are gone are left out).
    public static func predicate(_ view: CollectionView, schema: [PropDef]) -> NSCompoundPredicate {
        let keys = Set(schema.map(\.key)).union(["title"])
        let subs = view.filters.filter { keys.contains($0.key) }.map(encode)
        return NSCompoundPredicate(type: view.match == .any ? .or : .and, subpredicates: subs)
    }

    /// The editor's predicate as filters (nested groups flattened; an op that
    /// takes a value but has none is kept, it matches everything).
    public static func filters(from predicate: NSPredicate?, schema: [PropDef]) -> (match: CollectionView.Match, filters: [Filter]) {
        guard let predicate else { return (.all, []) }
        func flatten(_ p: NSPredicate) -> [Filter] {
            if let c = p as? NSCompoundPredicate { return (c.subpredicates as? [NSPredicate] ?? []).flatMap(flatten) }
            return decode(p).map { [$0] } ?? []
        }
        let match: CollectionView.Match = (predicate as? NSCompoundPredicate)?.compoundPredicateType == .or ? .any : .all
        return (match, flatten(predicate))
    }

    /// The row a new filter starts as: the first column's first op.
    static func starter(_ schema: [PropDef]) -> NSPredicate? {
        let def = schema.first
        let op = Filter.ops(for: def?.type).first ?? .contains
        return encode(Filter(key: def?.key ?? "title", op: op, value: nil))
    }

    /// The All/Any row, then per property (Name first) a template for each kind of value its ops take.
    static func templates(_ schema: [PropDef]) -> [NSPredicateEditorRowTemplate] {
        var out: [NSPredicateEditorRowTemplate] = [
            NSPredicateEditorRowTemplate(compoundTypes: [NSNumber(value: NSCompoundPredicate.LogicalType.and.rawValue),
                                                         NSNumber(value: NSCompoundPredicate.LogicalType.or.rawValue)]),
        ]
        var names = Set<String>()
        let props: [(key: String, name: String, def: PropDef?)] = schema.map { ($0.key, $0.name, $0) } + [("title", "Name", nil)]
        for (key, rawName, def) in props {
            // Two columns with one name would merge in the editor's popup: the second gets a number.
            var name = rawName.isEmpty ? "Untitled" : rawName
            var n = 2
            while names.contains(name.lowercased()) { name = "\(rawName) \(n)"; n += 1 }
            names.insert(name.lowercased())
            let ops = Filter.ops(for: def?.type)
            let valued = ops.filter(\.takesValue), bare = ops.filter { !$0.takesValue }
            let kind: FilterRowTemplate.Value
            switch def?.type {
            case .number?: kind = .number
            case .date?: kind = .date
            case .select?, .multiSelect?: kind = def!.options.isEmpty ? .text : .options(def!.options)
            case .page?: kind = .page
            default: kind = .text
            }
            if !valued.isEmpty { out.append(FilterRowTemplate(key: key, name: name, type: def?.type, ops: valued, value: kind)) }
            if !bare.isEmpty { out.append(FilterRowTemplate(key: key, name: name, type: def?.type, ops: bare, value: .none)) }
        }
        // Name first in the property popup, then the columns.
        let name = out.filter { ($0 as? FilterRowTemplate)?.key == "title" }
        return [out[0]] + name + out.dropFirst().filter { ($0 as? FilterRowTemplate)?.key != "title" }
    }
}

/// Value controls in the editor's rows report here; the open editor listens.
final class FilterValueRelay: NSObject {
    static let shared = FilterValueRelay()
    static let didChange = Notification.Name("BitFilterValueChanged")
    @objc func changed(_ sender: Any?) { NotificationCenter.default.post(name: Self.didChange, object: sender) }
}

/// One property's row with a set of ops and one kind of value. Its popups
/// (property, op, an option) merge with the other templates' in the editor;
/// a text field, number field, date picker or page field is its own. (The
/// editor calls templates on the main thread; AppKit doesn't say so.)
nonisolated final class FilterRowTemplate: NSPredicateEditorRowTemplate, @unchecked Sendable {
    enum Value: Equatable, Sendable { case none, text, number, date, options([String]), page }
    let key: String
    let name: String
    let type: PropType?
    let ops: [CollectionView.Filter.Op]
    let value: Value
    private var views: [NSView]?

    init(key: String, name: String, type: PropType?, ops: [CollectionView.Filter.Op], value: Value) {
        self.key = key
        self.name = name
        self.type = type
        self.ops = ops
        self.value = value
        super.init(leftExpressions: [NSExpression(forKeyPath: key)], rightExpressions: [NSExpression(forConstantValue: "")],
                   modifier: .direct, operators: [NSNumber(value: NSComparisonPredicate.Operator.equalTo.rawValue)], options: 0)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    override func copy(with zone: NSZone? = nil) -> Any {
        FilterRowTemplate(key: key, name: name, type: type, ops: ops, value: value)
    }

    override var templateViews: [NSView] {
        if let views { return views }
        let (name, type, ops, value) = (self.name, self.type, self.ops, self.value)
        let made = MainActor.assumeIsolated { Self.makeViews(name: name, type: type, ops: ops, value: value) }
        views = made
        return made
    }

    @MainActor private static func makeViews(name: String, type: PropType?, ops: [CollectionView.Filter.Op], value: Value) -> [NSView] {
        let keyPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        keyPopup.addItem(withTitle: name)
        let opPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for op in ops { opPopup.addItem(withTitle: op.title(for: type)) }
        var out: [NSView] = [keyPopup, opPopup]
        switch value {
        case .none:
            break
        case .options(let options):
            let p = NSPopUpButton(frame: .zero, pullsDown: false)
            p.addItems(withTitles: options)
            out.append(p)
        case .date:
            let d = NSDatePicker()
            d.datePickerStyle = .textFieldAndStepper
            d.datePickerElements = .yearMonthDay
            d.dateValue = Date()
            d.sizeToFit()
            out.append(d)
        case .page:
            let c = NSComboBox()
            c.completes = true
            c.numberOfVisibleItems = 12
            let titles = (CollectionSupport.store?.summaries() ?? []).filter { $0.kind == .note || $0.kind == .collection }.map(\.displayTitle)
            var seen = Set<String>()
            c.addItems(withObjectValues: titles.filter { seen.insert($0).inserted })
            c.frame.size = NSSize(width: 180, height: 22)
            out.append(c)
        case .text, .number:
            let f = NSTextField()
            f.frame.size = NSSize(width: value == .number ? 90 : 160, height: 22)
            f.placeholderString = value == .number ? "Number" : "Text"
            if value == .number { f.alignment = .right }
            out.append(f)
        }
        // A typed value or a picked date: the editor reads its rows again (`reloadPredicate`).
        if out.count > 2, let control = out[2] as? NSControl, !(control is NSPopUpButton) {
            control.target = FilterValueRelay.shared
            control.action = #selector(FilterValueRelay.changed(_:))
        }
        return out
    }

    override func match(for predicate: NSPredicate) -> Double {
        guard let f = FilterPredicates.decode(predicate), f.key == key, ops.contains(f.op) else { return 0 }
        return 1
    }

    override func setPredicate(_ predicate: NSPredicate) {
        guard let f = FilterPredicates.decode(predicate) else { return }
        let views = templateViews
        let i = ops.firstIndex(of: f.op)
        MainActor.assumeIsolated {
            (views[0] as? NSPopUpButton)?.selectItem(at: 0)
            if let i { (views[1] as? NSPopUpButton)?.selectItem(at: i) }
            switch views.count > 2 ? views[2] : nil {
            case let p as NSPopUpButton: if let v = f.value { p.selectItem(withTitle: v) }
            case let d as NSDatePicker: d.dateValue = f.value.flatMap { DailyNotes.date(fromISO: $0) } ?? Date()
            case let c as NSComboBox:
                let ref = f.value.flatMap(PageRef.init(markdown:))
                c.stringValue = ref.map { CollectionSupport.title(of: $0.id) ?? $0.title } ?? ""
            case let t as NSTextField: t.stringValue = f.value ?? ""
            default: break
            }
        }
    }

    override func predicate(withSubpredicates subpredicates: [NSPredicate]?) -> NSPredicate {
        let views = templateViews
        let (index, v): (Int, String?) = MainActor.assumeIsolated {
            let i = max(0, (views[1] as? NSPopUpButton)?.indexOfSelectedItem ?? 0)
            switch views.count > 2 ? views[2] : nil {
            case let p as NSPopUpButton: return (i, p.titleOfSelectedItem)
            case let d as NSDatePicker: return (i, DailyNotes.isoDate(d.dateValue))
            case let c as NSComboBox:
                // A page by its title (any case); a title nothing has stays as typed and matches nothing.
                let typed = c.stringValue.trimmingCharacters(in: .whitespaces)
                let hit = CollectionSupport.store?.summaries().first { $0.title.caseInsensitiveCompare(typed) == .orderedSame }
                return (i, hit.map { PageRef(id: $0.id, title: $0.title).markdown } ?? (typed.isEmpty ? nil : typed))
            case let t as NSTextField:
                let s = PageText.nfc(t.stringValue).trimmingCharacters(in: .whitespaces)
                return (i, s.isEmpty ? nil : s)
            default: return (i, nil)
            }
        }
        return FilterPredicates.encode(CollectionView.Filter(key: key, op: ops[min(index, ops.count - 1)], value: v))
    }
}
#endif
