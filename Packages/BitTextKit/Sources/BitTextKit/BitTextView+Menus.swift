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

    // MARK: - Structure (Edit ▸ Selection, Move Line, View ▸ Fold, Format ▸ Make)

    /// Edit ▸ Selection ▸ Expand Selection (⌃⇧→).
    @objc public func expandSelection(_ sender: Any?) { expandSelection() }
    /// Edit ▸ Selection ▸ Shrink Selection (⌃⇧←).
    @objc public func shrinkSelection(_ sender: Any?) { shrinkSelection() }
    /// Edit ▸ Selection ▸ Select Line (⌘L).
    override public func selectLine(_ sender: Any?) { selectLine() }
    /// Edit ▸ Selection ▸ Select Paragraph.
    override public func selectParagraph(_ sender: Any?) { selectParagraph() }
    /// Edit ▸ Move Line Up (⌥⌘↑).
    @objc public func moveLineUp(_ sender: Any?) { moveLines(up: true) }
    /// Edit ▸ Move Line Down (⌥⌘↓).
    @objc public func moveLineDown(_ sender: Any?) { moveLines(up: false) }
    /// View ▸ Fold Section (⌥⌘←).
    @objc public func foldSection(_ sender: Any?) { fold(true, all: false) }
    /// View ▸ Unfold Section (⌥⌘→).
    @objc public func unfoldSection(_ sender: Any?) { fold(false, all: false) }
    /// View ▸ Fold All (⇧⌥⌘←).
    @objc public func foldAll(_ sender: Any?) { fold(true, all: true) }
    /// View ▸ Unfold All (⇧⌥⌘→).
    @objc public func unfoldAll(_ sender: Any?) { fold(false, all: true) }
    /// Format ▸ Make List.
    @objc public func makeBulletList(_ sender: Any?) { makeList(.bullets) }
    /// Format ▸ Make Tasks.
    @objc public func makeTaskList(_ sender: Any?) { makeList(.tasks) }
    /// Format ▸ Make Numbered List.
    @objc public func makeNumberedList(_ sender: Any?) { makeList(.numbered) }
    /// Format ▸ Make Table.
    @objc public func makeTableFromLines(_ sender: Any?) { makeTable() }
    /// Format ▸ Link to Section…
    @objc public func insertSectionLink(_ sender: Any?) {
        startSectionLink()
        undoManager?.setActionName("Link to Section")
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
        format.addItem(withTitle: "Link to Section…", action: #selector(insertSectionLink(_:)), keyEquivalent: "")
        format.addItem(.separator())
        for (title, f) in [("Heading", EditCommands.LineFormat.heading), ("Subheading", .subheading), ("Body", .body)] {
            format.addItem(withTitle: title, action: #selector(formatLine(_:)), keyEquivalent: "").tag = EditCommands.LineFormat.allCases.firstIndex(of: f)!
        }
        format.addItem(withTitle: "Task", action: #selector(formatTask(_:)), keyEquivalent: "")
        // Several lines selected: they can become one list or a table (pull, never automatic).
        if selectsSeveralLines {
            format.addItem(.separator())
            format.addItem(withTitle: "Make List", action: #selector(makeBulletList(_:)), keyEquivalent: "")
            format.addItem(withTitle: "Make Tasks", action: #selector(makeTaskList(_:)), keyEquivalent: "")
            format.addItem(withTitle: "Make Numbered List", action: #selector(makeNumberedList(_:)), keyEquivalent: "")
            format.addItem(withTitle: "Make Table", action: #selector(makeTableFromLines(_:)), keyEquivalent: "")
        }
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
        case #selector(insertBlock(_:)), #selector(insertPageLink(_:)), #selector(insertSectionLink(_:)), #selector(moveLineUp(_:)), #selector(moveLineDown(_:)):
            return editable
        case #selector(makeBulletList(_:)), #selector(makeTaskList(_:)), #selector(makeNumberedList(_:)), #selector(makeTableFromLines(_:)):
            return editable && selectsSeveralLines
        case #selector(expandSelection(_:)), #selector(selectLine(_:)), #selector(selectParagraph(_:)):
            return true
        case #selector(shrinkSelection(_:)):
            return selectedRange().length > 0
        case #selector(foldSection(_:)):
            return canFoldAtCaret
        case #selector(unfoldSection(_:)):
            return canUnfoldAtCaret
        case #selector(foldAll(_:)):
            return !Folding.headings(engine.document, engine.storage.string as NSString).isEmpty
        case #selector(unfoldAll(_:)):
            return hasFolds
        default:
            return super.validateMenuItem(item)
        }
    }

    // MARK: - Substitutions and spelling, remembered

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
