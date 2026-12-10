import UIKit
import BitKit
import BitTextKit

/// A page's properties on iPhone (Q-E): a labeled two-column grid under the
/// title, hidden when the page has none. The label's menu renames, retypes or
/// removes; the value is the stock control for its type (a field, a menu
/// button, the date sheet, a checkbox). Add Property is the last row.
///
/// Add Property opens a sheet whose name suggestions come from the
/// vault's registry, a known name bringing its type; a loose page's
/// select offers the options that name has anywhere; Reorder… (in a label's
/// menu) is a stock reorder list.
final class PropertiesGridView: UIView, UITextFieldDelegate {
    private var grid = PropertyGrid()
    private var items: [PropertyGrid.Item] { grid.items }
    private var labels: [UIButton] = []
    private var values: [UIView] = []
    private let add = UIButton(type: .system)
    weak var host: UIViewController?
    var onHeightChange: (() -> Void)?
    /// A page-link value's page was tapped.
    var onOpenPage: ((String) -> Void)?
    static let rowHeight: CGFloat = 34
    /// Each label and value takes taps over a 44 pt band (S-28): the rows stay
    /// 34 pt, so the grid takes taps 5 pt above its first row and below its
    /// last, and a tap goes to the row it is nearest.
    static let hitOutset: CGFloat = 5
    /// The label column: as wide as the longest name (S-29), at most 40 % of the grid.
    private var labelWidth: CGFloat = 112
    /// The values the views show, so a value change rebuilds only its own view (S-30).
    private var shownValues: [PropValue?] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium))
        c.title = "Add Property"
        c.imagePadding = 4
        c.baseForegroundColor = .tertiaryLabel
        c.contentInsets = .zero
        c.attributedTitle = AttributedString("Add Property", attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .footnote)]))
        add.configuration = c
        add.contentHorizontalAlignment = .leading
        add.addAction(UIAction { [weak self] _ in self?.presentAddSheet() }, for: .primaryActionTriggered)
        addSubview(add)
        accessibilityLabel = "Properties"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var fittingHeight: CGFloat { items.isEmpty ? 0 : CGFloat(items.count) * Self.rowHeight + 30 }

    func update(page: Page, collection: Page?) {
        switch grid.update(page: page, collection: collection) {
        case .unchanged: return
        case .values: updateValues()
        case .rows: rebuild()
        }
    }

    /// Only values changed (the same properties in the same order): each
    /// changed value's view is made again in place; the labels stay. A field
    /// being edited keeps its text (its value comes back as the same row).
    private func updateValues() {
        guard values.count == items.count else { return rebuild() }
        for (i, item) in items.enumerated() where i >= shownValues.count || shownValues[i] != item.value {
            guard !values[i].isFirstResponder else { continue }
            let v = valueView(item.def, item.value, index: i)
            insertSubview(v, aboveSubview: values[i])
            values[i].removeFromSuperview()
            values[i] = v
        }
        shownValues = items.map(\.value)
        setNeedsLayout()
    }

    /// Add Property (the page's … menu): New Property… opens the sheet; the
    /// vault's most used names this page lacks are one tap away.
    func addMenu() -> [CollectionSupport.MenuItem] {
        grid.addMenu(suggesting: 5) { [weak self] in self?.presentAddSheet() }
    }

    func presentAddSheet(typing: String = "") {
        let sheet = AddPropertySheet(suggestions: grid.suggestions(), collectionTitle: grid.collection?.displayTitle, typing: typing) { [weak self] name, type in
            self?.grid.addProperty(named: name, type: type)
        }
        host?.presentSheet(sheet)
    }

    /// Reorder…: a stock list in edit mode.
    func presentReorder() {
        let sheet = ReorderSheet(title: "Reorder Properties", items: items.map { ($0.def.key, $0.def.name, $0.def.type.symbol) }) { [weak self] keys in
            self?.grid.reorder(keys)
            self?.rebuild()
        }
        host?.presentSheet(sheet)
    }

    /// Prompts as alerts on the host (menus keep it weakly).
    private var ask: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, from: self?.host, done: done) }
    }

    private func rebuild() {
        labels.forEach { $0.removeFromSuperview() }
        values.forEach { $0.removeFromSuperview() }
        labels = []
        values = []
        for (i, item) in items.enumerated() {
            let label = UIButton(type: .system)
            var c = UIButton.Configuration.plain()
            c.image = UIImage(systemName: item.def.type.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11))
            c.imagePadding = 5
            c.attributedTitle = AttributedString(item.def.name, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .subheadline)]))
            c.baseForegroundColor = .secondaryLabel
            c.contentInsets = .zero
            c.titleLineBreakMode = .byTruncatingTail
            label.configuration = c
            label.contentHorizontalAlignment = .leading
            label.showsMenuAsPrimaryAction = true
            label.menu = labelMenu(i)
            addSubview(label)
            labels.append(label)
            let v = valueView(item.def, item.value, index: i)
            addSubview(v)
            values.append(v)
        }
        shownValues = items.map(\.value)
        measuredLabels = nil
        setNeedsLayout()
        onHeightChange?()
    }

    /// The longest label's width (its glyph, the gap and the name), measured once per rebuild.
    private var measuredLabels: CGFloat?
    /// The value column's width, and the width tags were last drawn for.
    private var valueWidth: CGFloat { max(40, (bounds.width > 0 ? bounds.width : (window?.bounds.width ?? 390) - 40) - labelWidth) }
    private var pillsWidth: CGFloat?

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.rowHeight
        if measuredLabels == nil {
            measuredLabels = labels.map { ceil($0.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: h)).width) }.max() ?? 0
        }
        // The label, 12 pt, then the value; never past 40 % of the width.
        labelWidth = min((measuredLabels ?? 0) + 12, (bounds.width * 0.4).rounded(.down))
        // Tags were drawn for another width (before the first layout, or a new label column): again.
        if let drawn = pillsWidth, abs(drawn - valueWidth) > 0.5 {
            pillsWidth = nil
            for (i, item) in items.enumerated() where item.def.type == .multiSelect && i < values.count {
                let v = valueView(item.def, item.value, index: i)
                insertSubview(v, aboveSubview: values[i])
                values[i].removeFromSuperview()
                values[i] = v
            }
        }
        for i in labels.indices {
            labels[i].frame = CGRect(x: 0, y: CGFloat(i) * h, width: labelWidth - 8, height: h)
            values[i].frame = CGRect(x: labelWidth, y: CGFloat(i) * h, width: bounds.width - labelWidth, height: h)
        }
        // The whole 30 pt under the grid takes the tap, not only the label's 24.
        add.frame = CGRect(x: 0, y: CGFloat(labels.count) * h, width: max(labelWidth, 112) + 60, height: 30)
    }

    // MARK: - 44 pt targets (S-28)

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: 0, dy: -Self.hitOutset).contains(point)
    }

    /// A tap in the rows goes to the nearest row's label or value (no gap
    /// between them, 5 pt past the first and last row); Add Property below.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01, self.point(inside: point, with: event) else { return nil }
        let rowsHeight = CGFloat(labels.count) * Self.rowHeight
        guard !labels.isEmpty, point.y < rowsHeight else {
            return super.hitTest(point, with: event)
        }
        let row = min(labels.count - 1, max(0, Int(floor(point.y / Self.rowHeight))))
        let target: UIView = point.x < labelWidth ? labels[row] : values[row]
        // Inside the target's own rect, at the touch's x, so a field places its caret there.
        let local = CGPoint(x: min(max(point.x - target.frame.minX, 0), target.bounds.width - 1), y: target.bounds.midY)
        return target.hitTest(local, with: event) ?? target
    }

    private func labelMenu(_ i: Int) -> UIMenu {
        let reorder: [CollectionSupport.MenuItem] = items.count > 1
            ? [.init("Reorder…", symbol: "arrow.up.arrow.down") { [weak self] in self?.presentReorder() }] : []
        return CollectionSupport.uiMenu(grid.labelMenu(i, reorder: reorder, ask: ask), title: items[i].def.name)
    }

    private func valueView(_ def: PropDef, _ value: PropValue?, index i: Int) -> UIView {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        func button(_ title: String, empty: Bool) -> UIButton {
            let b = UIButton(type: .system)
            var c = UIButton.Configuration.plain()
            c.attributedTitle = AttributedString(empty ? "Empty" : title, attributes: AttributeContainer([.font: font]))
            c.baseForegroundColor = empty ? .tertiaryLabel : .label
            c.contentInsets = .zero
            c.titleLineBreakMode = .byTruncatingTail
            b.configuration = c
            b.contentHorizontalAlignment = .leading
            b.accessibilityLabel = "\(def.name), \(empty ? "empty" : title)"
            return b
        }
        switch def.type {
        case .checkbox:
            let on = value?.bool == true
            let b = UIButton(type: .system)
            b.configuration = .checkbox(on)
            b.contentHorizontalAlignment = .leading
            b.accessibilityLabel = "\(def.name), \(on ? "checked" : "not checked")"
            b.addAction(UIAction { [weak self] _ in self?.grid.set(on ? nil : .checkbox(true), def) }, for: .primaryActionTriggered)
            return b
        case .select, .multiSelect:
            let text = value?.display ?? ""
            let b = button(text, empty: text.isEmpty)
            if def.type == .multiSelect, let pills = TagPills.image(value?.strings ?? [], font: font, maxWidth: valueWidth) {
                b.configuration?.attributedTitle = nil
                b.configuration?.image = pills          // tags as pills (D-24)
                pillsWidth = valueWidth
            }
            b.showsMenuAsPrimaryAction = true
            b.menu = CollectionSupport.optionsMenu(def, value: value, in: grid.context, ask: ask) { [weak self] in self?.grid.set($0, def) }
            return b
        case .page:
            // Page links: their current titles; a tap opens one, or Edit Links….
            let text = CollectionSupport.text(value)
            let b = button(text, empty: text.isEmpty)
            if !text.isEmpty { b.configuration?.baseForegroundColor = .link }
            let edit = { [weak self] in
                guard let self, let host = self.host else { return }
                PageLinkSheet.present(from: host, title: def.name, chosen: value?.pageRefs ?? [], multiple: true,
                                      excluding: self.grid.page?.id) { [weak self] refs in
                    self?.grid.set(CollectionCells.pageValue(refs), def)
                }
            }
            if text.isEmpty {
                b.addAction(UIAction { _ in edit() }, for: .primaryActionTriggered)
            } else {
                b.showsMenuAsPrimaryAction = true
                b.menu = CollectionCells.pageLinkMenu(value, name: def.name, open: { [weak self] id in self?.onOpenPage?(id) }, edit: edit)
            }
            return b
        case .date:
            // In words ("Oct 2"); the sheet edits the ISO date (D-26).
            let text = value?.string ?? ""
            let b = button(text.isEmpty ? "" : ValueDates.words(text), empty: text.isEmpty)
            b.addAction(UIAction { [weak self] _ in
                guard let host = self?.host else { return }
                host.presentFitting(DateSheet(iso: value?.string) { iso in self?.grid.set(iso.map { .date($0) }, def) })
            }, for: .primaryActionTriggered)
            return b
        default:
            let f = ValueTextField()
            // The values this property has on other pages, in the QuickType bar as you type.
            f.values = { [weak self] in
                guard let self, let page = self.grid.page else { return [] }
                return CollectionSupport.store?.propertyValues(name: def.name, key: def.key, collection: self.grid.collection?.id, excluding: page.id) ?? []
            }
            f.font = font
            f.text = value?.formatted ?? ""
            f.placeholder = "Empty"
            f.tag = i
            f.delegate = self
            f.configureForValue(def.type)
            f.textColor = def.type == .url ? .link : .label
            f.accessibilityLabel = def.name
            return f
        }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool { textField.resignFirstResponder(); return false }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard textField.tag < items.count else { return }
        textField.text = items[textField.tag].value?.display ?? ""
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        guard textField.tag < items.count, let id = grid.page?.id else { return }
        let (def, old) = items[textField.tag]
        switch CollectionSupport.commit(textField.text ?? "", def: def, old: old, onLoosePage: grid.onLoosePage, row: id) {
        case .invalid: textField.text = old?.formatted
        case .value(let new): textField.text = new?.formatted
        }
    }
}

