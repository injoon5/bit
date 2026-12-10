#if os(macOS)
import AppKit
import BitKit

/// A property value on the Mac: the stock control for its type, borderless
/// (a collection table's cells, a page's properties grid). It writes its
/// own edits: typed text as `PropValue.parse` reads it, a cleared value by
/// the clear rule (`onLoosePage`: a loose page keeps the property), new
/// options into the collection's schema. A page link is a token
/// field of pages, completed by title; a token's menu opens its page.
///
/// Tags and page links show as `PillsView` at rest (D-24, D-25); a click on
/// it (not on a link) puts the token field in its place to edit, and editing's
/// end puts the pills back. A date reads in words (D-26); a long text value
/// ends in an ellipsis until it's edited (S-33).
final class ValueCell: NSTableCellView, NSTextFieldDelegate, NSTokenFieldDelegate {
    private var control: NSView?
    private var pills: PillsView?
    private var cellFont = NSFont.systemFont(ofSize: 13)
    private var family: PageFont = .sfPro
    private var padding: CGFloat = 8
    private var kind: PropType?
    private var rowId = ""
    private var def: PropDef?
    private var value: PropValue?
    /// The collection new options join (nil on a loose page: its options come from the registry).
    private var collection: CollectionContext?
    private var onLoosePage = false
    private var popupOptions: [String]?
    /// What the control was last set to show; a configure with the same is skipped (scrolling makes a screenful
    /// at once). Cleared when the control changes under the pointer, so the next configure sets it again.
    private struct Shown: Equatable {
        var def: PropDef
        var value: PropValue?
        var font: NSFont
        var family: PageFont
        var padding: CGFloat
        var numbersRight: Bool
        /// A date reads without its year in this year (D-26): a new year shows it again.
        var year: Int
    }
    private var shown: Shown?
    /// What the control was last placed for: it moves only when one of these changes.
    private var placed: (size: CGSize, padding: CGFloat, font: NSFont)?

    func configure(def: PropDef, value: PropValue?, row: String, theme: EditorTheme, padding: CGFloat, collection: CollectionContext?,
                   onLoosePage: Bool, numbersRight: Bool = true) {
        self.padding = padding
        self.rowId = row
        self.def = def
        self.value = value
        self.collection = collection
        self.onLoosePage = onLoosePage
        let font = BitFonts.font(theme.font, size: theme.tableFontSize)
        let now = Shown(def: def, value: value, font: font, family: theme.font, padding: padding, numbersRight: numbersRight,
                        year: def.type == .date ? DailyNotes.calendar.component(.year, from: Date()) : 0)
        // Tags' menus also offer the vault's tags, and a page link's pills show the pages' current titles: those read the store.
        let readsStore = def.type == .page || PageTags.isTagsProperty(def.name)
        if now == shown, control != nil, !readsStore { return }
        shown = now
        cellFont = font
        family = theme.font
        if kind != def.type || control == nil {
            control?.removeFromSuperview()
            pills?.removeFromSuperview()
            pills = nil
            control = make(def.type)
            addSubview(control!)
            placed = nil
            if def.type == .multiSelect || def.type == .page {
                let p = PillsView()
                p.onEdit = { [weak self] in self?.beginTokenEditing() }
                p.onOpen = { CollectionSupport.openPage($0) }
                addSubview(p)
                pills = p
            }
            kind = def.type
        }
        switch control {
        case let field as NSTokenField:
            // The token field is filled when editing starts; while it edits, a reload leaves it be.
            field.font = font
            if field.isHidden { pills?.set(Self.pillItems(value, type: def.type), font: font, family: theme.font) }
        case let field as NSTextField:
            field.font = font
            field.stringValue = value?.display ?? ""
            field.alignment = def.type == .number && numbersRight ? .right : .natural
            field.textColor = def.type == .url ? .linkColor : .labelColor
        case let popup as NSPopUpButton:
            // The menu is rebuilt only when the options change (it was most of a row's cost while scrolling).
            let options = CollectionSupport.choices(def, value: value)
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
            // A date in words ("Oct 2"); the picker and the stored value stay ISO.
            let shown = def.type == .date ? ValueDates.words(value?.display ?? "") : value?.display ?? ""
            button.title = shown.isEmpty ? "—" : shown
            button.contentTintColor = value?.isEmpty == false ? .labelColor : .tertiaryLabelColor
        default: break
        }
        control?.setAccessibilityLabel(def.name)
        needsLayout = true
    }

