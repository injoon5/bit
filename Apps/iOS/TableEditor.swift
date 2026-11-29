import UIKit
import BitKit

/// The iPhone table editor (D8): a stock inset-grouped list. Columns first
/// (rename, align, delete, add), then one section per row with a field for
/// each column. Done writes the table back as markdown; Cancel leaves it.
final class TableEditorController: UITableViewController, UITextFieldDelegate {

    private var table: PipeTable
    private let save: (PipeTable) -> Void

    init(table: PipeTable, save: @escaping (PipeTable) -> Void) {
        self.table = table
        self.save = save
        super.init(style: .insetGrouped)
        title = "Table"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(FieldCell.self, forCellReuseIdentifier: "field")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "add")
        tableView.keyboardDismissMode = .interactive
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.view.endEditing(true)
            var t = self.table
            t.normalize()
            self.save(t)
            self.dismiss(animated: true)
        })
        done.style = .prominent
        navigationItem.rightBarButtonItems = [done, sortItem()]
    }

    private func sortItem() -> UIBarButtonItem {
        UIBarButtonItem(image: UIImage(systemName: "arrow.up.arrow.down"), menu: UIMenu(title: "Sort By", children: [
            UIDeferredMenuElement.uncached { [weak self] done in
                guard let self else { return done([]) }
                var items: [UIMenuElement] = self.table.header.enumerated().flatMap { i, name -> [UIMenuElement] in
                    let n = name.isEmpty ? "Column \(i + 1)" : name
                    return [UIAction(title: "\(n), Ascending", state: self.table.sort == .init(column: i, descending: false) ? .on : .off) { [weak self] _ in
                        self?.table.sort = .init(column: i, descending: false)
                    }, UIAction(title: "\(n), Descending", state: self.table.sort == .init(column: i, descending: true) ? .on : .off) { [weak self] _ in
                        self?.table.sort = .init(column: i, descending: true)
                    }]
                }
                items.append(UIAction(title: "Don’t Sort", state: self.table.sort == nil ? .on : .off) { [weak self] _ in self?.table.sort = nil })
                done(items)
            },
        ]))
    }

    // MARK: - Sections: 0 = columns, 1…n = rows, last = Add Row

    override func numberOfSections(in tableView: UITableView) -> Int { table.rows.count + 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 { return table.columnCount + 1 }
        if section == table.rows.count + 1 { return 1 }
        return table.columnCount
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if section == 0 { return "Columns" }
        if section == table.rows.count + 1 { return nil }
        return "Row \(section)"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let s = indexPath.section, r = indexPath.row
        if (s == 0 && r == table.columnCount) || s == table.rows.count + 1 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "add", for: indexPath)
            var c = cell.defaultContentConfiguration()
            c.text = s == 0 ? "Add Column" : "Add Row"
            c.image = UIImage(systemName: "plus.circle.fill")
            c.textProperties.color = .tintColor
            cell.contentConfiguration = c
            return cell
        }
        let cell = tableView.dequeueReusableCell(withIdentifier: "field", for: indexPath) as! FieldCell
        cell.field.delegate = self
        cell.field.tag = s * 1000 + r
        if s == 0 {
            cell.configure(label: nil, text: table.header[r], placeholder: "Column \(r + 1)")
            cell.accessoryView = alignButton(column: r)
        } else {
            cell.configure(label: table.header[r].isEmpty ? "Column \(r + 1)" : table.header[r], text: table.rows[s - 1][r], placeholder: "")
            cell.accessoryView = nil
        }
        return cell
    }

    private func alignButton(column c: Int) -> UIButton {
        let icon = switch table.align[c] {
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        default: "text.alignleft"
        }
        let b = UIButton(type: .system)
        b.setImage(UIImage(systemName: icon), for: .normal)
        b.showsMenuAsPrimaryAction = true
        b.menu = UIMenu(title: "Align", children: [("Left", PipeTable.Align.left, "text.alignleft"), ("Center", .center, "text.aligncenter"),
                                                   ("Right", .right, "text.alignright")].map { title, a, img in
            UIAction(title: title, image: UIImage(systemName: img), state: table.align[c] == a ? .on : .off) { [weak self] _ in
                self?.table.align[c] = a
                self?.tableView.reloadRows(at: [IndexPath(row: c, section: 0)], with: .none)
            }
        })
        b.sizeToFit()
        b.accessibilityLabel = "Align column"
        return b
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if indexPath.section == 0, indexPath.row == table.columnCount {
            view.endEditing(true)
            table.header.append("")
            table.align.append(.none)
            for i in table.rows.indices { table.rows[i].append("") }
            if !table.widths.isEmpty { table.widths.append(table.widths.min() ?? 1) }
            tableView.reloadData()
            focus(IndexPath(row: table.columnCount - 1, section: 0))
        } else if indexPath.section == table.rows.count + 1 {
            view.endEditing(true)
            table.rows.append(Array(repeating: "", count: table.columnCount))
            tableView.insertSections([table.rows.count], with: .automatic)
            focus(IndexPath(row: 0, section: table.rows.count))
        } else {
            (tableView.cellForRow(at: indexPath) as? FieldCell)?.field.becomeFirstResponder()
        }
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let s = indexPath.section, r = indexPath.row
        if s == 0, r < table.columnCount, table.columnCount > 1 {
            return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: "Delete Column") { [weak self] _, _, done in
                guard let self else { return done(false) }
                self.view.endEditing(true)
                self.table.header.remove(at: r)
                self.table.align.remove(at: r)
                for i in self.table.rows.indices { self.table.rows[i].remove(at: r) }
                if r < self.table.widths.count { self.table.widths.remove(at: r) }
                if let sort = self.table.sort { self.table.sort = sort.column == r ? nil : sort.column > r ? .init(column: sort.column - 1, descending: sort.descending) : sort }
                tableView.reloadData()
                done(true)
            }])
        }
        guard s >= 1, s <= table.rows.count else { return nil }
        let delete = UIContextualAction(style: .destructive, title: "Delete Row") { [weak self] _, _, done in
            guard let self else { return done(false) }
            self.view.endEditing(true)
            self.table.rows.remove(at: s - 1)
            tableView.reloadData()
            done(true)
        }
        let insert = UIContextualAction(style: .normal, title: "Insert Below") { [weak self] _, _, done in
            guard let self else { return done(false) }
            self.view.endEditing(true)
            self.table.rows.insert(Array(repeating: "", count: self.table.columnCount), at: s)
            tableView.reloadData()
            self.focus(IndexPath(row: 0, section: s + 1))
            done(true)
        }
        insert.backgroundColor = .systemBlue
        return UISwipeActionsConfiguration(actions: [delete, insert])
    }

    private func focus(_ ip: IndexPath) {
        DispatchQueue.main.async { [weak self] in
            self?.tableView.scrollToRow(at: ip, at: .middle, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                (self?.tableView.cellForRow(at: ip) as? FieldCell)?.field.becomeFirstResponder()
            }
        }
    }

    // MARK: - Fields

    func textFieldDidChangeSelection(_ textField: UITextField) {}

    func textFieldDidEndEditing(_ textField: UITextField) { store(textField) }

    private func store(_ f: UITextField) {
        let s = f.tag / 1000, r = f.tag % 1000
        let value = PageText.nfc(f.text ?? "")
        if s == 0, r < table.columnCount {
            table.header[r] = value
        } else if s >= 1, s <= table.rows.count, r < table.columnCount {
            table.rows[s - 1][r] = value
        }
    }

    /// Return moves to the next field, like a form.
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        store(textField)
        let s = textField.tag / 1000, r = textField.tag % 1000
        var next = IndexPath(row: r + 1, section: s)
        if s == 0 ? r + 1 >= table.columnCount : r + 1 >= table.columnCount { next = IndexPath(row: 0, section: s + 1) }
        if next.section <= table.rows.count, let cell = tableView.cellForRow(at: next) as? FieldCell {
            cell.field.becomeFirstResponder()
        } else if next.section <= table.rows.count {
            focus(next)
        } else {
            textField.resignFirstResponder()
        }
        return false
    }
}

/// A list cell with a text field (and, for rows, the column's name before it).
private final class FieldCell: UITableViewCell {
    let field = UITextField()
    private let label = UILabel()
    private var labelWidth: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .none
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .next
        field.autocapitalizationType = .sentences
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.inlinePredictionType = .no
        field.writingToolsBehavior = .none
        let stack = UIStackView(arrangedSubviews: [label, field])
        stack.spacing = 12
        stack.alignment = .firstBaseline
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        labelWidth = label.widthAnchor.constraint(equalToConstant: 96)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            labelWidth,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(label text: String?, text value: String, placeholder: String) {
        label.text = text
        label.isHidden = text == nil
        field.text = value
        field.placeholder = placeholder
        field.accessibilityLabel = text ?? placeholder
    }
}