extension UIButton.Configuration {
    /// A checkbox value: a filled check in the tint, or an empty square.
    static func checkbox(_ on: Bool) -> UIButton.Configuration {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: on ? "checkmark.square.fill" : "square")
        c.baseForegroundColor = on ? .tintColor : .tertiaryLabel
        c.contentInsets = .zero
        return c
    }
}

extension UITextField {
    /// A value field (the properties grid, a collection's table): Done, no
    /// smart punctuation, predictions or Writing Tools, the keyboard for its type.
    func configureForValue(_ type: PropType) {
        returnKeyType = .done
        smartQuotesType = .no
        smartDashesType = .no
        inlinePredictionType = .no
        writingToolsBehavior = .none
        keyboardType = type == .number ? .decimalPad : type == .url ? .URL : .default
        autocapitalizationType = type == .url ? .none : .sentences
    }
}

/// Multi-select values as tags (D-24): one pill, the same in the properties
/// grid, the collection table and the embeds (and drawn the same on the
/// Mac): the text at 0.92 of the cell's font size, medium, in the tint; the
/// tint at 14 % behind it (22 % in dark); the font's line height plus 2 high,
/// 7 pt each side, 6 pt continuous corners on all four, 4 pt apart. A pill that doesn't
/// fit is left out whole and the row ends in "+2" in `secondaryLabel` (the
/// first is shortened if even it is too wide). Drawn into one image (light
/// and dark variants) so the value can stay the stock menu button it is.
enum TagPills {
    /// Rows share tags, and a table or block draws the same pills again on
    /// every refresh: two renders each cost ~0.5 ms.
    private static let cache = NSCache<NSString, UIImage>()
    static let padding: CGFloat = 7
    static let gap: CGFloat = 4
    static let radius: CGFloat = 6
    /// A clear point around the drawing: the button's image view clips at its
    /// bounds, which cut the first pill's left corners flat (the owner's note).
    static let edge: CGFloat = 1

