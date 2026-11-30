import UIKit
import BitKit
import BitTextKit

/// A view's filters on iPhone (M6-3): a stock inset-grouped sheet, one row
/// per filter with menus for the property, the condition and the value,
/// then Add Filter, and All / Any when there are several. Every change is
/// saved at once (the rows behind the sheet follow), so Done only closes.
final class FilterSheet: UITableViewController {
    private let collectionId: String
    private let viewId: String
    /// The collection as it is now (the screen's latest snapshot).
    private let context: () -> CollectionContext?
    private let today: () -> String
    private var collectionView: CollectionView

    init(view: CollectionView, collectionId: String, context: @escaping () -> CollectionContext?, today: @escaping () -> String) {
        self.collectionView = view
        self.viewId = view.id
        self.collectionId = collectionId
        self.context = context
        self.today = today
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    static func present(from host: UIViewController, view: CollectionView, collectionId: String,
                        context: @escaping () -> CollectionContext?, today: @escaping () -> String) {
        let nav = UINavigationController(rootViewController: FilterSheet(view: view, collectionId: collectionId, context: context, today: today))
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        host.present(nav, animated: true)
    }

    private var schema: [PropDef] { context()?.schema ?? [] }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Filters"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem?.style = .prominent
        tableView.register(FilterCell.self, forCellReuseIdentifier: FilterCell.id)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.keyboardDismissMode = .onDrag
    }

    /// Writes the view and redraws the sheet.
    private func save(_ change: (inout CollectionView) -> Void) {
        guard let ctx = context() else { return }
        var v = ctx.views.first { $0.id == viewId } ?? collectionView
        change(&v)
        collectionView = v
        CollectionSupport.save(v, in: ctx)
        tableView.reloadData()
    }

    // MARK: - Sections: All/Any (with two or more), the filters, Add Filter, Clear

