#if os(macOS)
import AppKit
import BitKit

/// A page's properties (a labeled two-column grid under the title,
/// hidden when the page has none). The label is a quiet button whose menu
/// renames, retypes or removes the property; the value is the stock control
/// for its type, the same cells as the collection table. A row of a
/// collection shows the collection's columns; a loose page its own.
///
/// A loose page's rows reorder by dragging a label (an insertion line
/// shows where it lands; the order syncs as `propOrder`, 3-2). Add Property
/// completes names from the vault's registry, and a known name brings
/// its type and options; a loose page's select offers the options that name
/// has anywhere in the vault.
public final class MacPropertiesView: NSView, NSTextFieldDelegate, NSComboBoxDelegate {

    public var pageId: String { grid.page?.id ?? "" }
    public var onHeightChange: (() -> Void)?
    public var theme: EditorTheme = .mac { didSet { if theme != oldValue { rebuild() } } }

    private var grid = PropertyGrid()
    var items: [PropertyGrid.Item] { grid.items }
    var labels: [PropertyLabel] = []
    var cells: [ValueCell] = []
    private let add = HoverButton(symbol: "plus", title: "Add Property", help: "Add Property")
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

    public func update(page: Page, collection: Page?) {
        switch grid.update(page: page, collection: collection) {
        case .unchanged: return
        // Don't rebuild under a field being edited: its value comes back as the same row.
        case .values where (window?.firstResponder as? NSTextView).flatMap({ $0.delegate as? NSView })?.isDescendant(of: self) == true: return
        default: rebuild()
        }
    }

    /// The height to reserve under the title (0 when there's nothing to show).
    public var fittingHeight: CGFloat {
        items.isEmpty ? 0 : CGFloat(items.count) * Self.rowHeight + 30
    }

    private func rebuild() {
        let font = BitFonts.font(theme.font, size: theme.tableFontSize)
        while labels.count > items.count { labels.removeLast().removeFromSuperview(); cells.removeLast().removeFromSuperview() }
        let context = grid.context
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
            label.toolTip = grid.canReorder ? "\(item.def.name) (\(item.def.type.title)). Drag to reorder." : "\(item.def.name) (\(item.def.type.title))"
            cells[i].configure(def: item.def, value: item.value, row: pageId, theme: theme, padding: 6, collection: context,
                               onLoosePage: grid.onLoosePage, numbersRight: false)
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

    // MARK: - Reordering

    /// Row `index` lifted for a drag: its image as a ghost card over the grid,
    /// the row dimmed under it, and the insertion line ready.
    func liftRow(_ index: Int) -> NSView {
        let h = Self.rowHeight
        let rowRect = CGRect(x: 0, y: CGFloat(index) * h, width: bounds.width, height: h)
        let card = GhostCard(frame: rowRect.insetBy(dx: -6, dy: 0))
        let image = NSImageView(frame: CGRect(x: 6, y: 0, width: rowRect.width, height: rowRect.height))
        if let rep = bitmapImageRepForCachingDisplay(in: rowRect) {
            cacheDisplay(in: rowRect, to: rep)
            let i = NSImage(size: rowRect.size)
            i.addRepresentation(rep)
            image.image = i
        }
        card.addSubview(image)
        addSubview(card)
        labels[index].alphaValue = 0.3
        cells[index].alphaValue = 0.3
        addSubview(insertionLine)
        return card
    }

    /// Moves the lifted row's ghost to `y` (its top) and shows where it would
    /// land; returns that place (an index between rows, 0…count).
    @discardableResult
    func placeGhost(_ ghost: NSView, at y: CGFloat, from index: Int) -> Int {
        let h = Self.rowHeight
        ghost.frame.origin.y = min(max(-h / 2, y), CGFloat(items.count) * h - h / 2)
        let target = min(items.count, max(0, Int(((ghost.frame.midY) / h).rounded())))
        insertionLine.frame = CGRect(x: -4, y: CGFloat(target) * h - 3, width: bounds.width + 4, height: 6)
        insertionLine.isHidden = target == index || target == index + 1
        return target
    }

    private let insertionLine = InsertionLineView()

    /// A label was dragged: follow the mouse with the row's image, show where
    /// it would land, and write the new order on release (Esc cancels).
    fileprivate func reorder(from index: Int, startingWith event: NSEvent) {
        guard grid.canReorder, index < items.count, let window else { return }
        let ghost = liftRow(index)
        NSCursor.closedHand.push()
        defer {
            NSCursor.pop()
            ghost.removeFromSuperview()
            insertionLine.removeFromSuperview()
            labels.forEach { $0.alphaValue = 1 }
            cells.forEach { $0.alphaValue = 1 }
        }
        let grabOffset = convert(event.locationInWindow, from: nil).y - CGFloat(index) * Self.rowHeight
        var target = index
        func track(_ e: NSEvent) {
            target = placeGhost(ghost, at: convert(e.locationInWindow, from: nil).y - grabOffset, from: index)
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
                grid.reorder(keys)
                rebuild()
                return
            default: break
            }
        }
    }

