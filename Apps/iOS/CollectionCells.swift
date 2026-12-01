import UIKit
import BitKit
import BitTextKit

/// A collection's cells on iPhone, shared by the collection screen and the
/// `bit-view` blocks in a page (M6-9): the table's column header and rows
/// (stock controls that edit in place), the list row's content, the gallery
/// tile. Both hosts render the same cells and edit through `CollectionSupport`.

/// What a collection's cells ask of the screen or block that shows them.
@MainActor protocol CollectionCellOwner: AnyObject {
    /// The collection new options join.
    var collectionContext: CollectionContext? { get }
    func open(_ id: String)
    func ask(_ prompt: CollectionSupport.Prompt, done: @escaping (String) -> Void)
    func pickDate(_ iso: String?, done: @escaping (String?) -> Void)
    /// Edit Links… on a page-link value (M6-5): the page search sheet.
    func pickPages(_ title: String, chosen: [PageRef], done: @escaping ([PageRef]) -> Void)
    /// Around a value field's resign (a block in a page refuses the text view's focus then, M4-1).
    func fieldResigning(_ on: Bool)
    /// A value field started editing (a block scrolls it into view over the keyboard).
    func fieldBegan(_ field: UIView)
}

extension CollectionCellOwner {
    func fieldResigning(_ on: Bool) {}
    func fieldBegan(_ field: UIView) {}
}

enum CollectionCells {
    /// A page-link value (M6-5): its pages by their current titles (a tap
    /// opens one), then Edit Links….
    static func pageLinkMenu(_ value: PropValue?, name: String, open: @escaping (String) -> Void, edit: @escaping () -> Void) -> UIMenu {
        let pages = (value?.pageRefs ?? []).map { ref in
            let s = App.store.summary(ref.id)
            let title = s.map(\.displayTitle) ?? ref.title
            return UIAction(title: title, image: UIImage(systemName: s?.symbol ?? "doc")) { _ in open(ref.id) }
        }
        return UIMenu(title: name, children: [
            UIMenu(options: .displayInline, children: pages),
            UIAction(title: "Edit Links…", image: UIImage(systemName: "link")) { _ in edit() },
        ])
    }

    /// The value a page-link edit stores: the pages, or none.
    static func pageValue(_ refs: [PageRef]) -> PropValue? { refs.isEmpty ? nil : .pages(refs) }

    /// A list row (the list view, a calendar day's rows, list blocks): title, icon, the first values.
    static func listContent(_ r: CollectionRow, columns: [PropDef], max: Int) -> UIListContentConfiguration {
        var c = UIListContentConfiguration.subtitleCell()
        c.text = r.displayTitle
        c.textProperties.color = r.title.isEmpty ? .tertiaryLabel : .label
        c.secondaryText = CollectionSupport.metaLine(r, columns: columns, max: max)
        c.secondaryTextProperties.color = .secondaryLabel
        c.image = UIImage(systemName: r.symbol)
        c.imageProperties.tintColor = IconColor.platformColor(r.iconColor) ?? .secondaryLabel
        return c
    }

    /// The table's column widths: the title, then each column by its type;
    /// narrower than `available` in all, they grow to fill it.
    static func tableWidths(_ columns: [PropDef], available: CGFloat) -> [CGFloat] {
        var widths = [width(nil)] + columns.map { width($0) }
        let total = widths.reduce(0, +)
        if total < available, total > 0 { widths = widths.map { $0 * available / total } }
        return widths
    }

    static func width(_ def: PropDef?) -> CGFloat {
        switch def?.type {
        case nil: 176
        case .checkbox: 76
        case .number: 76
        case .date: 116
        case .select: 112
        case .multiSelect: 140
        case .url: 160
        default: 140
        }
    }
}