    private enum Row { case match, filter(Int), add, clear }
    private var sections: [[Row]] {
        var out: [[Row]] = []
        if collectionView.filters.count > 1 { out.append([.match]) }
        out.append(collectionView.filters.indices.map { .filter($0) } + [.add])
        if !collectionView.filters.isEmpty { out.append([.clear]) }
        return out
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sections[section].count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard case .add? = sections[section].last else { return nil }
        let f = collectionView.filters
        if f.isEmpty { return "Add a filter to show only the pages that pass it." }
        return f.count > 1 && collectionView.match == .any ? "Pages that pass any one filter show." : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        switch sections[ip.section][ip.row] {
        case .match:
            let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: ip)
            var c = UIListContentConfiguration.cell()
            c.text = "Show Pages Matching"
            cell.contentConfiguration = c
            let b = UIButton(type: .system)
            b.showsMenuAsPrimaryAction = true
            b.changesSelectionAsPrimaryAction = true
            b.menu = UIMenu(children: CollectionView.Match.allCases.map { m in
                UIAction(title: m == .all ? "All Filters" : "Any Filter", state: collectionView.match == m ? .on : .off) { [weak self] _ in
                    self?.save { $0.match = m }
                }
            })
            b.sizeToFit()
            cell.accessoryView = b
            cell.selectionStyle = .none
            return cell
        case .filter(let i):
            let cell = tableView.dequeueReusableCell(withIdentifier: FilterCell.id, for: ip) as! FilterCell
            configure(cell, filter: i)
            return cell
        case .add:
            let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: ip)
            cell.accessoryView = nil
            cell.contentConfiguration = nil
            cell.contentView.subviews.forEach { $0.removeFromSuperview() }
            var c = UIButton.Configuration.plain()
            c.title = "Add Filter"
            c.image = UIImage(systemName: "plus.circle.fill")
            c.imagePadding = 10
            c.contentInsets = .zero
            c.baseForegroundColor = .tintColor
            let b = UIButton(configuration: c)
            b.contentHorizontalAlignment = .leading
            b.showsMenuAsPrimaryAction = true
            b.menu = UIMenu(title: "Filter By", children: properties().map { key, name, type in
                UIAction(title: name, image: UIImage(systemName: type?.symbol ?? "textformat")) { [weak self] _ in self?.add(key) }
            })
            b.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                b.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                b.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                b.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                b.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            ])
            cell.selectionStyle = .none
            return cell
        case .clear:
            let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: ip)
            cell.contentView.subviews.forEach { $0.removeFromSuperview() }
            cell.accessoryView = nil
            var c = UIListContentConfiguration.cell()
            c.text = "Clear Filters"
            c.textProperties.color = .systemRed
            cell.contentConfiguration = c
            cell.selectionStyle = .default
            return cell
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt ip: IndexPath) {
        tableView.deselectRow(at: ip, animated: true)
        if case .clear = sections[ip.section][ip.row] { save { $0.filters = [] } }
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt ip: IndexPath) -> Bool {
        if case .clear = sections[ip.section][ip.row] { return true }
        return false
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .filter(let i) = sections[ip.section][ip.row] else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, _, done in
            self?.save { if i < $0.filters.count { $0.filters.remove(at: i) } }
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    // MARK: - Filters

    /// Name, then the collection's properties.
    private func properties() -> [(key: String, name: String, type: PropType?)] {
        [("title", "Name", nil)] + schema.map { ($0.key, $0.name, $0.type) }
    }

    private func def(_ key: String) -> PropDef? { schema.first { $0.key == key } }

    /// A new filter on a property: its first condition, with a value that
    /// doesn't hide everything at once (an option, today, a checked box).
    private func fresh(_ key: String) -> CollectionView.Filter {
        let d = def(key)
        switch d?.type {
        case .select?, .multiSelect?:
            return .init(key: key, op: CollectionView.Filter.ops(for: d?.type).first!, value: d?.options.first)
        case .date?: return .init(key: key, op: .is, value: today())
        case .page?: return .init(key: key, op: .isNotEmpty)
        default: return .init(key: key, op: CollectionView.Filter.ops(for: d?.type).first!)
        }
    }

    private func add(_ key: String) {
        save { $0.filters.append(fresh(key)) }
    }

    private func configure(_ cell: FilterCell, filter i: Int) {
        guard i < collectionView.filters.count else { return }
        let f = collectionView.filters[i]
        let d = def(f.key)
        let type = d?.type
        let name = f.key == "title" ? "Name" : d?.name ?? f.key
        let update: (@escaping (inout CollectionView.Filter) -> Void) -> Void = { [weak self] change in
            self?.save { v in if i < v.filters.count { change(&v.filters[i]) } }
        }
        let property = UIMenu(title: "Filter By", children: properties().map { key, title, t in
            UIAction(title: title, image: UIImage(systemName: t?.symbol ?? "textformat"), state: key == f.key ? .on : .off) { [weak self] _ in
                guard let self, key != f.key else { return }
                let new = self.fresh(key)
                update { $0 = new }
            }
        })
        let ops = UIMenu(children: CollectionView.Filter.ops(for: type).map { op in
            UIAction(title: op.title(for: type), state: op == f.op ? .on : .off) { [weak self] _ in
                guard op != f.op else { return }
                let keep = op.takesValue && f.op.takesValue
                let value = keep ? f.value : (op.takesValue ? self?.fresh(f.key).value : nil)
                update { $0.op = op; $0.value = value }
            }
        })
        var value: FilterCell.Value = .none
        if f.op.takesValue {
            switch type {
            case .select?, .multiSelect?:
                let options = (d?.options ?? []) + ((f.value.map { [$0] } ?? []).filter { !(d?.options ?? []).contains($0) })
                value = .menu(f.value ?? "Choose", UIMenu(children: options.map { o in
                    UIAction(title: o, state: o == f.value ? .on : .off) { _ in update { $0.value = o } }
                }))
            case .date?:
                let shown = f.value.flatMap { DailyNotes.date(fromISO: $0) }?.formatted(date: .abbreviated, time: .omitted) ?? "Choose"
                value = .button(shown) { [weak self] in
                    self?.presentFitting(DateSheet(iso: f.value) { iso in if let iso { update { $0.value = iso } } })
                }
            case .page?:
                let ref = f.value.flatMap(PageRef.init(markdown:))
                let shown = ref.map { CollectionSupport.title(of: $0.id) ?? $0.title } ?? "Choose"
                value = .button(shown.isEmpty ? PageText.untitled : shown) { [weak self] in
                    guard let self else { return }
                    PageLinkSheet.present(from: self, title: name, chosen: ref.map { [$0] } ?? [], multiple: false) { refs in
                        if let r = refs.first { update { $0.value = r.markdown } }
                    }
                }
            default:
                value = .field(f.value ?? "", type ?? .text) { text in
                    let t = PageText.nfc(text).trimmingCharacters(in: .whitespaces)
                    update { $0.value = t.isEmpty ? nil : t }
                }
            }
        }
        cell.configure(property: name, symbol: type?.symbol ?? "textformat", propertyMenu: property,
                       op: f.op.title(for: type), opMenu: ops, value: value)
    }
}

