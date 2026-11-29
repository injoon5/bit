import UIKit
import BitKit
import BitTextKit

/// A page's properties on iPhone (Q-E): a labeled two-column grid under the
/// title, hidden when the page has none. The label's menu renames, retypes or
/// removes; the value is the stock control for its type (a field, a menu
/// button, the date sheet, a checkbox). Add Property is the last row.
final class PropertiesGridView: UIView, UITextFieldDelegate {
    private var page: Page?
    private var collection: Page?
    private var items: [(def: PropDef, value: PropValue?)] = []
    private var labels: [UIButton] = []
    private var values: [UIView] = []
    private let add = UIButton(type: .system)
    weak var host: UIViewController?
    var onHeightChange: (() -> Void)?
    static let rowHeight: CGFloat = 34
    static let labelWidth: CGFloat = 112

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
        add.showsMenuAsPrimaryAction = true
        add.contentHorizontalAlignment = .leading
        addSubview(add)
        accessibilityLabel = "Properties"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var fittingHeight: CGFloat { items.isEmpty ? 0 : CGFloat(items.count) * Self.rowHeight + 30 }

    private var collectionSnapshot: CollectionSnapshot? { collection.map { CollectionSnapshot(page: $0, rows: []) } }

    func update(page: Page, collection: Page?) {
        let new = page.propertyRows(schema: collection?.schema)
        let same = page.id == self.page?.id && new.map(\.def) == items.map(\.def) && new.map(\.value) == items.map(\.value)
        self.page = page
        self.collection = collection
        // A row's new property is a column of its collection: say so.
        add.menu = CollectionSupport.uiMenu(addMenu(), title: collection.map { "Add a property to every page in \($0.displayTitle)" } ?? "Add Property")
        guard !same else { return }
        if values.contains(where: { $0.isFirstResponder }), new.map(\.def) == items.map(\.def) { items = new; return }
        items = new
        rebuild()
    }

    /// Add Property: the collection's schema for a row; the page itself otherwise.
    func addMenu() -> [CollectionSupport.MenuItem] {
        if let snap = collectionSnapshot {
            return CollectionSupport.addPropertyMenu(snap) { [weak self] type, done in self?.ask("New \(type.title) Property", type.title, done) }
        }
        guard let id = page?.id else { return [] }
        return PropType.allCases.map { type in
            .init(type.title, symbol: type.symbol) { [weak self] in
                self?.ask("New \(type.title) Property", type.title) { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    CollectionSupport.setValue(PropValue(type: type, value: type == .checkbox ? .bool(false) : .null), row: id, key: n)
                }
            }
        }
    }