/// The column names (semibold, secondary), firm rule above, lighter below;
/// a tap sorts, a long press edits the property.
final class TableHeaderRow: UICollectionReusableView, UIContextMenuInteractionDelegate {
    static let id = "columns"
    private var labels: [UIButton] = []
    private var keys: [String] = []
    private var onTap: ((String) -> Void)?
    private var menu: ((String) -> UIMenu?)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        addInteraction(UIContextMenuInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(columns: [PropDef], widths: [CGFloat], sort: CollectionView.Sort?, onTap: @escaping (String) -> Void,
                   menu: @escaping (String) -> UIMenu?) {
        self.onTap = onTap
        self.menu = menu
        keys = ["title"] + columns.map(\.key)
        let names = ["Name"] + columns.map(\.name)
        while labels.count > keys.count { labels.removeLast().removeFromSuperview() }
        while labels.count < keys.count {
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            b.addAction(UIAction { [weak self, weak b] _ in
                guard let self, let b, let i = self.labels.firstIndex(of: b) else { return }
                self.onTap?(self.keys[i])
            }, for: .primaryActionTriggered)
            addSubview(b)
            labels.append(b)
        }
        var x: CGFloat = 0
        for (i, b) in labels.enumerated() {
            let sorted = sort?.key == keys[i]
            var c = UIButton.Configuration.plain()
            c.attributedTitle = AttributedString(names[i], attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 14, weight: .semibold)]))
            c.baseForegroundColor = .secondaryLabel
            c.image = sorted ? UIImage(systemName: TableLook.chevron(descending: sort!.descending),
                                       withConfiguration: UIImage.SymbolConfiguration(pointSize: TableLook.chevronPointSize, weight: .semibold)) : nil
            c.imagePlacement = .trailing
            c.imagePadding = TableLook.chevronGap
            c.titleLineBreakMode = .byTruncatingTail
            c.contentInsets = .init(top: 0, leading: i == 0 ? 0 : 8, bottom: 0, trailing: 8)
            b.configuration = c
            b.accessibilityLabel = "Sort by \(names[i])"
            b.frame = CGRect(x: x, y: 0, width: i < widths.count ? widths[i] : 100, height: bounds.height)
            x += i < widths.count ? widths[i] : 100
        }
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for b in labels { b.frame.size.height = bounds.height }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        TableLook.firmRule.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: bounds.width, height: TableLook.firmRuleWidth))
        TableLook.headerRule.setFill()
        ctx.fill(CGRect(x: 0, y: bounds.height - TableLook.headerRuleWidth, width: bounds.width, height: TableLook.headerRuleWidth))
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let i = labels.firstIndex(where: { $0.frame.contains(location) }), i > 0, let menu = menu?(keys[i]) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in menu })
    }
}

