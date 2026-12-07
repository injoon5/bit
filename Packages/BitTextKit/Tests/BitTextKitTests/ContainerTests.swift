#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Containers (SPEC S4): a table's cells take the arrow keys; a code block's fences are never
/// joined to text.
@MainActor
@Suite struct ContainerTests {
    static let table = "| a | b |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |"
    static let code = "```swift\nlet a = 1\nlet b = 2\n```"

    /// Lets the table start editing (it does so two turns later, after a commit settles).
    private func settle() async {
        for _ in 0..<4 { try? await Task.sleep(for: .milliseconds(20)) }
    }

    private func editing(_ e: HeadlessEditor) -> [Int]? {
        e.text.checkableTables.first?.editingPosition.map { [$0.row, $0.column] }
    }

    /// Down or Right from the line above goes into the first row, Up or Left from the line
    /// below into the last; the text is untouched.
    @Test func arrowIntoTableFocusesCell() async {
        let text = "# T\nabove line\n\(Self.table)\nbelow line"
        for (start, key, cell) in [("above line", #selector(NSResponder.moveDown(_:)), [0, 0]),
                                   ("below line", #selector(NSResponder.moveUp(_:)), [1, 0])] {
            let e = HeadlessEditor(text)
            e.focus()
            e.text.layoutOverlays()
            e.select(e.at(start))
            e.layout()
            e.press(key)
            await settle()
            #expect(editing(e) == cell, "\(start)")
            #expect(e.string == text)
        }
        let right = HeadlessEditor(text)
        right.focus()
        right.text.layoutOverlays()
        right.select(right.end("above line"))
        right.layout()
        right.press(#selector(NSResponder.moveRight(_:)))
        await settle()
        #expect(editing(right) == [0, 0])
        let left = HeadlessEditor(text)
        left.focus()
        left.text.layoutOverlays()
        left.select(left.at("below line"))
        left.layout()
        left.press(#selector(NSResponder.moveLeft(_:)))
        await settle()
        #expect(editing(left) == [1, 1])
    }

    /// Up from the first row and Down from the last leave the table for the line beyond it;
    /// Up and Down between rows stay in the column; Esc selects the table.
    @Test func upFromFirstRowLeavesTable() async throws {
        let text = "# T\nabove line\n\(Self.table)\nbelow line"
        let e = HeadlessEditor(text)
        e.focus()
        e.text.layoutOverlays()
        e.select(e.at("above line"))
        e.layout()
        e.press(#selector(NSResponder.moveDown(_:)))
        await settle()
        let view = try #require(e.text.tableViews.first)
        func key(_ s: Selector) async throws {
            let cell = try #require(view.editingCell)
            let editor = try #require(e.window.firstResponder as? NSTextView)
            #expect(view.control(cell.field, textView: editor, doCommandBy: s))
            await settle()
        }
        try await key(#selector(NSResponder.moveDown(_:)))
        #expect(editing(e) == [1, 0])
        try await key(#selector(NSResponder.moveUp(_:)))
        #expect(editing(e) == [0, 0])
        try await key(#selector(NSResponder.moveUp(_:)))
        #expect(e.window.firstResponder === e.text)
        #expect(e.selection.length == 0 && e.selection.location >= e.at("above line") && e.selection.location <= e.end("above line"))
        // Back in, down through both rows and out below.
        e.press(#selector(NSResponder.moveDown(_:)))
        await settle()
        try await key(#selector(NSResponder.moveDown(_:)))
        try await key(#selector(NSResponder.moveDown(_:)))
        #expect(e.window.firstResponder === e.text)
        #expect(e.selection.length == 0 && e.selection.location >= e.at("below line") && e.selection.location <= e.end("below line"))
        // Esc in a cell: the table is the selection; Down then leaves it, Return goes back in.
        e.press(#selector(NSResponder.moveUp(_:)))
        await settle()
        try await key(#selector(NSResponder.cancelOperation(_:)))
        #expect(e.window.firstResponder === e.text)
        #expect(e.selected == Self.table)
        e.press(#selector(NSResponder.insertNewline(_:)))
        await settle()
        #expect(editing(e) == [0, 0])
        #expect(e.string == text)
    }

    /// M-16: as in Numbers, Right at the end of a cell's text goes to the start of the next
    /// cell (wrapping to the next row) and Left at its start to the end of the cell before.
    /// Inside the text, with a selection, or past the first or last cell, the caret moves as usual.
    @Test func leftAndRightAtACellsEdgeMoveBetweenCells() async throws {
        let e = HeadlessEditor("# T\nabove line\n| a | b |\n| --- | --- |\n| 10 | 20 |\n| 30 | 40 |\nbelow line")
        e.focus()
        e.text.layoutOverlays()
        e.select(e.end("above line"))
        e.layout()
        e.press(#selector(NSResponder.moveDown(_:)))
        await settle()
        let view = try #require(e.text.tableViews.first)
        #expect(editing(e) == [0, 0])
        func editor() throws -> NSTextView { try #require(e.window.firstResponder as? NSTextView) }
        func key(_ s: Selector) async throws -> Bool {
            let cell = try #require(view.editingCell)
            let handled = view.control(cell.field, textView: try editor(), doCommandBy: s)
            await settle()
            return handled
        }
        func caret(_ at: Int) throws { try editor().setSelectedRange(NSRange(location: at, length: 0)) }
        let right = #selector(NSResponder.moveRight(_:)), left = #selector(NSResponder.moveLeft(_:))
        try caret(1)                                            // inside "10": the caret's own move
        #expect(try await key(right) == false)
        try editor().setSelectedRange(NSRange(location: 0, length: 2))
        #expect(try await key(right) == false)                  // a selection: collapses as usual
        try caret(2)
        #expect(try await key(right))
        #expect(editing(e) == [0, 1])
        #expect(try editor().selectedRange() == NSRange(location: 0, length: 0))
        try caret(2)
        #expect(try await key(right))                           // wraps to the next row
        #expect(editing(e) == [1, 0])
        #expect(try await key(left))                            // at the start: the cell before, at its end
        #expect(editing(e) == [0, 1])
        #expect(try editor().selectedRange() == NSRange(location: 2, length: 0))
        try caret(0)
        #expect(try await key(left))
        try caret(0)
        #expect(try await key(left) == false)                   // the first cell: stays
        #expect(editing(e) == [0, 0])
        for _ in 0..<3 { try caret((try editor().string as NSString).length); _ = try await key(right) }
        #expect(editing(e) == [1, 1])
        #expect(try await key(right) == false)                  // the last cell: stays, no new row
        #expect(editing(e) == [1, 1])
        #expect(view.table.rows.count == 2)
    }

    /// M-06: a right-click on a header, on a cell's text, or in a cell being edited gives the
    /// table's menu (with Sort), not the text's; an edited cell's starts with Cut, Copy, Paste.
    @Test func tableMenuOnHeaderAndCellText() async throws {
        let e = HeadlessEditor("# T\nabove line\n\(Self.table)\nbelow line")
        e.focus()
        e.text.layoutOverlays()
        e.layout()
        let view = try #require(e.text.tableViews.first)
        view.layoutSubtreeIfNeeded()
        func titles(_ menu: NSMenu?) -> [String] { (menu?.items ?? []).filter { !$0.isSeparatorItem }.map(\.title) }
        func rightClick(at p: NSPoint, in v: NSView) -> NSEvent? {
            NSEvent.mouseEvent(with: .rightMouseDown, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: e.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let header = try #require(view.tableView.headerView)
        let headerRect = header.headerRect(ofColumn: 1)
        let onHeader = try #require(rightClick(at: NSPoint(x: headerRect.midX, y: headerRect.midY), in: header))
        let headerMenu = titles(header.menu(for: onHeader))
        #expect(headerMenu.contains("Sort") && headerMenu.contains("Rename Column") && !headerMenu.contains("Delete Row"))
        let cell = try #require(view.tableView.view(atColumn: 0, row: 1, makeIfNecessary: false) as? NSTableCellView)
        let field = try #require(cell.textField)
        let onText = try #require(rightClick(at: NSPoint(x: field.bounds.midX, y: field.bounds.midY), in: field))
        let cellMenu = titles(field.menu(for: onText))
        #expect(cellMenu.contains("Sort") && cellMenu.contains("Delete Row") && !cellMenu.contains("Cut"))
        // Edit the cell: its field editor's menu is the table's, with Cut, Copy and Paste first.
        view.edit(row: 1, column: 0)
        await settle()
        let editor = try #require(e.window.firstResponder as? NSTextView)
        #expect(editor.delegate === field)
        let editingMenu = titles(editor.menu(for: try #require(rightClick(at: NSPoint(x: 2, y: 2), in: editor))))
        #expect(Array(editingMenu.prefix(3)) == ["Cut", "Copy", "Paste"])
        #expect(editingMenu.contains("Sort") && editingMenu.contains("Delete Row"))
        #expect(!editingMenu.contains { $0.localizedCaseInsensitiveContains("Writing Tools") })
    }

    /// P-06: Backspace at the start of the line after a code block moves the caret to the end
    /// of the code; Delete at the end of the code moves past the fence. Nothing is deleted.
    @Test func backspaceAfterCodeBlockKeepsFence() {
        let text = "# T\nabove\n\(Self.code)\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("after"))
        e.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.end("let b = 2"), length: 0))
        e.press(#selector(NSResponder.deleteForward(_:)))
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.at("after"), length: 0))
        // Delete at the end of the line above the block: into the code, the label untouched.
        e.select(e.end("above"))
        e.press(#selector(NSResponder.deleteForward(_:)))
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.at("let a"), length: 0))
        // Delete at the end of the label: the first code line.
        e.select(e.end("```swift"))
        e.press(#selector(NSResponder.deleteForward(_:)))
        #expect(e.string == text)
        #expect(e.selection == NSRange(location: e.at("let a"), length: 0))
        // ⌥⌫ after the block follows the same rule.
        e.select(e.at("after"))
        e.press(#selector(NSResponder.deleteWordBackward(_:)))
        #expect(e.string == text)
    }

    /// Backspace at the start of the first code line removes both fences as one undo step.
    @Test func backspaceAtCodeStartUnwraps() {
        let text = "# T\nabove\n\(Self.code)\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("let a"))
        e.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(e.string == "# T\nabove\nlet a = 1\nlet b = 2\nafter")
        #expect(e.selection == NSRange(location: e.at("let a"), length: 0))
        #expect(e.text.undoManager?.undoActionName == "Remove Code Block")
        e.text.undoManager?.undo()
        #expect(e.string == text)
        // A block still open (no closing fence yet): only the opening fence goes.
        let open = HeadlessEditor("# T\n```\ncode")
        open.select(open.at("code"))
        open.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(open.string == "# T\ncode")
    }

    /// A range that crosses a fence takes the whole block; arrows never stop on a fence.
    @Test func rangeAcrossFenceTakesBlock() {
        let text = "# T\nabove\n\(Self.code)\nafter"
        let e = HeadlessEditor(text)
        e.select(e.at("above", 2))
        e.press(#selector(NSResponder.moveDownAndModifySelection(_:)))
        #expect(e.selected == "ove\n\(Self.code)")
        e.select(e.at("after", 2))
        e.press(#selector(NSResponder.moveUpAndModifySelection(_:)))
        #expect(e.selected == "\(Self.code)\naf")
        // Down through the block: label, two code lines, then the line after. Never the closing fence.
        e.select(e.at("above"))
        var stops: [Int] = []
        for _ in 0..<4 {
            e.press(#selector(NSResponder.moveDown(_:)))
            stops.append(e.selection.location)
        }
        #expect(stops == [e.at("swift"), e.at("let a"), e.at("let b"), e.at("after")])
    }

    /// Typing a code block from scratch keeps the caret where the keys put it, closing fence included.
    @Test func typingACodeBlockStaysText() {
        let e = HeadlessEditor("# T\n")
        e.select(4)
        for c in "```\nlet a = 1\n```\nafter" { e.type(String(c)) }
        #expect(e.string == "# T\n```\nlet a = 1\n```\nafter")
        e.press(#selector(NSResponder.moveUp(_:)))
        #expect(e.selection.location <= e.end("let a = 1") && e.selection.location >= e.at("let a"))
    }
}
#endif