    private func ask(_ title: String, _ value: String, _ done: @escaping (String) -> Void) {
        let alert = UIAlertController(title: title, message: nil, preferredStyle: .alert)
        alert.addTextField { $0.text = value; $0.clearButtonMode = .whileEditing }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done(PageText.nfc(alert.textFields?.first?.text ?? "")) })
        host?.present(alert, animated: true)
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
        setNeedsLayout()
        onHeightChange?()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = Self.rowHeight
        for i in labels.indices {
            labels[i].frame = CGRect(x: 0, y: CGFloat(i) * h, width: Self.labelWidth - 8, height: h)
            values[i].frame = CGRect(x: Self.labelWidth, y: CGFloat(i) * h, width: bounds.width - Self.labelWidth, height: h)
        }
        add.frame = CGRect(x: 0, y: CGFloat(labels.count) * h + 2, width: 140, height: 24)
    }

    private func labelMenu(_ i: Int) -> UIMenu {
        let def = items[i].def
        if let snap = collectionSnapshot {
            return CollectionSupport.uiMenu(CollectionSupport.propertyMenu(def, snap: snap, view: CollectionView(kind: .table)) { [weak self] t, v, d in
                self?.ask(t, v, d)
            }.filter { $0.title != "Hide in This View" }, title: def.name)
        }
        guard let id = page?.id else { return UIMenu() }
        let value = items[i].value
        return CollectionSupport.uiMenu([
            .init("Rename…", symbol: "pencil") { [weak self] in
                self?.ask("Rename Property", def.name) { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    CollectionSupport.write { try await $0.renameProp(id, from: def.key, to: n) }
                }
            },
            .init("Type", symbol: def.type.symbol, children: PropType.allCases.map { t in
                .init(t.title, symbol: t.symbol, checked: t == def.type) {
                    CollectionSupport.setValue(value?.coerced(to: t) ?? PropValue(type: t, value: .null), row: id, key: def.key)
                }
            }),
            .init("", inline: true),
            .init("Remove Property", symbol: "trash", destructive: true) { CollectionSupport.setValue(nil, row: id, key: def.key) },
        ], title: def.name)
    }

    private func set(_ value: PropValue?, _ def: PropDef) {
        guard let id = page?.id else { return }
        // A loose page keeps an emptied property (it stays in its grid); a row clears it.
        var v = value
        if v == nil, collection == nil { v = PropValue(type: def.type, value: def.type == .checkbox ? .bool(false) : .null) }
        CollectionSupport.setValue(v, row: id, key: def.key)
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
            var c = UIButton.Configuration.plain()
            c.image = UIImage(systemName: on ? "checkmark.square.fill" : "square")
            c.baseForegroundColor = on ? .tintColor : .tertiaryLabel
            c.contentInsets = .zero
            b.configuration = c
            b.contentHorizontalAlignment = .leading
            b.accessibilityLabel = "\(def.name), \(on ? "checked" : "not checked")"
            b.addAction(UIAction { [weak self] _ in self?.set(on ? nil : .checkbox(true), def) }, for: .primaryActionTriggered)
            return b
        case .select, .multiSelect:
            let text = value?.display ?? ""
            let b = button(text, empty: text.isEmpty)
            if def.type == .multiSelect, let pills = TagPills.image(value?.strings ?? [], maxWidth: UIScreen.main.bounds.width - 160) {
                b.configuration?.attributedTitle = nil
                b.configuration?.image = pills          // tags as pills (your note)
            }
            b.showsMenuAsPrimaryAction = true
            let chosen = Set(value?.strings ?? [])
            var options = def.options
            for c in chosen where !options.contains(c) { options.append(c) }
            let multi = def.type == .multiSelect
            b.menu = UIMenu(title: def.name, children: [UIMenu(options: .displayInline, children: options.map { o in
                UIAction(title: o, attributes: multi ? .keepsMenuPresented : [], state: chosen.contains(o) ? .on : .off) { [weak self] _ in
                    if multi {
                        var s = chosen
                        if s.contains(o) { s.remove(o) } else { s.insert(o) }
                        self?.set(.multi(options.filter(s.contains)), def)
                    } else {
                        self?.set(chosen.contains(o) ? nil : .select(o), def)
                    }
                }
            }), UIAction(title: "New Option…", image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.ask("New Option", "") { name in
                    let n = name.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    if let snap = self?.collectionSnapshot { CollectionSupport.addOption(n, to: def.key, in: snap) }
                    self?.set(multi ? .multi(options.filter(chosen.contains) + [n]) : .select(n), def)
                }
            }])
            return b
        case .date:
            let text = value?.string ?? ""
            let b = button(text, empty: text.isEmpty)
            b.addAction(UIAction { [weak self] _ in
                guard let host = self?.host else { return }
                host.presentFitting(DateSheet(iso: value?.string) { iso in self?.set(iso.map { .date($0) }, def) })
            }, for: .primaryActionTriggered)
            return b
        default:
            let f = UITextField()
            f.font = font
            f.text = value?.formatted ?? ""
            f.placeholder = "Empty"
            f.tag = i
            f.delegate = self
            f.returnKeyType = .done
            f.smartQuotesType = .no
            f.smartDashesType = .no
            f.inlinePredictionType = .no
            f.writingToolsBehavior = .none
            f.keyboardType = def.type == .number ? .decimalPad : def.type == .url ? .URL : .default
            f.autocapitalizationType = def.type == .url ? .none : .sentences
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
        guard textField.tag < items.count else { return }
        let (def, old) = items[textField.tag]
        let text = PageText.nfc(textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var new: PropValue? = text.isEmpty ? nil : PropValue(type: def.type, value: .string(text))
        if def.type == .number, !text.isEmpty {
            guard let n = PropValue.text(text).number else { textField.text = old?.formatted; return }
            new = .number(n)
        }
        if new != old { set(new, def) }
        textField.text = (new ?? old)?.formatted
    }
}