/// One table row: the title (a tap opens the page) and a stock control per value.
final class TableRowCell: UICollectionViewCell, UITextFieldDelegate {
    static let id = "row"
    private var views: [UIView] = []
    private var kinds: [PropType?] = []
    private var row: CollectionRow?
    private var columns: [PropDef] = []
    private weak var owner: (any CollectionCellOwner)?
    private var last = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ r: CollectionRow, columns: [PropDef], widths: [CGFloat], owner: any CollectionCellOwner, last: Bool) {
        row = r
        self.columns = columns
        self.owner = owner
        self.last = last
        let types: [PropType?] = [nil] + columns.map(\.type)
        if types != kinds {
            views.forEach { $0.removeFromSuperview() }
            views = types.enumerated().map { make($1, view: $0) }
            views.forEach(contentView.addSubview)
            kinds = types
        }
        var x: CGFloat = 0
        for (i, v) in views.enumerated() {
            let w = i < widths.count ? widths[i] : 100
            v.frame = CGRect(x: x + (i == 0 ? 0 : 8), y: 0, width: w - (i == 0 ? 8 : 16), height: bounds.height)
            x += w
            if i == 0 {
                var c = UIButton.Configuration.plain()
                c.attributedTitle = AttributedString(r.displayTitle, attributes: AttributeContainer([
                    .font: UIFont.systemFont(ofSize: 16, weight: .semibold)]))
                c.baseForegroundColor = r.title.isEmpty ? .tertiaryLabel : .label
                c.titleLineBreakMode = .byTruncatingTail
                c.contentInsets = .zero
                (v as? UIButton)?.configuration = c
                v.accessibilityLabel = "Open \(r.displayTitle)"
                continue
            }
            let def = columns[i - 1]
            fill(v, def: def, value: r.value(def))
        }
        setNeedsDisplay()
    }

    /// The control for `views[i]` (`i` 0 is the title; value `i` is column `i - 1`).
    private func make(_ type: PropType?, view i: Int) -> UIView {
        switch type {
        case nil:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in
                guard let self, let id = self.row?.id else { return }
                self.owner?.open(id)
            }, for: .primaryActionTriggered)
            return b
        case .checkbox:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in self?.toggle(column: i - 1) }, for: .primaryActionTriggered)
            return b
        case .select, .multiSelect:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.showsMenuAsPrimaryAction = true
            b.titleLabel?.lineBreakMode = .byTruncatingTail
            return b
        case .date:
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in self?.pickDate(column: i - 1) }, for: .primaryActionTriggered)
            return b
        case .page:
            // Empty: a tap edits; with pages: the menu (open one, Edit Links…).
            let b = UIButton(type: .system)
            b.contentHorizontalAlignment = .leading
            b.addAction(UIAction { [weak self] _ in self?.pickPages(column: i - 1) }, for: .primaryActionTriggered)
            return b
        case let type?:
            let f = UITextField()
            f.font = .systemFont(ofSize: 16)
            f.delegate = self
            f.configureForValue(type)
            return f
        }
    }

    private func fill(_ v: UIView, def: PropDef, value: PropValue?) {
        switch def.type {
        case .checkbox:
            let on = value?.bool == true
            (v as? UIButton)?.configuration = .checkbox(on)
            v.accessibilityLabel = "\(def.name), \(on ? "checked" : "not checked")"
        case .select, .multiSelect:
            let b = v as! UIButton
            let text = CollectionSupport.text(value)
            var c = UIButton.Configuration.plain()
            if def.type == .multiSelect, let pills = TagPills.image(value?.strings ?? [], font: .systemFont(ofSize: 16), maxWidth: max(20, b.bounds.width)) {
                c.image = pills          // tags as pills (D-24)
            } else {
                c.title = text.isEmpty ? "—" : text
            }
            c.baseForegroundColor = text.isEmpty ? .tertiaryLabel : .label
            c.contentInsets = .zero
            c.titleLineBreakMode = .byTruncatingTail
            b.configuration = c
            if let id = row?.id {
                b.menu = CollectionSupport.optionsMenu(def, value: value, in: owner?.collectionContext, ask: { [weak self] p, d in self?.owner?.ask(p, done: d) }) {
                    CollectionSupport.set($0, type: def.type, onLoosePage: false, row: id, key: def.key)
                }
            }
            b.accessibilityLabel = "\(def.name), \(text.isEmpty ? "empty" : text)"
        case .page:
            let b = v as! UIButton
            let text = CollectionSupport.text(value)
            var c = UIButton.Configuration.plain()
            c.title = text.isEmpty ? "—" : text
            c.baseForegroundColor = text.isEmpty ? .tertiaryLabel : .link
            c.contentInsets = .zero
            c.titleLineBreakMode = .byTruncatingTail
            b.configuration = c
            b.showsMenuAsPrimaryAction = !text.isEmpty
            let column = columns.firstIndex(of: def) ?? 0
            b.menu = text.isEmpty ? nil : CollectionCells.pageLinkMenu(value, name: def.name, open: { [weak self] id in self?.owner?.open(id) },
                                                                        edit: { [weak self] in self?.pickPages(column: column) })
            b.accessibilityLabel = "\(def.name), \(text.isEmpty ? "empty" : text)"
        case .date:
            var c = UIButton.Configuration.plain()
            // In words ("Oct 2"); the date sheet edits the ISO date (D-26).
            let iso = value?.display ?? ""
            c.title = iso.isEmpty ? "—" : ValueDates.words(iso)
            c.baseForegroundColor = value?.isEmpty == false ? .label : .tertiaryLabel
            c.titleLineBreakMode = .byTruncatingTail
            c.contentInsets = .zero
            (v as? UIButton)?.configuration = c
            v.accessibilityLabel = "\(def.name), \(iso.isEmpty ? "empty" : ValueDates.words(iso))"
        default:
            let f = v as! UITextField
            if !f.isFirstResponder { f.text = value?.formatted ?? "" }
            f.textAlignment = def.type == .number ? .right : .natural
            f.textColor = def.type == .url ? .link : .label
            f.placeholder = ""
            f.accessibilityLabel = def.name
        }
    }

    private func toggle(column c: Int) {
        guard let r = row, c < columns.count else { return }
        let def = columns[c]
        CollectionSupport.set(r.value(def)?.bool == true ? nil : .checkbox(true), type: def.type, onLoosePage: false, row: r.id, key: def.key)
    }

    private func pickPages(column c: Int) {
        guard let r = row, c < columns.count else { return }
        let def = columns[c]
        owner?.pickPages(def.name, chosen: r.value(def)?.pageRefs ?? []) { refs in
            CollectionSupport.set(CollectionCells.pageValue(refs), type: def.type, onLoosePage: false, row: r.id, key: def.key)
        }
    }

    private func pickDate(column c: Int) {
        guard let r = row, c < columns.count else { return }
        let def = columns[c]
        owner?.pickDate(r.value(def)?.string) { iso in
            CollectionSupport.set(iso.map { .date($0) }, type: def.type, onLoosePage: false, row: r.id, key: def.key)
        }
    }

    // Text, number and URL cells: edited in place, saved on Return or when focus leaves.

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        owner?.fieldResigning(true)
        textField.resignFirstResponder()
        DispatchQueue.main.async { [weak self] in self?.owner?.fieldResigning(false) }
        return false
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        guard let i = views.firstIndex(of: textField), i > 0, let r = row else { return }
        owner?.fieldBegan(textField)
        textField.text = r.value(columns[i - 1])?.display ?? ""      // raw while editing (no grouping)
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        guard let i = views.firstIndex(of: textField), i > 0, let r = row else { return }
        let def = columns[i - 1], old = r.value(def)
        if case .invalid = CollectionSupport.commit(textField.text ?? "", def: def, old: old, onLoosePage: false, row: r.id) {
            textField.text = old?.formatted
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        if last {
            TableLook.firmRule.setFill()
            ctx.fill(CGRect(x: 0, y: bounds.height - TableLook.firmRuleWidth, width: bounds.width, height: TableLook.firmRuleWidth))
        } else {
            UIColor.separator.setFill()
            let hair = 1 / max(1, traitCollection.displayScale)
            ctx.fill(CGRect(x: 0, y: bounds.height - hair, width: bounds.width, height: hair))
        }
    }
}

