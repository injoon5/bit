#if os(macOS)
import AppKit
import BitKit

/// A page's properties (Q-E: a labeled two-column grid under the title,
/// hidden when the page has none). The label is a quiet button whose menu
/// renames, retypes or removes the property; the value is the stock control
/// for its type, the same cells as the collection table. A row of a
/// collection shows the collection's columns; a loose page its own.
public final class MacPropertiesView: NSView, NSTextFieldDelegate, NSTokenFieldDelegate {

    public private(set) var pageId = ""
    public var onHeightChange: (() -> Void)?
    public var theme: EditorTheme = .mac { didSet { if theme != oldValue { rebuild() } } }

    private var page: Page?
    private var collection: Page?
    private var items: [(def: PropDef, value: PropValue?)] = []
    private var labels: [NSButton] = []
    private var cells: [ValueCell] = []
    private let add = HoverButton(symbol: "plus", label: "Add Property")

    public static let rowHeight: CGFloat = 28
    static let labelWidth: CGFloat = 132

    public override init(frame: NSRect) {
        super.init(frame: frame)
        add.target = self
        add.action = #selector(addProperty(_:))
        add.alphaValue = 0
        addSubview(add)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Properties")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    /// Shows `page`'s properties; `collection` is its parent collection, if any.
    public func update(page: Page, collection: Page?) {
        let schema = collection?.schema
        let new = page.propertyRows(schema: schema)
        let same = page.id == pageId && new.map(\.def) == items.map(\.def) && new.map(\.value) == items.map(\.value)
            && collection?.schema == self.collection?.schema
        self.page = page
        self.collection = collection
        pageId = page.id
        guard !same else { return }
        // Don't rebuild under a field being edited: its value comes back as the same row.
        if let editor = window?.firstResponder as? NSTextView, (editor.delegate as? NSView)?.isDescendant(of: self) == true,
           new.map(\.def) == items.map(\.def) {
            items = new
            return
        }
        items = new
        rebuild()
    }

    /// The height to reserve under the title (0 when there's nothing to show).
    public var fittingHeight: CGFloat {
        items.isEmpty ? 0 : CGFloat(items.count) * Self.rowHeight + 30
    }

    private func rebuild() {
        let font = BitFonts.font(theme.font, size: theme.tableFontSize)
        while labels.count > items.count { labels.removeLast().removeFromSuperview(); cells.removeLast().removeFromSuperview() }
        for (i, item) in items.enumerated() {
            if i >= labels.count {
                let label = NSButton()
                label.isBordered = false
                label.alignment = .left
                label.imagePosition = .imageLeading
                label.imageHugsTitle = true
                label.lineBreakMode = .byTruncatingTail
                label.target = self
                label.action = #selector(labelMenu(_:))
                addSubview(label)
                labels.append(label)
                let cell = ValueCell()
                addSubview(cell)
                cells.append(cell)
            }
            let label = labels[i]
            label.tag = i
            label.attributedTitle = NSAttributedString(string: item.def.name, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
            label.image = NSImage(systemSymbolName: item.def.type.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: theme.tableFontSize - 3, weight: .regular))
            label.contentTintColor = .tertiaryLabelColor
            label.toolTip = "\(item.def.name) · \(item.def.type.title)"
            cells[i].configure(def: item.def, value: item.value, row: pageId, theme: theme, padding: 6, owner: self, numbersRight: false)
        }
        needsLayout = true
        onHeightChange?()
    }

    public override func layout() {
        super.layout()
        let h = Self.rowHeight
        for i in labels.indices {
            let y = CGFloat(i) * h
            let s = labels[i].intrinsicContentSize
            labels[i].frame = CGRect(x: 0, y: y + (h - s.height) / 2, width: min(Self.labelWidth - 8, s.width), height: s.height)
            cells[i].frame = CGRect(x: Self.labelWidth - 6, y: y, width: bounds.width - Self.labelWidth + 6, height: h)
        }
        let s = add.fittingSize
        add.frame = CGRect(x: 0, y: CGFloat(labels.count) * h + 4, width: s.width, height: s.height)
    }

    // MARK: - Hover shows Add Property

    private var tracking: NSTrackingArea?

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseEntered(with event: NSEvent) { add.animator().alphaValue = 1 }
    public override func mouseExited(with event: NSEvent) { add.animator().alphaValue = 0 }

    // MARK: - Menus

    private var collectionSnapshot: CollectionSnapshot? {
        collection.map { CollectionSnapshot(page: $0, rows: []) }
    }

    @objc private func labelMenu(_ sender: NSButton) {
        guard sender.tag < items.count, let page else { return }
        let def = items[sender.tag].def
        let menuItems: [CollectionSupport.MenuItem]
        if let snap = collectionSnapshot {
            menuItems = CollectionSupport.propertyMenu(def, snap: snap, view: CollectionView(kind: .table)) { [weak self] title, value, done in
                self?.ask(title, value, done)
            }.filter { $0.title != "Hide in This View" }
        } else {
            let id = page.id, value = items[sender.tag].value
            menuItems = [
                .init("Rename…", symbol: "pencil") { [weak self] in
                    self?.ask("Rename Property", def.name) { name in
                        let n = name.trimmingCharacters(in: .whitespaces)
                        CollectionSupport.write { try await $0.renameProp(id, from: def.key, to: n) }
                    }
                },
                .init("Type", symbol: def.type.symbol, children: PropType.allCases.map { t in
                    .init(t.title, symbol: t.symbol, checked: def.type == t) {
                        let v = value?.coerced(to: t) ?? PropValue(type: t, value: .null)
                        CollectionSupport.setValue(v, row: id, key: def.key)
                    }
                }),
                .init("", inline: true),
                .init("Remove Property", symbol: "trash", destructive: true) { CollectionSupport.setValue(nil, row: id, key: def.key) },
            ]
        }
        CollectionSupport.nsMenu(menuItems).popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 2), in: sender)
    }

    @objc private func addProperty(_ sender: NSButton) {
        CollectionSupport.nsMenu(addMenu()).popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 2), in: sender)
    }

    /// Add Property: to the collection's schema for a row; to the page itself otherwise.
    public func addMenu() -> [CollectionSupport.MenuItem] {
        if let snap = collectionSnapshot {
            return CollectionSupport.addPropertyMenu(snap) { [weak self] type, done in self?.ask("New \(type.title) Property", type.title, done) }
        }
        let id = pageId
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
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: value)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: title.hasPrefix("Options") ? 96 : 24)
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { r in if r == .alertFirstButtonReturn { done(PageText.nfc(field.stringValue)) } }
    }

    // MARK: - Value edits (the same rules as the collection table)

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let field = obj.object as? NSTextField, let tag = field.identifier?.rawValue.split(separator: "\t"), tag.count == 2,
              let item = items.first(where: { $0.def.key == String(tag[1]) }) else { return }
        let def = item.def
        let text = PageText.nfc(field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        var new: PropValue?
        switch def.type {
        case .number:
            new = text.isEmpty ? PropValue(type: .number, value: .null) : PropValue.text(text).number.map { .number($0) }
            if new == nil { field.stringValue = item.value?.display ?? ""; return }
        case .multiSelect:
            let tokens = ((field as? NSTokenField)?.objectValue as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            new = .multi(tokens)
            for t in tokens where !def.options.contains(t) { addOption(t, key: def.key) }
        default:
            new = PropValue(type: def.type, value: .string(text))
        }
        // A loose page keeps an emptied property (it's still in the grid); a row just clears it.
        if collection != nil, new?.isEmpty == true { new = nil }
        if new != item.value { set(new, row: pageId, key: def.key) }
    }

    public func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String, indexOfToken tokenIndex: Int,
                           indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        guard let tag = tokenField.identifier?.rawValue.split(separator: "\t"), tag.count == 2,
              let def = items.first(where: { $0.def.key == String(tag[1]) })?.def else { return nil }
        return def.options.filter { $0.localizedCaseInsensitiveContains(substring) }
    }
}

extension MacPropertiesView: @MainActor ValueCellOwner {
    func set(_ value: PropValue?, row: String, key: String) {
        // A loose page's select keeps its options in the values it has seen.
        CollectionSupport.setValue(value, row: row, key: key)
    }

    func addOption(_ option: String, key: String) {
        guard let snap = collectionSnapshot else { return }
        CollectionSupport.addOption(option, to: key, in: snap)
    }

    func askOption(_ done: @escaping (String) -> Void) { ask("New Option", "", done) }
}
#endif