/// One filter: the property and condition as menu buttons on the first
/// line, the value (a menu, a field or a button) under them.
private final class FilterCell: UITableViewCell, UITextFieldDelegate {
    static let id = "filter"
    enum Value {
        case none
        case menu(String, UIMenu)
        case button(String, () -> Void)
        case field(String, PropType, (String) -> Void)
    }

    private let property = UIButton(type: .system)
    private let op = UIButton(type: .system)
    private let valueButton = UIButton(type: .system)
    private let field = UITextField()
    private let line = UIStackView()
    private let stack = UIStackView()
    private var tapped: (() -> Void)?
    private var committed: ((String) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        for b in [property, op, valueButton] {
            b.contentHorizontalAlignment = .leading
            b.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        property.showsMenuAsPrimaryAction = true
        op.showsMenuAsPrimaryAction = true
        valueButton.addAction(UIAction { [weak self] _ in self?.tapped?() }, for: .primaryActionTriggered)
        field.font = .preferredFont(forTextStyle: .body)
        field.placeholder = "Value"
        field.clearButtonMode = .whileEditing
        field.delegate = self
        field.inlinePredictionType = .no
        field.writingToolsBehavior = .none
        line.axis = .horizontal
        line.spacing = 6
        line.alignment = .center
        line.addArrangedSubview(property)
        line.addArrangedSubview(op)
        line.addArrangedSubview(UIView())
        stack.axis = .vertical
        stack.spacing = 2
        stack.addArrangedSubview(line)
        stack.addArrangedSubview(valueButton)
        stack.addArrangedSubview(field)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            line.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            valueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func title(_ text: String, symbol: String? = nil, bold: Bool = false, color: UIColor = .label) -> UIButton.Configuration {
        var c = UIButton.Configuration.plain()
        c.attributedTitle = AttributedString(text, attributes: AttributeContainer([
            .font: bold ? UIFont.preferredFont(forTextStyle: .body).withWeight(.semibold) : UIFont.preferredFont(forTextStyle: .body)]))
        c.image = symbol.map { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)) } ?? nil
        c.imagePadding = 6
        c.baseForegroundColor = color
        c.contentInsets = .zero
        c.titleLineBreakMode = .byTruncatingTail
        // A pull-down's chevron, as the stock buttons in a list show it.
        c.indicator = .popup
        return c
    }

    func configure(property name: String, symbol: String, propertyMenu: UIMenu, op opTitle: String, opMenu: UIMenu, value: Value) {
        property.configuration = Self.title(name, bold: true)
        property.menu = propertyMenu
        property.accessibilityLabel = "Property, \(name)"
        op.configuration = Self.title(opTitle, color: .secondaryLabel)
        op.menu = opMenu
        op.accessibilityLabel = "Condition, \(opTitle)"
        valueButton.isHidden = true
        field.isHidden = true
        tapped = nil
        committed = nil
        switch value {
        case .none: break
        case .menu(let shown, let menu):
            valueButton.isHidden = false
            valueButton.configuration = Self.title(shown, color: .tintColor)
            valueButton.menu = menu
            valueButton.showsMenuAsPrimaryAction = true
        case .button(let shown, let action):
            valueButton.isHidden = false
            var c = Self.title(shown, color: .tintColor)
            c.indicator = .none
            valueButton.configuration = c
            valueButton.menu = nil
            valueButton.showsMenuAsPrimaryAction = false
            tapped = action
        case .field(let text, let type, let commit):
            field.isHidden = false
            if !field.isFirstResponder { field.text = text }
            field.keyboardType = type == .number ? .decimalPad : type == .url ? .URL : .default
            field.autocapitalizationType = .none
            field.returnKeyType = .done
            committed = commit
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    func textFieldDidEndEditing(_ textField: UITextField) { committed?(textField.text ?? "") }
}