/// A collection inside a page on iPhone (`bit-view`, M4): its title, then up
/// to six rows in the block's view, compact; a tap opens the row (or the
/// collection), the title opens the collection.
final class EmbeddedCollectionView: UIView, EmbedView, UIScrollViewDelegate {
    let collectionId: String
    let view: String?
    var embedKey: String { "\(collectionId)|\(view ?? "")" }
    var sideMargins: (left: CGFloat, right: CGFloat) = (20, 20) { didSet { setNeedsLayout() } }
    private var placedAtMargin = false

    func scrollViewDidScroll(_ scrollView: UIScrollView) { EdgeFade.update(scrollView) }
    var onHeightChange: (() -> Void)?
    var onOpen: ((String) -> Void)?
    private var observation: StoreObservation?
    private var snap: CollectionSnapshot?
    private var rows: [CollectionRow] = []
    private var columns: [PropDef] = []
    private var kind: CollectionView.Kind = .table
    private let title = UIButton(type: .system)
    private let stack = UIStackView()
    private let scroll = UIScrollView()
    static let maxRows = 6

    init(collectionId: String, view: String?) {
        self.collectionId = collectionId
        self.view = view
        super.init(frame: .zero)
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        c.imagePlacement = .trailing
        c.imagePadding = 4
        c.contentInsets = .zero
        c.baseForegroundColor = .label
        title.configuration = c
        title.contentHorizontalAlignment = .leading
        title.addAction(UIAction { [weak self] _ in guard let self else { return }; self.onOpen?(self.collectionId) }, for: .primaryActionTriggered)
        addSubview(title)
        scroll.showsHorizontalScrollIndicator = false
        scroll.delegate = self
        scroll.addSubview(stack)
        addSubview(scroll)
        observation = App.store.observeCollection(collectionId) { [weak self] snap in self?.apply(snap) }
        // Thumbnails arrive after the first build.
        thumbnails = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { [weak self] note in
            let src = note.userInfo?["src"] as? String
            MainActor.assumeIsolated {
                guard let self, self.kind == .gallery, self.rows.contains(where: { $0.firstImage == src }) else { return }
                self.build()
            }
        }
    }

    private var thumbnails: NSObjectProtocol?