/// A gallery tile, like an album in Photos or a book in Books: a rounded
/// thumbnail (the first image, or the start of the text on a quiet page-like
/// fill), then the title and two properties under it.
final class CardCell: UICollectionViewCell {
    static let id = "card"
    private let tile = UIView()
    private let image = UIImageView()
    private let skeleton = SkeletonGlyphView()
    /// The photo whose skeleton is showing: it fades in once when it arrives (PLAN §20.6).
    private var waitingFor: String?
    private let preview = UILabel()
    private let icon = UIImageView()
    private let title = UILabel()
    private let meta = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        tile.backgroundColor = .secondarySystemBackground
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        tile.layer.borderWidth = 1 / 3
        tile.layer.borderColor = UIColor.separator.cgColor
        tile.clipsToBounds = true
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        preview.font = .preferredFont(forTextStyle: .caption1)
        preview.textColor = .secondaryLabel
        preview.numberOfLines = 0
        icon.preferredSymbolConfiguration = .init(textStyle: .caption1)
        icon.tintColor = .tertiaryLabel
        title.font = .preferredFont(forTextStyle: .subheadline).withWeight(.semibold)
        title.lineBreakMode = .byTruncatingTail
        meta.font = .preferredFont(forTextStyle: .footnote)
        meta.textColor = .secondaryLabel
        meta.lineBreakMode = .byTruncatingTail
        contentView.addSubview(tile)
        for v in [preview, icon, skeleton, image] { tile.addSubview(v) }
        contentView.addSubview(title)
        contentView.addSubview(meta)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        tile.layer.borderColor = UIColor.separator.cgColor
    }

    func configure(_ r: CollectionRow, meta text: String) {
        title.text = r.displayTitle
        title.textColor = r.title.isEmpty ? .tertiaryLabel : .label
        meta.text = text
        preview.text = r.preview
        icon.image = UIImage(systemName: r.symbol)
        image.image = nil
        image.alpha = 1
        skeleton.isHidden = true
        if let src = r.firstImage {
            let max: CGFloat = 600
            if let cg = Attachments.cachedImage(src, maxPixel: max) {
                image.image = UIImage(cgImage: cg)
                if waitingFor == src, !UIAccessibility.isReduceMotionEnabled {
                    skeleton.isHidden = false
                    image.alpha = 0
                    UIView.animate(withDuration: Attachments.fadeDuration, animations: { self.image.alpha = 1 }) { _ in
                        if self.waitingFor == nil { self.skeleton.isHidden = true }
                    }
                }
                waitingFor = nil
            } else {
                // Loading: the static skeleton over the tile (not the text preview).
                skeleton.isHidden = false
                waitingFor = src
                _ = Attachments.describe(src)          // a photo another device added starts downloading
                Attachments.request(src, maxPixel: max)
            }
        } else {
            waitingFor = nil
        }
        preview.isHidden = r.firstImage != nil
        icon.isHidden = r.firstImage != nil
        image.isHidden = r.firstImage == nil
        accessibilityLabel = [r.displayTitle, text].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The tile is 4:3; title and meta take 44 pt under it.
    static func height(width: CGFloat) -> CGFloat { (width * 0.75).rounded() + 48 }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = contentView.bounds.width
        let th = (w * 0.75).rounded()
        tile.frame = CGRect(x: 0, y: 0, width: w, height: th)
        image.frame = tile.bounds
        skeleton.frame = tile.bounds
        icon.frame = CGRect(x: 10, y: 10, width: 14, height: 14)
        let size = preview.sizeThatFits(CGSize(width: w - 20, height: th - 40))
        preview.frame = CGRect(x: 10, y: 30, width: w - 20, height: min(size.height, th - 40))
        title.frame = CGRect(x: 2, y: th + 7, width: w - 4, height: 20)
        meta.frame = CGRect(x: 2, y: th + 27, width: w - 4, height: 17)
    }
}

