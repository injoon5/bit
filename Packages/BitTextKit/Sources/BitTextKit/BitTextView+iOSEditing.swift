#if os(iOS)
import UIKit
import UniformTypeIdentifiers
import BitKit

// The text view's editing helpers: Korean spelling marks, commands, and what Undo shows.
extension BitTextView {
    // MARK: - Korean spelling marks

    /// Words ignored with Ignore (for as long as the app runs).
    private static var ignored = Set<String>()

    /// One checker for every line: its ignore set holds the vault's words (3.13).
    private static let checker = UITextChecker()

    /// Misspelled Latin words in `line`, with UITextChecker's guesses, in the paragraph's own
    /// language when it has one (3.14), else the first preferred one UITextChecker has other
    /// than Korean (Korean is KoreanCheck's).
    /// https://developer.apple.com/documentation/uikit/uitextchecker
    static func latinIssues(in line: String) -> [KoreanCheck.Issue] {
        let languages = ParagraphLanguages.shared
        let latinLanguage = languages.language(for: line) ?? languages.defaultLanguage
        let ns = line as NSString
        var out: [KoreanCheck.Issue] = []
        var start = 0
        while start < ns.length {
            let r = checker.rangeOfMisspelledWord(in: line, range: NSRange(location: 0, length: ns.length),
                                                  startingAt: start, wrap: false, language: latinLanguage)
            guard r.location != NSNotFound, r.length > 0 else { break }
            let guesses = checker.guesses(forWordRange: r, in: line, language: latinLanguage) ?? []
            out.append(KoreanCheck.Issue(range: r.location..<NSMaxRange(r), text: ns.substring(with: r), replacements: Array(guesses.prefix(3))))
            start = NSMaxRange(r)
        }
        return out
    }