    isolated deinit {
        if let thumbnails { NotificationCenter.default.removeObserver(thumbnails) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func apply(_ s: CollectionSnapshot?) {
        snap = s
        guard let s else { rows = []; return }
        let v = s.views.first { $0.id == view || $0.kind.rawValue == view } ?? s.views[0]
        kind = v.kind
        rows = Array(CollectionQuery.apply(v, schema: s.schema, rows: s.rows).prefix(Self.maxRows))
        columns = CollectionSupport.columns(s, view: v)
        // A calendar block (2-3): the coming dated rows (today on), as a short list, date first.
        if v.kind == .calendar, let date = CollectionQuery.calendarDate(v, schema: s.schema) {
            let today = DailyNotes.today()
            rows = Array(CollectionQuery.byDay(v, schema: s.schema, rows: s.rows)
                .filter { $0.key >= today }
                .sorted { $0.key < $1.key }.flatMap(\.value).prefix(Self.maxRows))
            kind = .list
            columns = [date] + columns.filter { $0.key != date.key }
        }
        let more = s.rows.count > rows.count ? "  \(s.rows.count) pages" : ""
        title.configuration?.attributedTitle = AttributedString(s.page.displayTitle + more, attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.semibold)]))
        build()
        onHeightChange?()
    }

    private func build() {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        stack.axis = kind == .gallery ? .horizontal : .vertical
        stack.spacing = kind == .gallery ? 12 : 0
        for r in rows {
            let meta = columns.prefix(2).compactMap { d -> String? in
                let t = CollectionSupport.text(r.value(d))
                return t.isEmpty ? nil : t
            }.joined(separator: ", ")
            if kind == .gallery {
                // The same tiles as the collection's gallery, smaller.
                let card = CardCell(frame: CGRect(x: 0, y: 0, width: Self.tileWidth, height: CardCell.height(width: Self.tileWidth)))
                card.configure(r, meta: meta)
                card.widthAnchor.constraint(equalToConstant: Self.tileWidth).isActive = true
                card.heightAnchor.constraint(equalToConstant: CardCell.height(width: Self.tileWidth)).isActive = true
                let id = r.id
                card.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tileTapped(_:))))
                card.accessibilityIdentifier = id
                stack.addArrangedSubview(card)
                continue
            }
            let b = UIButton(type: .system)
            var c = kind == .gallery ? UIButton.Configuration.gray() : UIButton.Configuration.plain()
            c.title = r.displayTitle
            c.subtitle = meta.isEmpty ? (kind == .gallery ? r.preview : nil) : meta
            c.titleAlignment = .leading
            c.baseForegroundColor = .label
            c.titleLineBreakMode = .byTruncatingTail
            c.subtitleLineBreakMode = .byTruncatingTail
            c.attributedTitle = AttributedString(r.displayTitle, attributes: AttributeContainer([.font: UIFont.preferredFont(forTextStyle: .body)]))
            if kind == .gallery {
                c.cornerStyle = .large
                c.contentInsets = .init(top: 12, leading: 12, bottom: 12, trailing: 12)
                if let src = r.firstImage, let cg = Attachments.cachedImage(src, maxPixel: 400) {
                    c.image = UIImage(cgImage: cg).preparingThumbnail(of: CGSize(width: 136, height: 90))
                    c.imagePlacement = .top
                    c.imagePadding = 8
                } else if let src = r.firstImage { Attachments.request(src, maxPixel: 400) }
            } else {
                c.image = UIImage(systemName: r.icon ?? "doc.text")
                c.imagePadding = 10
                c.imageColorTransformer = .init { _ in .secondaryLabel }
                c.contentInsets = .init(top: 8, leading: 0, bottom: 8, trailing: 0)
            }
            b.configuration = c
            b.contentHorizontalAlignment = .leading
            if kind == .gallery { b.contentVerticalAlignment = .bottom }
            let id = r.id
            b.addAction(UIAction { [weak self] _ in self?.onOpen?(id) }, for: .primaryActionTriggered)
            if kind == .gallery { b.widthAnchor.constraint(equalToConstant: 160).isActive = true; b.heightAnchor.constraint(equalToConstant: 150).isActive = true }
            stack.addArrangedSubview(b)
            if kind != .gallery, r.id != rows.last?.id {
                let line = UIView()
                line.backgroundColor = .separator
                line.heightAnchor.constraint(equalToConstant: 1 / max(1, traitCollection.displayScale)).isActive = true
                stack.addArrangedSubview(line)
            }
        }
        setNeedsLayout()
    }

    static let tileWidth: CGFloat = 148

    @objc private func tileTapped(_ g: UITapGestureRecognizer) {
        if let id = g.view?.accessibilityIdentifier { onOpen?(id) }
    }

    func fittingHeight(width: CGFloat) -> CGFloat {
        if rows.isEmpty { return 60 }
        return kind == .gallery ? 32 + CardCell.height(width: Self.tileWidth) : 30 + CGFloat(rows.count) * 46
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let m = sideMargins
        title.frame = CGRect(x: m.left, y: 0, width: bounds.width - m.left - m.right, height: 26)
        if kind == .gallery {
            // Tiles run edge to edge, starting on the text's margin (like the M3 table grid).
            scroll.frame = CGRect(x: 0, y: 30, width: bounds.width, height: bounds.height - 30)
            scroll.contentInset = UIEdgeInsets(top: 0, left: m.left, bottom: 0, right: m.right)
            if !placedAtMargin || scroll.contentOffset.x < -m.left { scroll.contentOffset.x = -m.left; placedAtMargin = true }
        } else {
            scroll.frame = CGRect(x: m.left, y: 30, width: bounds.width - m.left - m.right, height: bounds.height - 30)
            scroll.contentInset = .zero
        }
        let size = stack.systemLayoutSizeFitting(CGSize(width: kind == .gallery ? 0 : bounds.width - m.left - m.right, height: 0),
                                                 withHorizontalFittingPriority: kind == .gallery ? .fittingSizeLevel : .required,
                                                 verticalFittingPriority: .fittingSizeLevel)
        stack.frame = CGRect(x: 0, y: 0, width: kind == .gallery ? size.width : scroll.bounds.width,
                             height: kind == .gallery ? CardCell.height(width: Self.tileWidth) : size.height)
        scroll.contentSize = stack.frame.size
        if kind == .gallery { EdgeFade.update(scroll) } else { scroll.layer.mask = nil }
    }
}

