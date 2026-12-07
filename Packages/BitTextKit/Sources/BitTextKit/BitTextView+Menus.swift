#if os(macOS)
import AppKit
import BitKit

/// The menu bar's side of the Mac editor: Format with check marks, Insert
/// (the slash commands as menu items), and Edit ▸ Substitutions and Spelling
/// remembered for every editor, as TextEdit does.
extension BitTextView {

    // MARK: - Format

    /// Format ▸ Code (inline): `` `code` ``.
    @objc public func formatCode(_ sender: Any?) {
        wrapSelection("`")
        undoManager?.setActionName("Code")
    }

    /// Format ▸ Heading, Subheading, Body, lists, Quote: the item's tag is a `LineFormat` index.
    @objc public func formatLine(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, EditCommands.LineFormat.allCases.indices.contains(tag) else { return }
        let format = EditCommands.LineFormat.allCases[tag]
        if runCommand({ EditCommands.setLineFormat(format, text: $0, document: $1, selection: $2) }) {
            undoManager?.setActionName((sender as? NSMenuItem)?.title ?? "Format")
        }
    }

    /// Insert ▸ …: the item's tag is a `SlashCommand` index. Line commands
    /// rewrite the caret's line as the slash command would; image and
    /// collection open the owner's picker.
    @objc public func insertBlock(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, SlashCommand.allCases.indices.contains(tag) else { return }
        let command = SlashCommand.allCases[tag]
        switch command {
        case .image, .collection:
            callbacks.pick?(command)
        default:
            let caret = selectedRange().location
            runSlash(command, trigger: caret..<caret)
            undoManager?.setActionName("Insert \(command.title)")
        }
    }