/// A photo still loading: the static skeleton (`Skeleton`), no shimmer.
final class SkeletonGlyphView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SkeletonGlyphView, _: UITraitCollection) in view.setNeedsDisplay() }
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        Skeleton.draw(in: bounds, radius: 0, fill: UIColor.tertiarySystemFill.cgColor,
                      glyph: UIColor.tertiaryLabel.withAlphaComponent(0.35).cgColor, in: ctx)
    }
}

/// A group's header in a grouped view (M6-2): a fold chevron, the group's
/// name and row count (a tap folds or unfolds it, remembered per device),
/// and New, which starts a row in the group.
final class GroupHeaderView: UICollectionReusableView {
    static let id = "groupHeader"
    private let toggle = UIButton(type: .system)
    private let add = UIButton(type: .system)
    private var onToggle: (() -> Void)?
    private var onAdd: (() -> Void)?
    /// The leading inset of the title (the table's and gallery's margin; the list's inset).
    var inset: CGFloat = 16 { didSet { setNeedsLayout() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        toggle.contentHorizontalAlignment = .leading
        toggle.addAction(UIAction { [weak self] _ in self?.onToggle?() }, for: .primaryActionTriggered)
        addSubview(toggle)
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .medium))
        c.contentInsets = .zero
        add.configuration = c
        add.addAction(UIAction { [weak self] _ in self?.onAdd?() }, for: .primaryActionTriggered)
        addSubview(add)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ group: CollectionGroup, folded: Bool, onToggle: @escaping () -> Void, onAdd: @escaping () -> Void) {
        self.onToggle = onToggle
        self.onAdd = onAdd
        var c = UIButton.Configuration.plain()
        var title = AttributedString(group.title, attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline).withWeight(.semibold), .foregroundColor: UIColor.label]))
        title += AttributedString("  \(group.rows.count)", attributes: AttributeContainer([
            .font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.secondaryLabel]))
        c.attributedTitle = title
        c.image = UIImage(systemName: folded ? "chevron.forward" : "chevron.down",
                          withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote, scale: .small).applying(UIImage.SymbolConfiguration(weight: .semibold)))
        c.imagePadding = 6
        c.baseForegroundColor = .secondaryLabel
        c.contentInsets = .zero
        c.titleLineBreakMode = .byTruncatingTail
        toggle.configuration = c
        toggle.accessibilityLabel = "\(group.title), \(group.rows.count == 1 ? "1 page" : "\(group.rows.count) pages")"
        toggle.accessibilityValue = folded ? "Collapsed" : "Expanded"
        add.accessibilityLabel = "New Page in \(group.title)"
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        add.frame = CGRect(x: bounds.width - inset - 44 + 12, y: (h - 44) / 2, width: 44, height: 44)
        toggle.frame = CGRect(x: inset, y: 0, width: max(0, add.frame.minX - inset - 8), height: h)
    }
}