    // MARK: - Menus

    /// Prompts as sheets on this view's window (menus keep it weakly).
    private var ask: CollectionSupport.Ask {
        { [weak self] prompt, done in CollectionSupport.ask(prompt, in: self?.window, done: done) }
    }

    @objc private func labelMenu(_ sender: NSButton) {
        let index = sender.tag
        // The keyboard way to reorder (dragging the label is the other).
        var reorder: [CollectionSupport.MenuItem] = []
        if items.count > 1 {
            reorder = [
                .separator,
                .init("Move Up", symbol: "arrow.up", action: index > 0 ? { [weak self] in self?.move(index, by: -1) } : nil),
                .init("Move Down", symbol: "arrow.down", action: index < items.count - 1 ? { [weak self] in self?.move(index, by: 1) } : nil),
            ]
        }
        let menuItems = grid.labelMenu(index, reorder: reorder, ask: ask)
        guard !menuItems.isEmpty else { return }
        CollectionSupport.nsMenu(menuItems).popUp(positioning: nil, at: CGPoint(x: 0, y: sender.bounds.maxY + 2), in: sender)
    }

    private func move(_ index: Int, by delta: Int) {
        grid.move(index, by: delta)
        rebuild()
    }

    @objc private func addProperty(_ sender: NSButton) {
        askNewProperty(type: nil)
    }

    /// Add Property (the Edit menu's item pops this up at the caret): New
    /// Property… asks for a name with completion; the vault's most used names
    /// that this page doesn't have yet are one click away.
    public func addMenu() -> [CollectionSupport.MenuItem] {
        grid.addMenu(suggesting: 6) { [weak self] in self?.askNewProperty(type: nil) } + [
            .separator,
            .init("Type", symbol: "square.grid.2x2", children: PropType.allCases.map { type in
                .init(type.title, symbol: type.symbol) { [weak self] in self?.askNewProperty(type: type) }
            }),
        ]
    }

    private var newPropertyType: NSPopUpButton?
    var registryForAsk: [PropertyInfo] = []

    /// A stock sheet: the name (a combo box that completes from the vault's
    /// properties; choosing a known one sets its type) and the type.
    func askNewProperty(type: PropType?) {
        guard let window else { return }
        registryForAsk = grid.suggestions()
        let alert = NSAlert()
        alert.messageText = grid.collection.map { "New Property in \($0.displayTitle)" } ?? "New Property"
        alert.informativeText = grid.onLoosePage ? "" : "Every page in the collection gets it."
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        let name = NSComboBox()
        name.allowsWritingTools = false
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
            typeMenu.lastItem?.preferredImageVisibility = .visible
            typeMenu.lastItem?.representedObject = t.rawValue
        }
        typeMenu.selectItem(at: PropType.allCases.firstIndex(of: type ?? .text) ?? 0)
        newPropertyType = typeMenu
        let typeLabel = NSTextField(labelWithString: "Type:")
        let nameLabel = NSTextField(labelWithString: "Name:")
        let gridView = NSGridView(views: [[nameLabel, name], [typeLabel, typeMenu]])
        gridView.column(at: 0).xPlacement = .trailing
        gridView.rowAlignment = .firstBaseline
        gridView.columnSpacing = 8
        gridView.rowSpacing = 10
        name.widthAnchor.constraint(equalToConstant: 220).isActive = true
        gridView.frame = NSRect(x: 0, y: 0, width: 280, height: 58)
        alert.accessoryView = gridView
        alert.window.initialFirstResponder = name
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            self.newPropertyType = nil
            guard response == .alertFirstButtonReturn else { return }
            let chosen = (typeMenu.selectedItem?.representedObject as? String).flatMap(PropType.init(rawValue:)) ?? .text
            self.grid.addProperty(named: name.stringValue, type: chosen)
        }
    }

    /// A known name typed or picked: its type (the one the vault uses most).
    func presetType(for name: String) {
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
}

/// A property's name: a click opens its menu; on a loose page a drag moves the row.
final class PropertyLabel: NSButton {
    weak var owner: MacPropertiesView?

    override func mouseDown(with event: NSEvent) {
        guard let owner, let window else { return super.mouseDown(with: event) }
        let start = event.locationInWindow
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