    /// `font` is the cell's font (the pills take 0.92 of its size).
    static func image(_ tags: [String], font: UIFont, maxWidth: CGFloat) -> UIImage? {
        guard !tags.isEmpty, maxWidth > 0 else { return nil }
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
        let key = "\(tags.joined(separator: "\u{1}"))|\(maxWidth)|\(font.pointSize)|\(scale)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = render(tags, font: font, maxWidth: maxWidth, scale: scale)
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    /// Which pills fit in `maxWidth` (each whole), and the "+N" for the rest.
    static func layout(_ widths: [CGFloat], maxWidth: CGFloat, moreWidth: (Int) -> CGFloat) -> (shown: Int, more: Int) {
        var x: CGFloat = 0
        for (i, w) in widths.enumerated() {
            let rest = widths.count - i - 1
            // Room for this pill, and for "+N" after it if any are left.
            let need = x + w + (rest > 0 ? gap + moreWidth(rest) : 0)
            if need > maxWidth { return (i, widths.count - i) }
            x += w + gap
        }
        return (widths.count, 0)
    }

    private static func render(_ tags: [String], font cellFont: UIFont, maxWidth fullWidth: CGFloat, scale: CGFloat) -> UIImage? {
        let maxWidth = fullWidth - 2 * edge
        let font = UIFont.systemFont(ofSize: (cellFont.pointSize * 0.92).rounded(.toNearestOrEven), weight: .medium)
        let h = ceil(font.lineHeight) + 2
        let moreFont = UIFont.systemFont(ofSize: font.pointSize)
        func moreText(_ n: Int) -> String { "+\(n)" }
        func moreWidth(_ n: Int) -> CGFloat { ceil((moreText(n) as NSString).size(withAttributes: [.font: moreFont]).width) }
        let widths = tags.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + 2 * padding }
        var (shown, more) = layout(widths, maxWidth: maxWidth, moreWidth: moreWidth)
        // Not even the first fits: it is shortened to what is left beside "+N".
        let shortenFirst = shown == 0
        if shortenFirst { shown = 1; more = tags.count - 1 }
        var rects: [CGRect] = []
        var x: CGFloat = edge
        for i in 0..<shown {
            var w = widths[i]
            if shortenFirst { w = max(2 * padding + 8, min(w, maxWidth - (more > 0 ? gap + moreWidth(more) : 0))) }
            rects.append(CGRect(x: x, y: edge, width: w, height: h))
            x += w + gap
        }
        let moreRect = more > 0 ? CGRect(x: x, y: edge, width: moreWidth(more), height: h) : nil
        let width = (moreRect?.maxX ?? max(edge + 1, x - gap)) + edge
        let size = CGSize(width: ceil(min(fullWidth, width)), height: h + 2 * edge)

        let asset = UIImageAsset()
        var base: UIImage?
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { t in
                t.userInterfaceStyle = style
                t.displayScale = scale
            }
            let tint = UIColor.tintColor.resolvedColor(with: traits)
            let fill = tint.withAlphaComponent(style == .dark ? 0.22 : 0.14)
            let secondary = UIColor.secondaryLabel.resolvedColor(with: traits)
            let format = UIGraphicsImageRendererFormat(for: traits)
            format.scale = scale
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                for (i, r) in rects.enumerated() {
                    fill.setFill()
                    UIBezierPath(roundedRect: r, cornerRadius: radius).fill()   // continuous by default in UIKit
                    let text = NSAttributedString(string: tags[i], attributes: [.font: font, .foregroundColor: tint, .paragraphStyle: style])
                    let textRect = CGRect(x: r.minX + padding, y: r.minY + (r.height - font.lineHeight) / 2,
                                          width: r.width - 2 * padding, height: font.lineHeight)
                    text.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                }
                if let moreRect {
                    let text = NSAttributedString(string: moreText(more), attributes: [.font: moreFont, .foregroundColor: secondary])
                    text.draw(at: CGPoint(x: moreRect.minX, y: moreRect.minY + (moreRect.height - moreFont.lineHeight) / 2))
                }
            }
            asset.register(image.withRenderingMode(.alwaysOriginal), with: traits)
            if base == nil { base = image }
        }
        return asset.image(with: UITraitCollection.current.modifyingTraits { $0.displayScale = scale })
    }
}

