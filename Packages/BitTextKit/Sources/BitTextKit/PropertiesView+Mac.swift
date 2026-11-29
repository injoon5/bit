#if os(macOS)
import AppKit
import BitKit

/// A page's properties (Q-E: a labeled two-column grid under the title,
/// hidden when the page has none). The label is a quiet button whose menu
/// renames, retypes or removes the property; the value is the stock control
/// for its type, the same cells as the collection table. A row of a
/// collection shows the collection's columns; a loose page its own.
///
/// M5: a loose page's rows reorder by dragging a label (an insertion line
/// shows where it lands; the order syncs as `propOrder`, 3-2). Add Property
/// completes names from the vault's registry (3-1), and a known name brings
/// its type and options; a loose page's select offers the options that name
/// has anywhere in the vault.
public final class MacPropertiesView: NSView, NSTextFieldDelegate, NSTokenFieldDelegate, NSComboBoxDelegate {

    public private(set) var pageId = ""
    public var onHeightChange: (() -> Void)?
    public var theme: EditorTheme = .mac { didSet { if theme != oldValue { rebuild() } } }

    private var page: Page?
    private var collection: Page?
    /// The rows as the page has them (before registry options are added).
    private var rawItems: [(def: PropDef, value: PropValue?)] = []
    private var items: [(def: PropDef, value: PropValue?)] = []
    private var labels: [PropertyLabel] = []
    private var cells: [ValueCell] = []
    private let add = HoverButton(symbol: "plus", label: "Add Property")
    private var cursorTracker: OverlayCursorTracker?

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
        cursorTracker = OverlayCursorTracker(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }

    /// Shows `page`'s properties; `collection` is its parent collection, if any.
    public func update(page: Page, collection: Page?) {
        let schema = collection?.schema
        let new = page.propertyRows(schema: schema)
        let same = page.id == pageId && new.map(\.def) == rawItems.map(\.def) && new.map(\.value) == rawItems.map(\.value)
            && collection?.schema == self.collection?.schema
        self.page = page
        self.collection = collection
        pageId = page.id
        guard !same else { return }
        rawItems = new
        let shown = collection == nil ? withRegistryOptions(new) : new
        // Don't rebuild under a field being edited: its value comes back as the same row.
        if let editor = window?.firstResponder as? NSTextView, (editor.delegate as? NSView)?.isDescendant(of: self) == true,
           shown.map(\.def) == items.map(\.def) {
            items = shown
            return
        }
        items = shown
        rebuild()
    }

