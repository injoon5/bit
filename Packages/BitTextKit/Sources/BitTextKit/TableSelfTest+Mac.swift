#if os(macOS)
import AppKit
import BitKit

extension BitTextView {
    /// `-BitShow tabletest`: drives a table view through its real editing
    /// paths (cell edit + Tab, undo, sort, insert row, Tab past the end) and
    /// logs the table's markdown after each step. No mouse or keys needed.
    public func runTableSelfTest(log: @escaping (String) -> Void) async {
        func tableText() -> String {
            engine.tables.first.map { (string as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) } ?? "(no table)"
        }
        func pause() async { try? await Task.sleep(for: .milliseconds(250)) }
        await pause()
        guard let view = tableViews.first else { return log("tabletest: no table view") }
        let tv = view.tableView
        log("tabletest start rows=\(tv.numberOfRows) cols=\(tv.numberOfColumns)")

        // 1. Edit row 0, column 2 ("Pages") and Tab to the next cell.
        tv.editColumn(2, row: 0, with: nil, select: true)
        await pause()
        guard let editor = window?.firstResponder as? NSTextView else { return log("tabletest: no field editor (first responder \(String(describing: window?.firstResponder)))") }
        editor.insertText("300", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await pause()
        log("tabletest after edit+tab, editing \(view.editingCell.map { "row \($0.row) col \($0.column)" } ?? "nothing"):\n\(tableText())")
        (window?.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await pause()

        // 2. Undo restores the text.
        undoManager?.undo()
        await pause()
        log("tabletest after undo:\n\(tableText())")

        // 3. Sort by Pages, descending (display only + `sort=`).
        tv.sortDescriptors = [NSSortDescriptor(key: "2", ascending: false)]
        await pause()
        let firstCell = (tv.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? "?"
        log("tabletest after sort desc, first row shows \(firstCell):\n\(tableText())")

        // 4. Context menu ▸ Insert Row Below (no clicked row: at the end).
        if let menu = tv.menu {
            menu.delegate?.menuNeedsUpdate?(menu)
            if let item = menu.items.first(where: { $0.title == "Insert Row Below" }), let action = item.action {
                NSApp.sendAction(action, to: item.target, from: item)
            }
        }
        await pause()
        (window?.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        log("tabletest after insert row:\n\(tableText())")

        // 5. Tab past the last cell adds a row.
        let last = tv.numberOfRows - 1
        tv.editColumn(tv.numberOfColumns - 1, row: last, with: nil, select: true)
        await pause()
        (window?.firstResponder as? NSTextView)?.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        (window?.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await pause()
        log("tabletest after tab past the end rows=\(tv.numberOfRows), editing \(view.editingCell.map { "row \($0.row) col \($0.column)" } ?? "nothing"):\n\(tableText())")
        window?.makeFirstResponder(self)
        log("tabletest view frame \(view.frame) text height \(frame.height)")
        // 6. The caret in the table: the pipes show, the table view goes.
        if let t = engine.tables.first { setSelectedRange(NSRange(location: t.range.lowerBound + 4, length: 0)) }
        await pause()
        log("tabletest caret inside: \(tableViews.count) table views")
    }
}
#endif