/// Add Property on iPhone: the name, its type, and the vault's names
/// as suggestions under them (filtered as you type; a tap adds one with its
/// type). Typing a known name sets its type; Return or Add adds.
final class AddPropertySheet: UITableViewController, UITextFieldDelegate {
    private let all: [PropertyInfo]
    private var shown: [PropertyInfo]
    private let collectionTitle: String?
    private let done: (String, PropType) -> Void
    private let field = UITextField()
    private var type: PropType = .text
    private var typeChosen = false
    private let typeButton = UIButton(type: .system)

    private let typing: String

    init(suggestions: [PropertyInfo], collectionTitle: String?, typing: String = "", done: @escaping (String, PropType) -> Void) {
        all = suggestions
        shown = suggestions
        self.typing = typing
        self.collectionTitle = collectionTitle
        self.done = done
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "New Property"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Add", primaryAction: UIAction { [weak self] _ in self?.commit() })
        navigationItem.rightBarButtonItem?.style = .prominent
        navigationItem.rightBarButtonItem?.isEnabled = false
        field.placeholder = "Name"
        field.font = .preferredFont(forTextStyle: .body)
        field.clearButtonMode = .whileEditing
        field.returnKeyType = .done
        field.autocapitalizationType = .words
        field.smartQuotesType = .no
        field.inlinePredictionType = .no
        field.writingToolsBehavior = .none
        field.delegate = self
        field.addAction(UIAction { [weak self] _ in self?.nameChanged() }, for: .editingChanged)
        if !typing.isEmpty { field.text = typing }
        typeButton.showsMenuAsPrimaryAction = true
        typeButton.changesSelectionAsPrimaryAction = true
        updateTypeMenu()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.keyboardDismissMode = .onDrag
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        field.becomeFirstResponder()
        if !typing.isEmpty { nameChanged() }
    }