    /// The right-click menu's Format submenu (as on the iPhone): after the
    /// Cut / Copy / Paste group, the same commands as the menu bar's Format.
    func addFormatSubmenu(to menu: NSMenu) {
        guard isEditable, let paste = menu.items.firstIndex(where: { $0.action == #selector(paste(_:)) }) else { return }
        let format = NSMenu(title: "Format")
        format.addItem(withTitle: "Bold", action: #selector(formatBold(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Italic", action: #selector(formatItalic(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Code", action: #selector(formatCode(_:)), keyEquivalent: "")
        format.addItem(withTitle: "Link to Page…", action: #selector(insertPageLink(_:)), keyEquivalent: "")
        format.addItem(.separator())
        for (title, f) in [("Heading", EditCommands.LineFormat.heading), ("Subheading", .subheading), ("Body", .body)] {
            format.addItem(withTitle: title, action: #selector(formatLine(_:)), keyEquivalent: "").tag = EditCommands.LineFormat.allCases.firstIndex(of: f)!
        }
        format.addItem(withTitle: "Task", action: #selector(formatTask(_:)), keyEquivalent: "")
        for item in format.items { item.target = self }
        let item = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        item.submenu = format
        // The end of Paste's group (the next separator), else right after Paste.
        let end = menu.items[(paste + 1)...].firstIndex(where: \.isSeparatorItem) ?? (paste + 1)
        menu.insertItem(.separator(), at: end)
        menu.insertItem(item, at: end + 1)
    }

    private func caretRuns() -> (line: MarkdownDocument.Line, offset: Int)? {
        let doc = engine.document
        guard !doc.lines.isEmpty else { return nil }
        let at = selectedRange().location
        let line = doc.lines[doc.lineIndex(containing: at)]
        return (line, at - line.start)
    }

    /// Whether the caret (or the selection's start) sits inside a span of `style`.
    private func caretIsInside(_ style: InlineStyle) -> Bool {
        guard let (line, offset) = caretRuns() else { return false }
        let sel = selectedRange()
        return line.style.runs.contains { run in
            run.style.contains(style) && (sel.length > 0
                ? run.range.lowerBound <= offset && offset + sel.length <= run.range.upperBound
                : run.range.lowerBound < offset && offset <= run.range.upperBound)
        }
    }

    public override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let undo = validateOwnUndo(item) { return undo }
        let editable = isEditable
        switch item.action {
        case #selector(formatBold(_:)):
            item.state = caretIsInside(.strong) ? .on : .off
            return editable
        case #selector(formatItalic(_:)):
            item.state = caretIsInside(.emphasis) ? .on : .off
            return editable
        case #selector(formatCode(_:)):
            item.state = caretIsInside(.code) ? .on : .off
            return editable
        case #selector(formatTask(_:)):
            let format = EditCommands.lineFormat(document: engine.document, at: selectedRange().location)
            item.state = format == .task ? .on : .off
            return editable && format != nil
        case #selector(formatLine(_:)):
            let format = EditCommands.lineFormat(document: engine.document, at: selectedRange().location)
            let mine = EditCommands.LineFormat.allCases.indices.contains(item.tag) ? EditCommands.LineFormat.allCases[item.tag] : nil
            item.state = format != nil && format == mine ? .on : .off
            return editable && format != nil
        case #selector(insertBlock(_:)), #selector(insertPageLink(_:)):
            return editable
        default:
            return super.validateMenuItem(item)
        }
    }

    // MARK: - Substitutions and spelling, remembered

    /// Edit ▸ Substitutions and Spelling and Grammar: what the person turned on
    /// or off, for every editor and across launches. Text Replacement is on
    /// by default (it is typing, not formatting); smart quotes, dashes and
    /// copy/paste stay off (the file is markdown) until turned on.
    enum TextPreferences {
        static let changed = Notification.Name("BitTextPreferencesChanged")
        static let quotes = "BitSmartQuotes", dashes = "BitSmartDashes", replacement = "BitTextReplacement"
        static let smartInsert = "BitSmartCopyPaste", spelling = "BitSpellingWhileTyping"

        static func value(_ key: String) -> Bool {
            if UserDefaults.standard.object(forKey: key) == nil { return key == replacement || key == spelling }
            return UserDefaults.standard.bool(forKey: key)
        }

        static func set(_ key: String, _ on: Bool) {
            UserDefaults.standard.set(on, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    /// Applies the remembered choices (at init, and when another editor changed one).
    func applyTextPreferences() {
        let p = TextPreferences.self
        if isAutomaticQuoteSubstitutionEnabled != p.value(p.quotes) { isAutomaticQuoteSubstitutionEnabled = p.value(p.quotes) }
        if isAutomaticDashSubstitutionEnabled != p.value(p.dashes) { isAutomaticDashSubstitutionEnabled = p.value(p.dashes) }
        if isAutomaticTextReplacementEnabled != p.value(p.replacement) { isAutomaticTextReplacementEnabled = p.value(p.replacement) }
        if smartInsertDeleteEnabled != p.value(p.smartInsert) { smartInsertDeleteEnabled = p.value(p.smartInsert) }
        if isContinuousSpellCheckingEnabled != p.value(p.spelling) { isContinuousSpellCheckingEnabled = p.value(p.spelling) }
    }

    public override func toggleAutomaticQuoteSubstitution(_ sender: Any?) {
        super.toggleAutomaticQuoteSubstitution(sender)
        TextPreferences.set(TextPreferences.quotes, isAutomaticQuoteSubstitutionEnabled)
    }

    public override func toggleAutomaticDashSubstitution(_ sender: Any?) {
        super.toggleAutomaticDashSubstitution(sender)
        TextPreferences.set(TextPreferences.dashes, isAutomaticDashSubstitutionEnabled)
    }

    public override func toggleAutomaticTextReplacement(_ sender: Any?) {
        super.toggleAutomaticTextReplacement(sender)
        TextPreferences.set(TextPreferences.replacement, isAutomaticTextReplacementEnabled)
    }

    public override func toggleSmartInsertDelete(_ sender: Any?) {
        super.toggleSmartInsertDelete(sender)
        TextPreferences.set(TextPreferences.smartInsert, smartInsertDeleteEnabled)
    }

    public override func toggleContinuousSpellChecking(_ sender: Any?) {
        super.toggleContinuousSpellChecking(sender)
        TextPreferences.set(TextPreferences.spelling, isContinuousSpellCheckingEnabled)
    }
}
#endif