    func installSpelling() {
        spelling.accepted = { word in
            BitTextView.ignored.contains(word) || UITextChecker.hasLearnedWord(word) || BitTextView.isVaultWord(word)
        }
        spelling.latinIssues = { line in BitTextView.latinIssues(in: line) }
        Self.checker.ignoredWords = Array(Self.vaultWords)
        NotificationCenter.default.addObserver(self, selector: #selector(vaultWordsChanged), name: VaultSpelling.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(paragraphLanguagesDetected(_:)), name: ParagraphLanguages.detected, object: nil)
        engine.styler.spelling = spelling
        spellingMenuDelegate.owner = self
        addInteraction(spellingMenu)
    }

    func scheduleSpelling(after delay: TimeInterval = 1.0) {
        spellingTimer?.invalidate()
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.runSpelling() }
        }
        RunLoop.main.add(timer, forMode: .default)
        spellingTimer = timer
    }

    private func runSpelling() {
        guard markedTextRange == nil, !engine.isComposing() else { return scheduleSpelling() }
        guard let lines = spelling.takeDirtyLines(of: engine.document, length: engine.storage.length, maxLines: 150) else { return }
        engine.restyleLines(spelling.check(engine, lines: lines))
        if spelling.dirty != nil { scheduleSpelling(after: 0.05) }   // a long page: the rest in small passes
    }

    func showSpellingMenuIfTapped() {
        let sel = selectedRange
        guard sel.length == 0, !isLoading, !isApplying, markedTextRange == nil, tapHandler.lastTouchWasTap(),
              !engine.document.lines.isEmpty else { return }
        let doc = engine.document
        let line = doc.lines[doc.lineIndex(containing: sel.location)]
        let text = (engine.storage.string as NSString).substring(with: NSRange(location: line.start, length: line.length))
        let rel = sel.location - line.start
        guard let issue = spelling.issues(forLine: text)?.first(where: { $0.range.lowerBound <= rel && rel <= $0.range.upperBound }),
              let rect = rect(for: NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count)) else { return }
        menuIssue = (NSRange(location: line.start + issue.range.lowerBound, length: issue.range.count), issue)
        spellingMenuDelegate.targetRect = rect
        spellingMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: "bit-spelling", sourcePoint: CGPoint(x: rect.midX, y: rect.minY)))
    }

    fileprivate func spellingMenuElements() -> [UIMenuElement] {
        guard let (range, issue) = menuIssue else { return [] }
        var items: [UIMenuElement] = issue.replacements.map { fix in
            UIAction(title: fix) { [weak self] _ in self?.applySpellingFix(range, original: issue.text, replacement: fix) }
        }
        items.append(UIAction(title: "Ignore") { [weak self] _ in
            BitTextView.ignored.insert(issue.text)
            self?.refreshSpelling(issue.text)
        })
        items.append(UIAction(title: "Learn Spelling") { [weak self] _ in
            UITextChecker.learnWord(issue.text)
            self?.refreshSpelling(issue.text)
        })
        return items
    }

    /// Marks show only while editing, like the system's. Redraws the visible part only.
    func setSpellingVisible(_ on: Bool) {
        guard engine.layoutDelegate.showsSpelling != on else { return }
        engine.layoutDelegate.showsSpelling = on
        redrawOnScreenFragments()
    }

    /// The vault's words changed: every line is checked again (cached lines without marks cost
    /// nothing; the checker skips its ignore set).
    @objc private func vaultWordsChanged() {
        Self.checker.ignoredWords = Array(Self.vaultWords)
        spelling.invalidate()
        spelling.markAllDirty(length: engine.storage.length)
        scheduleSpelling(after: 0.3)
    }

    /// Paragraphs whose language just became known are checked again, in it.
    @objc private func paragraphLanguagesDetected(_ note: Notification) {
        guard let texts = note.userInfo?["texts"] as? [String] else { return }
        let lines = lineIndices(withText: Set(texts))
        guard !lines.isEmpty else { return }
        for text in texts { spelling.invalidate(text) }
        spelling.markAllDirty(length: engine.storage.length)
        scheduleSpelling(after: 0.05)
    }

    private func refreshSpelling(_ word: String) {
        spelling.invalidate(word)
        let doc = engine.document
        guard !doc.lines.isEmpty else { return }
        let text = engine.storage.string as NSString
        let affected = doc.lines.indices.filter { text.substring(with: NSRange(location: doc.lines[$0].start, length: doc.lines[$0].length)).contains(word) }
        engine.restyleLines(affected)
    }

    final class SpellingMenuDelegate: NSObject, UIEditMenuInteractionDelegate {
        weak var owner: BitTextView?
        var targetRect: CGRect = .zero
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            UIMenu(children: owner?.spellingMenuElements() ?? [])
        }
        func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
            targetRect
        }
    }

    // MARK: - Commands

    /// Return: accept a completion, or continue a list.
    func shouldChange(in range: NSRange, replacement: String) -> Bool {
        guard !isApplying, markedTextRange == nil, replacement == "\n" else { return true }
        if completionActive, let delegate = completionDelegate, delegate.textView(self, completionCommand: .accept) {
            return false
        }
        let sel = range.location..<(range.location + range.length)
        return !runCommand { text, document, _ in EditCommands.newline(text: text, document: document, selection: sel) }
    }

    override public func deleteBackward() {
        if !handleDeleteBackward() { super.deleteBackward() }
    }

    public func indent(outdent: Bool) {
        if !indentLines(outdent: outdent), !outdent { insertText("\t") }
    }

    /// The keyboard follows what the caret is in (`TypingRules.context`): autocorrection,
    /// prediction and capitalisation stay out of code and LaTeX, text replacements out of code,
    /// math and addresses, and code gets an English keyboard. The keyboard reads these when it
    /// loads them, so crossing an edge reloads them; never while text is being composed.
    func updateInputTraits() {
        guard markedTextRange == nil else { return }
        let sel = selectedRange
        let context = sel.length == 0 && !engine.document.lines.isEmpty
            ? TypingRules.context(text: engine.storage.string as NSString, document: engine.document, at: sel.location) : .prose
        let code = context == .code || context == .math
        var reload = false
        let correction: UITextAutocorrectionType = code ? .no : .default
        if autocorrectionType != correction {
            autocorrectionType = correction
            autocapitalizationType = code ? .none : .sentences
            reload = true
        }
        if setShortcutConversion(on: context == .prose) { reload = true }
        reload = updateCodeInputMode(code: context == .code && isFirstResponder) || reload
        guard reload, isFirstResponder else { return }
        reloadInputViews()
        restoringInputMode = nil
    }

    /// Text replacements (the person's shortcuts) on or off: the private `shortcutConversionType`
    /// trait (UITextShortcutConversionType: 0 default, 1 no). True when it changed.
    private func setShortcutConversion(on: Bool) -> Bool {
        // Message sends, not KVC: UITextView forwards these to its traits, which `responds(to:)`
        // sees and `value(forKey:)` does not (NSUnknownKeyException).
        let getter = NSSelectorFromString("shortcutConversionType")
        let setter = NSSelectorFromString("setShortcutConversionType:")
        guard responds(to: getter), responds(to: setter),
              let get = method(for: getter), let set = method(for: setter) else { return false }
        typealias Get = @convention(c) (AnyObject, Selector) -> Int
        typealias Set = @convention(c) (AnyObject, Selector, Int) -> Void
        let value = on ? 0 : 1
        guard unsafeBitCast(get, to: Get.self)(self, getter) != value else { return false }
        unsafeBitCast(set, to: Set.self)(self, setter, value)
        return true
    }

    /// Into code: the person's English keyboard, if they have one and aren't on it (a Korean–
    /// English bilingual keyboard stays). Out of code: the keyboard they had. True when the
    /// keyboard must reload.
    private func updateCodeInputMode(code: Bool) -> Bool {
        if code {
            guard codeInputMode == nil, let current = super.textInputMode,
                  current.primaryLanguage?.hasPrefix("en") != true, !Self.isKoreanEnglishBilingual(),
                  let english = UITextInputMode.activeInputModes.first(where: { $0.primaryLanguage?.hasPrefix("en") == true }) else { return false }
            savedInputMode = current
            codeInputMode = english
            return true
        }
        guard codeInputMode != nil else { return false }
        codeInputMode = nil
        restoringInputMode = savedInputMode
        savedInputMode = nil
        return true
    }

    /// Whether the keyboard up is the Korean–English bilingual one (UIKit's private
    /// `UIKeyboardCurrentInputModeIsKoreanEnglishBilingual`, when it exists).
    private static func isKoreanEnglishBilingual() -> Bool {
        typealias Check = @convention(c) () -> Bool
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "UIKeyboardCurrentInputModeIsKoreanEnglishBilingual") else { return false }
        return unsafeBitCast(symbol, to: Check.self)()
    }

    /// ⌘B (also Edit menu ▸ Bold): markdown, not rich text.
    override public func toggleBoldface(_ sender: Any?) { named("Bold") { wrapSelection("**") } }

    override public func toggleItalics(_ sender: Any?) { named("Italic") { wrapSelection("*") } }

    override public func toggleUnderline(_ sender: Any?) {}

    /// ⌘K and the bar's `[[` button.
    @objc public func insertPageLink() { named("Link") { startPageLink() } }

    /// The bar's task button and ⇧⌘L.
    @objc public func formatTask() { named("Task") { toggleTaskLine() } }

    /// The keyboard bar's `#` (none → H2 → H3 → none).
    @objc public func formatHeading() {
        named("Heading") { runCommand { EditCommands.cycleHeading(text: $0, document: $1, selection: $2) } }
    }

    /// Code (the edit menu's Format ▸ Code).
    @objc public func formatCode() { named("Code") { wrapSelection("`") } }

    /// Tasks ▸ New Task: the caret at the end on a new `- [ ] ` line (one
    /// undo step, "Undo New Task"); a blank last line takes it in place.
    public func startTaskAtEnd() {
        focusText()
        named("New Task") { apply(EditCommands.taskAtEnd(text: engine.storage.string as NSString)) }
    }

    /// Runs an edit and names its undo step ("Undo Bold"), as the Mac's Edit menu does.
    public func named(_ actionName: String, _ edit: () -> Void) {
        edit()
        undoManager?.setActionName(actionName)
    }

    // MARK: - Undo shows what it changed


    /// After Undo or Redo in this text (shake, three fingers, ⌘Z), the
    /// changed place scrolls into view (the HIG's "show what changed"):
    /// UIKit restores the selection but not always the scroll position.
    override public func didMoveToWindow() {
        super.didMoveToWindow()
        undoObservers.forEach { NotificationCenter.default.removeObserver($0) }
        undoObservers = []
        guard window != nil else { return }
        // Back in a window (a pushed page popped): what UIKit kept of the fragments' drawings
        // may be stale or purged, and nothing else asks for them again (C-18).
        redrawOnScreenFragments()
        installTouchInteractions()
        for name in [NSNotification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            undoObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let manager = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let own = self.undoManager, manager == ObjectIdentifier(own), self.isFirstResponder else { return }
                    DispatchQueue.main.async { self.scrollRangeToVisible(self.selectedRange) }
                }
            })
        }
    }

    /// Format shortcuts, the same keys as the Mac's Format menu; their titles
    /// show in the hold-⌘ panel (iPad) and in a menu bar later.
    override public var keyCommands: [UIKeyCommand]? {
        var commands = [
            UIKeyCommand(title: "Bold", action: #selector(toggleBoldface(_:)), input: "b", modifierFlags: .command),
            UIKeyCommand(title: "Italic", action: #selector(toggleItalics(_:)), input: "i", modifierFlags: .command),
            UIKeyCommand(title: "Link to Page", action: #selector(insertPageLink), input: "k", modifierFlags: .command),
            UIKeyCommand(title: "Task", action: #selector(formatTask), input: "l", modifierFlags: [.command, .shift]),
        ]
        // Structure: the Mac's keys (Edit ▸ Selection, Move Line, View ▸ Fold).
        let structure: [(String, Selector, String, UIKeyModifierFlags)] = [
            ("Expand Selection", #selector(keyExpandSelection), UIKeyCommand.inputRightArrow, [.control, .shift]),
            ("Shrink Selection", #selector(keyShrinkSelection), UIKeyCommand.inputLeftArrow, [.control, .shift]),
            ("Select Line", #selector(keySelectLine), "l", .command),
            ("Move Line Up", #selector(keyMoveLineUp), UIKeyCommand.inputUpArrow, [.command, .alternate]),
            ("Move Line Down", #selector(keyMoveLineDown), UIKeyCommand.inputDownArrow, [.command, .alternate]),
            ("Fold Section", #selector(keyFold), UIKeyCommand.inputLeftArrow, [.command, .alternate]),
            ("Unfold Section", #selector(keyUnfold), UIKeyCommand.inputRightArrow, [.command, .alternate]),
            ("Fold All", #selector(keyFoldAll), UIKeyCommand.inputLeftArrow, [.command, .alternate, .shift]),
            ("Unfold All", #selector(keyUnfoldAll), UIKeyCommand.inputRightArrow, [.command, .alternate, .shift]),
        ]
        for (title, action, input, flags) in structure {
            let c = UIKeyCommand(title: title, action: action, input: input, modifierFlags: flags)
            c.wantsPriorityOverSystemBehavior = true
            commands.append(c)
        }
        for c in commands { c.discoverabilityTitle = c.title }
        // ⌘←: Smart Home (after a line's `- [ ] ` or indent first, then its start).
        if markedTextRange == nil {
            let home = UIKeyCommand(input: UIKeyCommand.inputLeftArrow, modifierFlags: .command, action: #selector(keySmartHome))
            home.wantsPriorityOverSystemBehavior = true
            commands.append(home)
        }
        let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(keyTab))
        tab.wantsPriorityOverSystemBehavior = true
        let backtab = UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(keyBacktab))
        backtab.wantsPriorityOverSystemBehavior = true
        commands += [tab, backtab]
        if completionActive {
            for (input, action) in [(UIKeyCommand.inputUpArrow, #selector(keyUp)), (UIKeyCommand.inputDownArrow, #selector(keyDown)),
                                    (UIKeyCommand.inputEscape, #selector(keyEscape))] {
                let c = UIKeyCommand(input: input, modifierFlags: [], action: action)
                c.wantsPriorityOverSystemBehavior = true
                commands.append(c)
            }
        }
        // Forward delete (Fn-Delete on a hardware keyboard) on a selected component or right
        // before one: the component's rule, not UIKit's delete.
        if selectedUnit != nil || isBeforeUnit {
            let c = UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(keyForwardDeleteAtUnit))
            c.wantsPriorityOverSystemBehavior = true
            commands.append(c)
        }
        if engine.sourceOpen, !completionActive {
            let c = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(keyCloseSource))
            c.wantsPriorityOverSystemBehavior = true
            commands.append(c)
        }
        return commands
    }

    @objc private func keyTab() {
        if completionActive, completionDelegate?.textView(self, completionCommand: .accept) == true { return }
        if acceptMathGhost() { return }
        indent(outdent: false)
    }
    @objc private func keyBacktab() { indent(outdent: true) }
    @objc private func keyUp() { _ = completionDelegate?.textView(self, completionCommand: .up) }
    @objc private func keyDown() { _ = completionDelegate?.textView(self, completionCommand: .down) }
    @objc private func keyEscape() { _ = completionDelegate?.textView(self, completionCommand: .cancel) }
    @objc private func keyForwardDeleteAtUnit() { _ = handleDeleteForward() }
    @objc private func keyCloseSource() { _ = closeOpenSource() }
    @objc private func keyExpandSelection() { expandSelection() }
    @objc private func keyShrinkSelection() { shrinkSelection() }
    @objc private func keySelectLine() { selectLine() }
    @objc private func keyMoveLineUp() { moveLines(up: true) }
    @objc private func keyMoveLineDown() { moveLines(up: false) }
    @objc private func keyFold() { fold(true, all: false) }
    @objc private func keyUnfold() { fold(false, all: false) }
    @objc private func keyFoldAll() { fold(true, all: true) }
    @objc private func keyUnfoldAll() { fold(false, all: true) }

    /// ⌘← on a hardware keyboard: to the start of the line as shown, except on a line's first
    /// row, where the first press stops after its marker or indent and the second goes on.
    @objc private func keySmartHome() {
        guard markedTextRange == nil, let pos = position(from: beginningOfDocument, offset: selectedRange.location) else { return }
        let caret = caretRect(for: pos)
        var rowStart = selectedRange.location
        if let p = closestPosition(to: CGPoint(x: textOrigin.x - 1, y: caret.midY)) { rowStart = offset(from: beginningOfDocument, to: p) }
        let target = selectedRange.length == 0 ? smartHomeTarget(from: selectedRange.location, platformTarget: rowStart) ?? rowStart : rowStart
        selectedRange = NSRange(location: target, length: 0)
        resetCaretBlink()
    }

    /// The caret is at the end of the line before a component.
    private var isBeforeUnit: Bool {
        let sel = selectedRange
        guard sel.length == 0, markedTextRange == nil else { return false }
        let text = textStorage.string as NSString
        let rules = engine.selectionRules
        if EditCommands.inlineDelete(text: text, rules: rules, selection: sel.location..<sel.location, forward: true) != nil { return true }
        let atLineEnd = sel.location == text.length || text.character(at: sel.location) == 10
        return atLineEnd && (rules.leafAfter(lineEndAt: sel.location) != nil || rules.codeEdge(at: sel.location, forward: true) != nil
                             || EditCommands.deleteForward(text: text, document: engine.document, selection: sel.location..<sel.location) != nil)
    }

    /// Return on a selected table: its editor. False for a component with nothing to focus.
    func focusUnitView(_ leaf: SelectionRules.Leaf) -> Bool {
        guard leaf.kind == .table, let n = engine.tables.firstIndex(where: { $0.range == leaf.range }), n < tableGrids.count,
              let edit = tableGrids[n].onEdit else { return false }
        edit()
        return true
    }

    override public func paste(_ sender: Any?) {
        // `.md` files: through the paste delegate, which makes them pages.
        if callbacks.importMarkdownFiles != nil, UIPasteboard.general.itemProviders.contains(where: PasteHandler.isMarkdownFile) {
            return super.paste(sender)
        }
        if insertPastedAttachments() { return }
        // Paste is the person's own action, so reading the pasteboard here shows no paste alert;
        // nothing reads it before that to decide.
        guard let s = UIPasteboard.general.string else { return super.paste(sender) }
        isPasting = true
        defer { isPasting = false }
        if let (plain, link) = linkPaste(s) {
            pasteAsLink(plain, link) { insertText($0) }
            return
        }
        insertText(pastedText(s))
    }
}
#endif