/// Multi-select values as tags (your note): rounded tinted pills, like the
/// Mac's token fields, drawn into one image (light and dark variants) so the
/// value can stay the stock menu button it is.
enum TagPills {
    static func image(_ tags: [String], font: UIFont = .systemFont(ofSize: 14), maxWidth: CGFloat) -> UIImage? {
        guard !tags.isEmpty else { return nil }
        let asset = UIImageAsset()
        var base: UIImage?
        for style in [UIUserInterfaceStyle.light, .dark] {
            let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
            let traits = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: style), UITraitCollection(displayScale: scale)])
            let text = UIColor.label.resolvedColor(with: traits)
            let fill = UIColor.tintColor.resolvedColor(with: traits).withAlphaComponent(style == .dark ? 0.32 : 0.14)
            let padX: CGFloat = 7, gap: CGFloat = 5, h = ceil(font.lineHeight) + 4
            // A 1 pt margin all round: the button clipped the first pill's left edge flat.
            let edge: CGFloat = 1
            var x: CGFloat = edge
            var pills: [(NSAttributedString, CGRect)] = []
            for tag in tags {
                let s = NSAttributedString(string: tag, attributes: [.font: font, .foregroundColor: text])
                let w = ceil(s.size().width) + 2 * padX
                if x + w > maxWidth, !pills.isEmpty { break }          // the rest is clipped, like a token field
                pills.append((s, CGRect(x: x, y: edge, width: min(w, maxWidth - x), height: h)))
                x += w + gap
            }
            let size = CGSize(width: max(1, min(maxWidth, x - gap + edge)), height: h + 2 * edge)
            let format = UIGraphicsImageRendererFormat(for: traits)
            format.scale = scale
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                for (s, r) in pills {
                    fill.setFill()
                    UIBezierPath(roundedRect: r, cornerRadius: 5).fill()
                    s.draw(with: r.insetBy(dx: padX, dy: 2), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
                }
            }
            asset.register(image.withRenderingMode(.alwaysOriginal), with: traits)
            if base == nil { base = image }
        }
        let scale = UITraitCollection.current.displayScale > 0 ? UITraitCollection.current.displayScale : 3
        return asset.image(with: UITraitCollection(traitsFrom: [UITraitCollection.current, UITraitCollection(displayScale: scale)]))
    }
}
