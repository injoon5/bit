#if os(macOS)
import AppKit
import BitKit

/// A property value on the Mac: the stock control for its type, borderless
/// (a collection table's cells, a page's properties grid). It writes its
/// own edits: typed text as `PropValue.parse` reads it, a cleared value by
/// the clear rule (`onLoosePage`: a loose page keeps the property), new
/// options into the collection's schema.
final class ValueCell: NSTableCellView, NSTextFieldDelegate, NSTokenFieldDelegate {
    private var control: NSView?
    private var padding: CGFloat = 8
    private var kind: PropType?
    private var rowId = ""
    private var def: PropDef?
    private var value: PropValue?
    /// The collection new options join (nil on a loose page: its options come from the registry).
    private var collection: CollectionContext?
    private var onLoosePage = false
    private var popupOptions: [String]?

    func configure(def: PropDef, value: PropValue?, row: String, theme: EditorTheme, padding: CGFloat, collection: CollectionContext?,
                   onLoosePage: Bool, numbersRight: Bool = true) {
        self.padding = padding
        self.rowId = row
        self.def = def
        self.value = value
        self.collection = collection
        self.onLoosePage = onLoosePage
        let font = BitFonts.font(theme.font, size: theme.tableFontSize)
        if kind != def.type || control == nil {
            control?.removeFromSuperview()
            control = make(def.type)
            addSubview(control!)
            kind = def.type
        }
        switch control {
        case let field as NSTokenField:
            field.font = font
            field.objectValue = value?.strings ?? []
        case let field as NSTextField:
            field.font = font
            field.stringValue = value?.display ?? ""
            field.alignment = def.type == .number && numbersRight ? .right : .natural
            field.textColor = def.type == .url ? .linkColor : .labelColor
        case let popup as NSPopUpButton:
            // The menu is rebuilt only when the options change (it was most of a row's cost while scrolling).
            let options = def.choices(value)
            if popupOptions != options || popup.font != font {
                popupOptions = options
                popup.font = font
                popup.removeAllItems()
                popup.addItem(withTitle: "—")
                popup.lastItem?.representedObject = ""
                for o in options { popup.addItem(withTitle: o); popup.lastItem?.representedObject = o }
                popup.menu?.addItem(.separator())
                popup.addItem(withTitle: "New Option…")
                popup.lastItem?.representedObject = nil
            }
            popup.selectItem(withTitle: value?.display.isEmpty == false ? value!.display : "—")
        case let box as NSButton where def.type == .checkbox:
            box.state = value?.bool == true ? .on : .off
        case let button as NSButton:
            button.font = font
            button.title = value?.display.isEmpty == false ? value!.display : "—"
            button.contentTintColor = value?.isEmpty == false ? .labelColor : .tertiaryLabelColor
        default: break
        }
        control?.setAccessibilityLabel(def.name)
        needsLayout = true
    }

