#if os(macOS)
import AppKit
import BitKit

// The collection pane's table and list: their data source and delegate, and the row, cell and table views.
extension MacCollectionPane {

    public func numberOfRows(in tableView: NSTableView) -> Int { shownRows }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if row < items.count, case .header = items[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard row < items.count, case .header = items[row] else {
            guard tableView === list else { return nil }
            return tableView.makeView(withIdentifier: ListRowView.id, owner: self) as? ListRowView ?? ListRowView()
        }
        return tableView.makeView(withIdentifier: PlainGroupRowView.id, owner: self) as? PlainGroupRowView ?? PlainGroupRowView()
    }

    private func headerCell(_ tableView: NSTableView, _ group: CollectionGroup, folded: Bool) -> NSView {
        let cell = reuse(tableView, "group") { GroupHeaderView() }
        cell.configure(group, folded: folded, font: tableView === table ? BitFonts.font(theme.font, size: theme.tableFontSize, weight: .semibold) : nil,
                       leading: tableView === table ? 0 : ListCell.leading, canAdd: true)
        cell.onFold = { [weak self] in self?.toggleFold(group) }
        cell.onNew = { [weak self] in self?.newRow(dated: nil, group: group) }
        return cell
    }

    public func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !configuring, tableView === table, let snap, let d = tableView.sortDescriptors.first, let key = d.key else { return }
        var v = current
        v.sort = .init(key: key, descending: !d.ascending)
        CollectionSupport.save(v, in: snap.context)
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < items.count else { return nil }
        let r: CollectionRow
        switch items[row] {
        case .header(let g, let folded): return tableColumn == nil ? headerCell(tableView, g, folded: folded) : nil
        case .row(let row): r = row
        }
        if tableView === list { return listCell(r) }
        guard let key = tableColumn?.identifier.rawValue, let context else { return nil }
        let padding = TableLook.padding(theme)
        if key == "title" {
            let cell = reuse(tableView, "title") { TitleCell() }
            // The names start on the rules' leading edge (and the block's title's).
            cell.configure(r, theme: theme, padding: padding, leading: 0)
            cell.button.target = self
            cell.button.action = #selector(openRow(_:))
            return cell
        }
        guard let def = columnsByKey[key] else { return nil }
        let value = r.value(def)
        // One reuse pool per type: a cell never swaps its control while scrolling.
        let cell = reuse(tableView, "value." + def.type.rawValue) { ValueCell() }
        cell.configure(def: def, value: value, row: r.id, theme: theme, padding: padding, collection: context, onLoosePage: false)
        return cell
    }

    private func reuse<T: NSView>(_ tableView: NSTableView, _ id: String, make: () -> T) -> T {
        if let v = tableView.makeView(withIdentifier: .init(id), owner: self) as? T { return v }
        let v = make()
        v.identifier = .init(id)
        return v
    }

    private func listCell(_ r: CollectionRow) -> NSView {
        let cell = reuse(list, "row") { ListCell() }
        cell.configure(r, meta: CollectionSupport.metaLine(r, columns: columns, max: 3))
        return cell
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { tableView === list && row < items.count && items[row].row != nil }
}

/// A group row that draws nothing of its own (the header view is the look).
final class PlainGroupRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("group-row")
    override init(frame: NSRect) { super.init(frame: frame); identifier = Self.id }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// A list row's look (D-33): a hover fill and the selection, both with 6 pt corners, across the
/// row (which reaches 8 pt past the column on each side).
final class ListRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("list-row")
    private var hovering = false { didSet { if hovering != oldValue { needsDisplay = true } } }

    override init(frame: NSRect) { super.init(frame: frame); identifier = Self.id }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawBackground(in dirtyRect: NSRect) {
        guard hovering, !isSelected else { return }
        NSColor.quaternarySystemFill.setFill()
        PillsView.continuousRect(bounds, radius: 6).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        (isEmphasized ? NSColor.selectedContentBackgroundColor : NSColor.unemphasizedSelectedContentBackgroundColor).setFill()
        PillsView.continuousRect(bounds, radius: 6).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }
}

/// A toolbar pull-down (Sort, Filter, Date) whose click area is the whole
/// bar height and a little either side of its label, not just the glyphs:
/// the gaps between the bar's items take the click of the item they belong to.
final class BarPopUpButton: NSPopUpButton {
    static let padding: CGFloat = 6
    override var intrinsicContentSize: NSSize {
        let s = super.intrinsicContentSize
        return NSSize(width: s.width + 2 * Self.padding, height: max(s.height, 24))
    }
    override func draw(_ dirtyRect: NSRect) {
        // The label stays where a tight button would draw it.
        cell?.draw(withFrame: bounds.insetBy(dx: Self.padding, dy: 0), in: self)
    }
}

/// Value cells take the first click (like the in-text table).
final class PaneTableView: NSTableView {
    weak var owner: MacCollectionPane?
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if responder is NSTextField || responder is NSControl { return true }
        return super.validateProposedFirstResponder(responder, for: event)
    }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
}