    private func updateTypeMenu() {
        typeButton.menu = UIMenu(children: PropType.allCases.map { t in
            UIAction(title: t.title, image: UIImage(systemName: t.symbol), state: t == type ? .on : .off) { [weak self] _ in
                self?.type = t
                self?.typeChosen = true
            }
        })
    }

    private func nameChanged() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespaces)
        navigationItem.rightBarButtonItem?.isEnabled = !text.isEmpty
        // A typed name isn't dropped by a swipe down (Cancel or Add decide).
        isModalInPresentation = !text.isEmpty
        navigationController?.isModalInPresentation = !text.isEmpty
        // A known name brings the type the vault uses for it (unless you picked one).
        if !typeChosen, let info = all.first(where: { $0.id == text.lowercased() }), info.type != type {
            type = info.type
            updateTypeMenu()
        }
        shown = text.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(text) }
        tableView.reloadSections(IndexSet(integer: 2), with: .none)
    }

    private func commit() {
        let text = (field.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        done(text, type)
        dismiss(animated: true)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool { commit(); return false }

    override func numberOfSections(in tableView: UITableView) -> Int { 3 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 2 ? shown.count : 1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 2 && !shown.isEmpty ? "Used in Your Notes" : nil
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        section == 0 ? collectionTitle.map { "Every page in \($0) gets this property." } : nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.contentView.subviews.filter { $0 === field || $0 === typeButton }.forEach { $0.removeFromSuperview() }
        cell.accessoryView = nil
        cell.selectionStyle = .default
        var c = UIListContentConfiguration.cell()
        switch indexPath.section {
        case 0:
            c.text = nil
            cell.selectionStyle = .none
            field.translatesAutoresizingMaskIntoConstraints = false
            cell.contentView.addSubview(field)
            NSLayoutConstraint.activate([
                field.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                field.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                field.topAnchor.constraint(equalTo: cell.contentView.topAnchor),
                field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor),
                field.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            ])
        case 1:
            c.text = "Type"
            cell.selectionStyle = .none
            typeButton.sizeToFit()
            cell.accessoryView = typeButton
        default:
            let info = shown[indexPath.row]
            c.text = info.name
            c.secondaryText = info.type.title
            c.image = UIImage(systemName: info.type.symbol)
            c.imageProperties.tintColor = .secondaryLabel
            c.prefersSideBySideTextAndSecondaryText = true
        }
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool { indexPath.section == 2 }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard indexPath.section == 2 else { return }
        let info = shown[indexPath.row]
        done(info.name, info.type)
        dismiss(animated: true)
    }
}

/// Reorder…: a loose page's properties or a collection's views
/// in a stock list in edit mode, grabbers on the right, like Reminders'
/// lists. Each move writes the whole order (keys).
final class ReorderSheet: UITableViewController {
    private var items: [(key: String, name: String, symbol: String)]
    private let onMove: ([String]) -> Void

    init(title: String, items: [(key: String, name: String, symbol: String)], onMove: @escaping ([String]) -> Void) {
        self.items = items
        self.onMove = onMove
        super.init(style: .insetGrouped)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem?.style = .prominent
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.isEditing = true
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        var c = UIListContentConfiguration.cell()
        c.text = items[indexPath.row].name
        c.image = UIImage(systemName: items[indexPath.row].symbol)
        c.imageProperties.tintColor = .secondaryLabel
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle { .none }
    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool { false }
    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { true }

    override func tableView(_ tableView: UITableView, moveRowAt from: IndexPath, to: IndexPath) {
        let item = items.remove(at: from.row)
        items.insert(item, at: to.row)
        onMove(items.map(\.key))
    }
}