    /// A loose page's select and multi-select offer the options its name has
    /// across the vault (3-1, M5-5). Read only when the rows change.
    private func withRegistryOptions(_ rows: [(def: PropDef, value: PropValue?)]) -> [(def: PropDef, value: PropValue?)] {
        guard rows.contains(where: { $0.def.type == .select || $0.def.type == .multiSelect }),
              let registry = CollectionSupport.store?.propertyRegistry() else { return rows }
        let byName = Dictionary(registry.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return rows.map { row in
            guard row.def.type == .select || row.def.type == .multiSelect, let info = byName[row.def.name.lowercased()] else { return row }
            var def = row.def
            def.options = info.options
            return (def, row.value)
        }
    }

    /// The height to reserve under the title (0 when there's nothing to show).
    public var fittingHeight: CGFloat {
        items.isEmpty ? 0 : CGFloat(items.count) * Self.rowHeight + 30
    }

    private var canReorder: Bool { collection == nil && items.count > 1 }

    private func rebuild() {
        let font = BitFonts.font(theme.font, size: theme.tableFontSize)
        while labels.count > items.count { labels.removeLast().removeFromSuperview(); cells.removeLast().removeFromSuperview() }
        for (i, item) in items.enumerated() {
            if i >= labels.count {
                let label = PropertyLabel()
                label.owner = self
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
            label.toolTip = canReorder ? "\(item.def.name) (\(item.def.type.title)). Drag to reorder." : "\(item.def.name) (\(item.def.type.title))"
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
            // The whole label column takes the click (and the drag), not only the name.
            labels[i].frame = CGRect(x: 0, y: y, width: Self.labelWidth - 8, height: h)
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

    // MARK: - Reordering (3-2)

    private var dragGhost: NSView?

    /// The lifted row: its image on a card of the window's color, with a soft shadow.
    private func makeGhost(_ rowRect: CGRect) -> NSView {
        let card = GhostCard(frame: rowRect.insetBy(dx: -6, dy: 0))
        let image = NSImageView(frame: CGRect(x: 6, y: 0, width: rowRect.width, height: rowRect.height))
        if let rep = bitmapImageRepForCachingDisplay(in: rowRect) {
            cacheDisplay(in: rowRect, to: rep)
            let i = NSImage(size: rowRect.size)
            i.addRepresentation(rep)
            image.image = i
        }
        card.addSubview(image)
        return card
    }
    private let insertionLine = InsertionLineView()

    /// A label was dragged: follow the mouse with the row's image, show where
    /// it would land, and write the new order on release (Esc cancels).
    fileprivate func reorder(from index: Int, startingWith event: NSEvent) {
        guard canReorder, index < items.count, let window else { return }
        let h = Self.rowHeight
        let rowRect = CGRect(x: 0, y: CGFloat(index) * h, width: bounds.width, height: h)
        let ghost = makeGhost(rowRect)
        addSubview(ghost)
        dragGhost = ghost
        labels[index].alphaValue = 0.3
        cells[index].alphaValue = 0.3
        addSubview(insertionLine)
        NSCursor.closedHand.push()
        defer {
            NSCursor.pop()
            ghost.removeFromSuperview()
            dragGhost = nil
            insertionLine.removeFromSuperview()
            labels.forEach { $0.alphaValue = 1 }
            cells.forEach { $0.alphaValue = 1 }
        }
        let grabOffset = convert(event.locationInWindow, from: nil).y - rowRect.minY
        var target = index
        func track(_ e: NSEvent) {
            let y = convert(e.locationInWindow, from: nil).y
            ghost.frame.origin.y = min(max(-h / 2, y - grabOffset), CGFloat(items.count) * h - h / 2)
            // The gap nearest the ghost's middle.
            target = min(items.count, max(0, Int(((ghost.frame.midY) / h).rounded())))
            insertionLine.frame = CGRect(x: -4, y: CGFloat(target) * h - 3, width: bounds.width + 4, height: 6)
            insertionLine.isHidden = target == index || target == index + 1
        }
        track(event)
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
            switch e.type {
            case .leftMouseDragged: track(e)
            case .keyDown where e.keyCode == 53: return       // Esc
            case .leftMouseUp:
                guard target != index, target != index + 1 else { return }
                var keys = items.map(\.def.key)
                let key = keys.remove(at: index)
                keys.insert(key, at: target > index ? target - 1 : target)
                commitOrder(keys)
                return
            default: break
            }
        }
    }

    /// Shows the new order at once, then writes it (synced as `propOrder`).
    private func commitOrder(_ keys: [String]) {
        let id = pageId
        let byKey = Dictionary(items.map { ($0.def.key, $0) }, uniquingKeysWith: { a, _ in a })
        items = keys.compactMap { byKey[$0] }
        let rawByKey = Dictionary(rawItems.map { ($0.def.key, $0) }, uniquingKeysWith: { a, _ in a })
        rawItems = keys.compactMap { rawByKey[$0] }
        rebuild()
        CollectionSupport.write { try await $0.setPropOrder(id, keys) }
    }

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
            let index = sender.tag
            var list: [CollectionSupport.MenuItem] = [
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
            ]
            // The keyboard way to reorder (dragging the label is the other).
            if items.count > 1 {
                list.append(.init("", inline: true))
                list.append(.init("Move Up", symbol: "arrow.up", action: index > 0 ? { [weak self] in self?.move(index, by: -1) } : nil))
                list.append(.init("Move Down", symbol: "arrow.down", action: index < items.count - 1 ? { [weak self] in self?.move(index, by: 1) } : nil))
            }
            list += [
                .init("", inline: true),
                .init("Remove Property", symbol: "trash", destructive: true) { CollectionSupport.setValue(nil, row: id, key: def.key) },
            ]
            menuItems = list
        }
        CollectionSupport.nsMenu(menuItems).popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 2), in: sender)
    }

    private func move(_ index: Int, by delta: Int) {
        var keys = items.map(\.def.key)
        let to = index + delta
        guard keys.indices.contains(index), keys.indices.contains(to) else { return }
        keys.swapAt(index, to)
        commitOrder(keys)
    }

    @objc private func addProperty(_ sender: NSButton) {
        askNewProperty(type: nil)
    }

    /// Add Property (the Edit menu's item pops this up at the caret): New
    /// Property… asks for a name with completion; the vault's most used names
    /// that this page doesn't have yet are one click away.
    public func addMenu() -> [CollectionSupport.MenuItem] {
        var items: [CollectionSupport.MenuItem] = [.init("New Property…", symbol: "plus") { [weak self] in self?.askNewProperty(type: nil) }]
        let suggestions = suggestedProperties().prefix(6)
        if !suggestions.isEmpty {
            items.append(.init("", inline: true))
            for info in suggestions {
                items.append(.init(info.name, symbol: info.type.symbol) { [weak self] in self?.addProperty(named: info.name, type: info.type) })
            }
        }
        items.append(.init("", inline: true))
        items.append(.init("Type", symbol: "square.grid.2x2", children: PropType.allCases.map { type in
            .init(type.title, symbol: type.symbol) { [weak self] in self?.askNewProperty(type: type) }
        }))
        return items
    }

    /// Registry names this page (or its collection) doesn't use yet, most used first.
    private func suggestedProperties() -> [PropertyInfo] {
        let have = Set(items.map { $0.def.name.lowercased() })
        return (CollectionSupport.store?.propertyRegistry() ?? []).filter { !have.contains($0.id) }
    }

    /// Adds a property: a column for a row (every page in the collection gets
    /// it), a property at the end for a loose page. A known name keeps its
    /// type's options.
    private func addProperty(named name: String, type: PropType) {
        let n = PageText.nfc(name).trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        let options = (type == .select || type == .multiSelect)
            ? (CollectionSupport.store?.propertyRegistry().first { $0.id == n.lowercased() }?.options ?? []) : []
        if let snap = collectionSnapshot {
            guard !snap.schema.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) else { return }
            CollectionSupport.saveSchema(snap.schema + [PropDef(name: n, type: type, options: options)], in: snap)
            return
        }
        let id = pageId
        let value = PropValue(type: type, value: type == .checkbox ? .bool(false) : .null)
        CollectionSupport.write { try await $0.addProp(id, name: n, value) }
    }

    private var newPropertyType: NSPopUpButton?
    private var registryForAsk: [PropertyInfo] = []

    /// A stock sheet: the name (a combo box that completes from the vault's
    /// properties; choosing a known one sets its type) and the type.
    private func askNewProperty(type: PropType?) {
        guard let window else { return }
        registryForAsk = suggestedProperties()
        let alert = NSAlert()
        alert.messageText = collection.map { "New Property in \($0.displayTitle)" } ?? "New Property"
        alert.informativeText = collection == nil ? "" : "Every page in the collection gets it."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let name = NSComboBox()
        name.completes = true
        name.numberOfVisibleItems = 8
        name.addItems(withObjectValues: registryForAsk.map(\.name))
        name.placeholderString = "Name"
        name.delegate = self
        name.stringValue = type == nil ? "" : (type?.title ?? "")
        let typeMenu = NSPopUpButton(frame: .zero, pullsDown: false)
        for t in PropType.allCases {
            typeMenu.addItem(withTitle: t.title)
            typeMenu.lastItem?.image = NSImage(systemSymbolName: t.symbol, accessibilityDescription: nil)
            typeMenu.lastItem?.representedObject = t.rawValue
        }
        typeMenu.selectItem(at: PropType.allCases.firstIndex(of: type ?? .text) ?? 0)
        newPropertyType = typeMenu
        let typeLabel = NSTextField(labelWithString: "Type:")
        let nameLabel = NSTextField(labelWithString: "Name:")
        let grid = NSGridView(views: [[nameLabel, name], [typeLabel, typeMenu]])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.columnSpacing = 8
        grid.rowSpacing = 10
        name.widthAnchor.constraint(equalToConstant: 220).isActive = true
        grid.frame = NSRect(x: 0, y: 0, width: 280, height: 58)
        alert.accessoryView = grid
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.newPropertyType = nil
            guard response == .alertFirstButtonReturn else { return }
            let chosen = (typeMenu.selectedItem?.representedObject as? String).flatMap(PropType.init(rawValue:)) ?? .text
            self.addProperty(named: name.stringValue, type: chosen)
        }
    }

    /// A known name typed or picked: its type (the one the vault uses most).
    private func presetType(for name: String) {
        guard let menu = newPropertyType,
              let info = registryForAsk.first(where: { $0.id == name.trimmingCharacters(in: .whitespaces).lowercased() }),
              let i = PropType.allCases.firstIndex(of: info.type) else { return }
        menu.selectItem(at: i)
    }

    public func comboBoxSelectionDidChange(_ notification: Notification) {
        guard let box = notification.object as? NSComboBox, box.indexOfSelectedItem >= 0,
              let name = box.itemObjectValue(at: box.indexOfSelectedItem) as? String else { return }
        presetType(for: name)
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let box = obj.object as? NSComboBox else { return }
        presetType(for: box.stringValue)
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

    /// Screenshots (`-BitShow propreorder|addproperty`): a row lifted mid-drag
    /// over the gap it would land in, or the Add Property sheet with `name` typed.
    public func showForScreenshot(_ what: String, name: String = "Ta") {
        layoutSubtreeIfNeeded()
        if what == "addproperty" {
            askNewProperty(type: nil)
            guard let alert = window?.attachedSheet, let box = Self.find(NSComboBox.self, in: alert.contentView) else { return }
            box.stringValue = name
            // What typing does: the completion, then the type of the name it completes to.
            if let match = registryForAsk.first(where: { $0.name.lowercased().hasPrefix(name.lowercased()) }) {
                box.stringValue = match.name
                presetType(for: match.name)
                if let editor = alert.fieldEditor(false, for: box) as? NSTextView {
                    editor.setSelectedRange(NSRange(location: (name as NSString).length, length: (match.name as NSString).length - (name as NSString).length))
                }
            }
            return
        }
        guard what == "propreorder", items.count > 2 else { return }
        let h = Self.rowHeight
        let rowRect = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        let ghost = makeGhost(rowRect)
        ghost.frame.origin.y = h * 1.55
        addSubview(ghost)
        labels[0].alphaValue = 0.3
        cells[0].alphaValue = 0.3
        insertionLine.frame = CGRect(x: -4, y: 2 * h - 3, width: bounds.width + 4, height: 6)
        addSubview(insertionLine)
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let v = view as? T { return v }
        for s in view.subviews { if let f = find(type, in: s) { return f } }
        return nil
    }

    /// `-BitShow cursors`.
    func probeCursors(_ report: (String, NSView, NSPoint) -> Void) {
        if let label = labels.first { report("label", label, NSPoint(x: label.bounds.maxX - 6, y: label.bounds.midY)) }
        for (n, cell) in cells.enumerated() { report("value\(n)", cell, NSPoint(x: 20, y: cell.bounds.midY)) }
        report("gap", self, NSPoint(x: Self.labelWidth - 7, y: Self.rowHeight / 2))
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

/// A property's name: a click opens its menu; on a loose page a drag moves the row.
final class PropertyLabel: NSButton {
    weak var owner: MacPropertiesView?

    override func mouseDown(with event: NSEvent) {
        guard let owner, let window else { return super.mouseDown(with: event) }
        let start = event.locationInWindow
        // A click or a drag? Wait for the mouse to move a little.
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp {
                sendAction(action, to: target)
                return
            }
            if hypot(e.locationInWindow.x - start.x, e.locationInWindow.y - start.y) > 3 {
                owner.reorder(from: tag, startingWith: e)
                return
            }
        }
    }
}

/// The card under a dragged row.
final class GhostCard: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        shadow = { let s = NSShadow(); s.shadowBlurRadius = 10; s.shadowOffset = NSSize(width: 0, height: -3); s.shadowColor = .black.withAlphaComponent(0.22); return s }()
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override func draw(_ dirtyRect: NSRect) {
        // Opaque: the rows it passes over must not show through.
        NSColor.textBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        NSColor.separatorColor.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).stroke()
    }
}

/// The insertion line a drag shows between rows (the look of a table's drop line).
final class InsertionLineView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setFill()
        NSColor.controlAccentColor.setStroke()
        let mid = bounds.midY
        let ring = NSBezierPath(ovalIn: CGRect(x: 1, y: mid - 2.5, width: 5, height: 5))
        ring.lineWidth = 1.5
        ring.stroke()
        CGRect(x: 6, y: mid - 1, width: bounds.width - 6, height: 2).fill()
    }
}
#endif

#if os(macOS)
extension MacPropertiesView {
    /// The first properties grid in a window (screenshots).
    public static func first(in window: NSWindow) -> MacPropertiesView? {
        OverlayChecks.all(MacPropertiesView.self, in: window.contentView ?? NSView()).first
    }
}
#endif