/// The title: a link-style button with the page's icon; a click opens the page.
/// Medium weight; the underline shows only while the pointer is over the cell (D-27).
private final class TitleCell: NSTableCellView {
    let button = LinkButton()
    private var padding: CGFloat = 8
    private var title = NSAttributedString()
    private var hovering = false { didSet { if hovering != oldValue { showTitle() } } }

    init() {
        super.init(frame: .zero)
        button.isBordered = false
        button.imagePosition = .imageLeading
        button.alignment = .left
        button.lineBreakMode = .byTruncatingTail
        button.imageHugsTitle = true
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var leading: CGFloat = 8

    /// What the cell shows; a row that shows the same is not configured again (scrolling makes a screenful at once).
    private struct Shown: Equatable {
        var id, title, symbol: String
        var iconColor: String?
        var font: PageFont
        var size, padding, leading: CGFloat
    }
    private var shown: Shown?
    /// Row glyphs by symbol and point size: a symbol image with a configuration is made once, not per row.
    private static var glyphs: [String: NSImage] = [:]

    private static func glyph(_ symbol: String, size: CGFloat) -> NSImage? {
        let key = "\(symbol) \(size)"
        if let image = glyphs[key] { return image }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
        if glyphs.count > 256 { glyphs.removeAll() }
        glyphs[key] = image
        return image
    }

    func configure(_ r: CollectionRow, theme: EditorTheme, padding: CGFloat, leading: CGFloat) {
        let now = Shown(id: r.id, title: r.title, symbol: r.symbol, iconColor: r.iconColor, font: theme.font,
                        size: theme.tableFontSize, padding: padding, leading: leading)
        guard now != shown else { return }
        if now.padding != shown?.padding || now.leading != shown?.leading { needsLayout = true }
        shown = now
        self.padding = padding
        self.leading = leading
        button.identifier = .init(r.id)
        let font = BitFonts.font(theme.font, size: theme.tableFontSize, weight: .medium)
        title = NSAttributedString(string: r.displayTitle, attributes: [
            .font: font, .foregroundColor: r.title.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
        ])
        showTitle()
        button.image = Self.glyph(r.symbol, size: theme.tableFontSize - 2)
        button.contentTintColor = IconColor.platformColor(r.iconColor) ?? .tertiaryLabelColor
        button.setAccessibilityLabel("Open \(r.displayTitle)")
    }

    override func layout() {
        super.layout()
        // The whole cell opens the row, not only the title's glyphs.
        button.frame = CGRect(x: leading, y: 0, width: max(10, bounds.width - leading - padding + 2), height: bounds.height)
    }

    private func showTitle() {
        guard hovering else { button.attributedTitle = title; return }
        let t = NSMutableAttributedString(attributedString: title)
        t.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: NSColor.tertiaryLabelColor],
                        range: NSRange(location: 0, length: t.length))
        button.attributedTitle = t
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }
}

/// A list row (D-33): the glyph on the column's edge, where the title and the view bar
/// start (the list scrolls 8 pt wider than the column on each side, for the fills).
private final class ListCell: NSTableCellView {
    static let leading: CGFloat = 8
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let meta = NSTextField(labelWithString: "")
    private let date = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        meta.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        meta.textColor = .secondaryLabelColor
        meta.lineBreakMode = .byTruncatingTail
        date.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        date.textColor = .tertiaryLabelColor
        for v in [icon, title, meta, date] { addSubview(v) }
        textField = title
        imageView = icon
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    func configure(_ r: CollectionRow, meta text: String) {
        icon.image = NSImage(systemSymbolName: r.symbol, accessibilityDescription: nil)
        icon.contentTintColor = IconColor.platformColor(r.iconColor) ?? .secondaryLabelColor
        title.stringValue = r.displayTitle
        title.textColor = r.title.isEmpty ? .tertiaryLabelColor : .labelColor
        meta.stringValue = text.isEmpty ? r.preview : text
        // The date the row last changed: its tooltip says so (D-26).
        let changed = ValueDates.words(DailyNotes.isoDate(r.updatedAt))
        date.stringValue = changed
        date.toolTip = "Changed \(changed)"
        needsLayout = true
    }

    /// On the selection, the quieter labels turn to the selected text color with the title.
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            meta.textColor = selected ? .alternateSelectedControlTextColor : .secondaryLabelColor
            date.textColor = selected ? .alternateSelectedControlTextColor : .tertiaryLabelColor
        }
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let x = Self.leading
        icon.frame = CGRect(x: x, y: (h - 18) / 2, width: 18, height: 18)
        let dw = date.fittingSize.width
        date.frame = CGRect(x: bounds.width - dw - x, y: (h - 16) / 2, width: dw, height: 16)
        let textX = x + 26
        let textW = bounds.width - textX - dw - x - 8
        title.frame = CGRect(x: textX, y: h / 2 - 17, width: textW, height: 17)
        meta.frame = CGRect(x: textX, y: h / 2 + 1, width: textW, height: 15)
        if meta.stringValue.isEmpty { title.frame.origin.y = (h - 17) / 2 }
    }
}
#endif