    /// The control now shows something the cell didn't set (a click, a pick, typing): the next configure sets it.
    private func forgetShown() { shown = nil }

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
        case .multiSelect, .page:
            let f = PillTokenField()
            f.allowsWritingTools = false
            f.isHidden = true
            f.onEnd = { [weak self] in self?.endTokenEditing() }
            f.isBordered = false
            f.drawsBackground = false
            f.focusRingType = .none
            f.tokenStyle = type == .page ? .rounded : .squared
            if type == .page { f.placeholderString = "" }
            f.cell?.wraps = false
            f.cell?.isScrollable = true
            // Tokens that don't fit stop at the column's edge (long tags ran past the
            // table's right edge; views don't clip to their bounds by default since macOS 14).
            f.clipsToBounds = true
            f.delegate = self
            return f
        default:
            let f = NSTextField()
            f.isBordered = false
            f.drawsBackground = false
            f.isEditable = true
            f.allowsWritingTools = false
            f.focusRingType = .none
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
            // Not scrollable, so a long value ends in "…" at rest (S-33); a single-line
            // field still scrolls its text while it's being edited.
            f.cell?.isScrollable = false
            f.placeholderString = ""
            f.delegate = self
            return f
        }
    }

    override func layout() {
        super.layout()
        if !clipsToBounds { clipsToBounds = true }   // nothing in a cell draws into the next column
        guard let control else { return }
        if let placed, placed.size == bounds.size, placed.padding == padding, placed.font == cellFont { return }
        placed = (bounds.size, padding, cellFont)
        let h = min(bounds.height, (control as? NSControl)?.intrinsicContentSize.height ?? 20)
        var x = padding - 2, w = bounds.width - 2 * padding + 4
        if kind == .checkbox { let s = control.fittingSize; x = padding; w = s.width }
        control.frame = CGRect(x: x, y: ((bounds.height - h) / 2).rounded(), width: max(10, w), height: h)
        pills?.frame = CGRect(x: padding, y: 0, width: max(10, bounds.width - 2 * padding), height: bounds.height)
    }

    /// The control is inset and only as tall as its text: a click in the rest of the drawn cell
    /// is the control's too (B-12). A field edits (the caret at the end), a pop-up opens, a date
    /// opens its picker, a checkbox toggles, pills turn into the token field.
    override func mouseDown(with event: NSEvent) {
        switch control {
        case is NSTokenField where pills?.isHidden == false:
            beginTokenEditing()
        case let field as NSTextField where field.isEditable && !field.isHidden:
            guard window?.makeFirstResponder(field) == true else { return super.mouseDown(with: event) }
            let end = (field.currentEditor()?.string as NSString?)?.length ?? 0
            field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
        case let button as NSButton where button.isEnabled:
            button.performClick(nil)
        default:
            super.mouseDown(with: event)
        }
    }

    // MARK: - Pills and the token field

    /// A value's pills: its tags, or its pages with their current title and glyph.
    static func pillItems(_ value: PropValue?, type: PropType) -> [PillsView.Item] {
        guard let value else { return [] }
        if type == .page {
            return value.pageRefs.map { ref in
                let s = CollectionSupport.store?.summary(ref.id)
                let title = s.map { $0.title.isEmpty ? PageText.untitled : $0.title } ?? (ref.title.isEmpty ? PageText.untitled : ref.title)
                return .page(id: ref.id, title: title, symbol: s?.symbol ?? "doc.text", tint: s?.iconColor)
            }
        }
        return value.strings.map { .tag($0) }
    }

    private func beginTokenEditing() {
        forgetShown()
        guard let field = control as? NSTokenField, let def else { return }
        field.objectValue = def.type == .page ? (value?.pageRefs ?? []).map(PageToken.init) : (value?.strings ?? [])
        field.isHidden = false
        pills?.isHidden = true
        guard window?.makeFirstResponder(field) == true else { endTokenEditing(); return }
        let end = (field.currentEditor()?.string as NSString?)?.length ?? 0
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
    }

    /// Editing ended (its value already written): the pills come back with what the field holds.
    private func endTokenEditing() {
        forgetShown()
        guard let field = control as? NSTokenField, let def else { return }
        let tokens = field.objectValue as? [Any] ?? []
        let items: [PillsView.Item]
        if def.type == .page {
            items = Self.pillItems(.pages(tokens.compactMap { ($0 as? PageToken)?.ref }), type: .page)
        } else {
            items = tokens.compactMap { $0 as? String }.map { .tag($0) }
        }
        field.isHidden = true
        pills?.isHidden = false
        pills?.set(items, font: cellFont, family: family)
    }

    // MARK: - Edits

    private func set(_ new: PropValue?) {
        forgetShown()
        guard let def else { return }
        CollectionSupport.set(new, type: def.type, onLoosePage: onLoosePage, row: rowId, key: def.key)
    }

    @objc private func toggled(_ sender: NSButton) {
        set(sender.state == .on ? .checkbox(true) : nil)
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        forgetShown()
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
        picker.popover = popover
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    /// Text, number, URL and multi-select fields: written when editing ends.
    func controlTextDidEndEditing(_ obj: Notification) {
        forgetShown()
        guard let def, let field = obj.object as? NSTextField else { return }
        if def.type == .page, let tokens = field as? NSTokenField {
            // Tokens are pages; a title nothing has is dropped.
            let refs = (tokens.objectValue as? [Any] ?? []).compactMap { ($0 as? PageToken)?.ref ?? ($0 as? String).flatMap(Self.page(titled:)) }
            let new: PropValue? = refs.isEmpty ? PropValue.cleared(.page, onLoosePage: onLoosePage) : .pages(refs)
            if new != value { set(new) }
            tokens.objectValue = refs.map(PageToken.init)
            return
        }
        let text = ((field as? NSTokenField)?.objectValue as? [String])?.joined(separator: ",") ?? field.stringValue
        switch CollectionSupport.commit(text, def: def, old: value, onLoosePage: onLoosePage, row: rowId) {
        case .invalid: field.stringValue = value?.display ?? ""
        case .value(let new):
            if def.type == .multiSelect, let collection { CollectionSupport.addOptions(new?.strings ?? [], to: def.key, in: collection) }
        }
    }

    // MARK: - Values in use (a text, URL or number field)

    /// The values this property already has elsewhere, read once per edit.
    private var valueChoices: [String]?
    private var completingValue = false
    private var deletingValue = false
    private var completesValues: Bool { def.map { [.text, .url, .number].contains($0.type) } ?? false }

    func controlTextDidBeginEditing(_ obj: Notification) { valueChoices = nil }

    /// Typing at the end of a value offers the values in use that fit it (the stock completion
    /// list, nothing chosen until you pick); deleting doesn't, and nor does composing text.
    func controlTextDidChange(_ obj: Notification) {
        defer { deletingValue = false }
        guard completesValues, !completingValue, !deletingValue, let editor = obj.userInfo?["NSFieldEditor"] as? NSTextView,
              !editor.hasMarkedText(), editor.selectedRange().length == 0,
              editor.selectedRange().location == (editor.string as NSString).length else { return }
        completingValue = true
        editor.complete(nil)
        completingValue = false
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.deleteBackward(_:)) || commandSelector == #selector(NSResponder.deleteForward(_:)) {
            deletingValue = true
        }
        return false
    }

    func control(_ control: NSControl, textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange,
                 indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String] {
        guard completesValues, !(control is NSTokenField), let def else { return words }
        if valueChoices == nil {
            valueChoices = CollectionSupport.store?.propertyValues(name: def.name, key: def.key, collection: collection?.pageId, excluding: rowId) ?? []
        }
        let typed = textView.string as NSString
        // The field editor replaces only the word being typed: each value from there on.
        let head = typed.substring(to: min(charRange.location, typed.length))
        index.pointee = -1
        return ValueCompletion.matches(typed as String, in: valueChoices ?? []).compactMap { v in
            if head.isEmpty { return v }
            guard v.range(of: head, options: [.caseInsensitive, .anchored]) != nil, (v as NSString).length > (head as NSString).length else { return nil }
            return (v as NSString).substring(from: (head as NSString).length)
        }
    }

    func tokenField(_ tokenField: NSTokenField, completionsForSubstring substring: String, indexOfToken tokenIndex: Int,
                    indexOfSelectedItem selectedIndex: UnsafeMutablePointer<Int>?) -> [Any]? {
        guard let def else { return nil }
        if def.type == .page {
            // Pages by title, as `[[` completes them: the best matches first.
            let pages = (CollectionSupport.store?.summaries() ?? []).filter { $0.kind == .note || $0.kind == .collection || $0.kind == .daily }
            let scored = pages.compactMap { s in FuzzyMatch.score(substring, s.displayTitle).map { (s.displayTitle, $0) } }
            var seen = Set<String>()
            return scored.sorted { $0.1 > $1.1 }.map(\.0).filter { seen.insert($0).inserted }.prefix(12).map { $0 }
        }
        return CollectionSupport.choices(def, value: value).filter { $0.localizedCaseInsensitiveContains(substring) }
    }

    // A page link's tokens: pages, shown by their current title.

    func tokenField(_ tokenField: NSTokenField, representedObjectForEditing editingString: String) -> Any? {
        guard def?.type == .page else { return editingString }
        return Self.page(titled: editingString).map(PageToken.init) ?? editingString
    }

    func tokenField(_ tokenField: NSTokenField, displayStringForRepresentedObject representedObject: Any) -> String? {
        guard let t = representedObject as? PageToken else { return representedObject as? String }
        return CollectionSupport.title(of: t.ref.id).map { $0.isEmpty ? PageText.untitled : $0 } ?? t.ref.title
    }

    func tokenField(_ tokenField: NSTokenField, editingStringForRepresentedObject representedObject: Any) -> String? {
        (representedObject as? PageToken).map { CollectionSupport.title(of: $0.ref.id) ?? $0.ref.title } ?? representedObject as? String
    }

    func tokenField(_ tokenField: NSTokenField, hasMenuForRepresentedObject representedObject: Any) -> Bool { representedObject is PageToken }

    func tokenField(_ tokenField: NSTokenField, menuForRepresentedObject representedObject: Any) -> NSMenu? {
        guard let t = representedObject as? PageToken else { return nil }
        let menu = NSMenu()
        let title = CollectionSupport.title(of: t.ref.id) ?? t.ref.title
        menu.addItem(MenuClosure.item("Open “\(title.isEmpty ? PageText.untitled : title)”") { CollectionSupport.openPage(t.ref.id) })
        return menu
    }

    /// The live page with this title (any case), the newest first.
    static func page(titled title: String) -> PageRef? {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let s = CollectionSupport.store?.summaries().first(where: {
            ($0.kind == .note || $0.kind == .collection || $0.kind == .daily) && $0.displayTitle.caseInsensitiveCompare(t) == .orderedSame
        }) else { return nil }
        return PageRef(id: s.id, title: s.title)
    }
}

/// A page link's token: the page (its id and the title it was linked with).
nonisolated final class PageToken: NSObject, Sendable {
    let ref: PageRef
    init(_ ref: PageRef) { self.ref = ref }
    override func isEqual(_ object: Any?) -> Bool { (object as? PageToken)?.ref.id == ref.id }
    override var hash: Int { ref.id.hashValue }
}

/// A stock graphical date picker with Clear; ISO dates in, ISO dates out.
final class DatePickerController: NSViewController {
    private let iso: String?
    private let done: (String?) -> Void
    private let picker = NSDatePicker()
    /// The popover it shows in: Clear closes it (its window's `performClose` only beeped, and
    /// it isn't presented by a view controller to dismiss it) (B-21).
    weak var popover: NSPopover?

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
        popover?.performClose(nil)
    }
}
#endif

#if os(macOS)
/// A token field that says when editing ends (resigning without a change included).
final class PillTokenField: NSTokenField {
    var onEnd: (() -> Void)?
    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onEnd?()
    }
}
#endif