    private func make(_ type: PropType) -> NSView {
        switch type {
        case .checkbox:
            return NSButton(checkboxWithTitle: "", target: self, action: #selector(toggled(_:)))
        case .select:
            let p = NSPopUpButton(frame: .zero, pullsDown: false)
            p.isBordered = false
            p.target = self
            p.action = #selector(picked(_:))
            (p.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
            return p
        case .date:
            let b = NSButton(title: "—", target: self, action: #selector(pickDate(_:)))
            b.isBordered = false
            b.alignment = .left
            return b
        case .multiSelect:
            let f = NSTokenField()
            f.isBordered = false
            f.drawsBackground = false
            f.focusRingType = .none
            f.tokenStyle = .squared
            f.cell?.wraps = false
            f.cell?.isScrollable = true
            f.delegate = self
            return f
        default:
            let f = NSTextField()
            f.isBordered = false
            f.drawsBackground = false
            f.isEditable = true
            f.focusRingType = .none
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
            f.cell?.isScrollable = true
            f.placeholderString = ""
            f.delegate = self
            return f
        }
    }

    override func layout() {
        super.layout()
        guard let control else { return }
        let h = min(bounds.height, (control as? NSControl)?.intrinsicContentSize.height ?? 20)
        var x = padding - 2, w = bounds.width - 2 * padding + 4
        if kind == .checkbox { let s = control.fittingSize; x = padding; w = s.width }
        control.frame = CGRect(x: x, y: ((bounds.height - h) / 2).rounded(), width: max(10, w), height: h)
    }

    // MARK: - Edits

    /// A control's edit; nil clears it.
    private func set(_ new: PropValue?) {
        guard let def else { return }
        CollectionSupport.set(new, type: def.type, onLoosePage: onLoosePage, row: rowId, key: def.key)
    }

    @objc private func toggled(_ sender: NSButton) {
        set(sender.state == .on ? .checkbox(true) : nil)
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        guard let def, let item = sender.selectedItem else { return }
        guard let option = item.representedObject as? String else {
            // New Option…
            let (row, collection, loose, value) = (rowId, collection, onLoosePage, value)
            CollectionSupport.ask(.init("New Option"), in: window) { name in
                let n = name.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                if let collection { CollectionSupport.addOptions([n], to: def.key, in: collection) }
                CollectionSupport.set(def.adding(n, to: value), type: def.type, onLoosePage: loose, row: row, key: def.key)
            }
            return
        }
        set(option.isEmpty ? nil : .select(option))
    }

    @objc private func pickDate(_ sender: NSButton) {
        let picker = DatePickerController(iso: value?.string) { [weak self] iso in self?.set(iso.map { .date($0) }) }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = picker
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// Text, number, URL and multi-select fields: written when editing ends.
    func controlTextDidEndEditing(_ obj: Notification) {
        guard let def, let field = obj.object as? NSTextField else { return }
        let text = ((field as? NSTokenField)?.objectValue as? [String])?.joined(separator: ",") ?? field.stringValue
        let new: PropValue?
        switch PropValue.parse(text, as: def.type) {
        case .invalid: field.stringValue = value?.display ?? ""; return     // not a number: keep the old value
        case .empty: new = PropValue.cleared(def.type, onLoosePage: onLoosePage)
        case .value(let v): new = v
        }
        if def.type == .multiSelect, let collection { CollectionSupport.addOptions(new?.strings ?? [], to: def.key, in: collection) }
        if new != value { CollectionSupport.setValue(new, row: rowId, key: def.key) }
    }

    func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String, indexOfToken tokenIndex: Int,
                    indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        def?.options.filter { $0.localizedCaseInsensitiveContains(substring) }
    }
}

/// A stock graphical date picker with Clear; ISO dates in, ISO dates out.
final class DatePickerController: NSViewController {
    private let iso: String?
    private let done: (String?) -> Void
    private let picker = NSDatePicker()

    init(iso: String?, done: @escaping (String?) -> Void) {
        self.iso = iso
        self.done = done
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        picker.datePickerStyle = .clockAndCalendar
        picker.datePickerElements = .yearMonthDay
        picker.isBordered = false
        picker.drawsBackground = false
        picker.dateValue = iso.flatMap { DailyNotes.date(fromISO: $0) } ?? Date()
        picker.target = self
        picker.action = #selector(changed)
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearDate))
        clear.controlSize = .small
        let today = NSButton(title: "Today", target: self, action: #selector(setToday))
        today.controlSize = .small
        let buttons = NSStackView(views: [clear, NSView(), today])
        let stack = NSStackView(views: [picker, buttons])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        buttons.widthAnchor.constraint(equalTo: picker.widthAnchor).isActive = true
        view = stack
    }

    @objc private func changed() { done(DailyNotes.isoDate(picker.dateValue)) }
    @objc private func setToday() { picker.dateValue = Date(); changed() }
    @objc private func clearDate() {
        done(nil)
        view.window?.performClose(nil)
        presentingViewController?.dismiss(self)
    }
}
#endif
