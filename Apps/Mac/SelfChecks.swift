import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// Self-checks for what is laid over the text (PLAN §20.6), run behind
/// `-BitShow cursors` and `-BitShow hits`. The mouse can't be moved in a check
/// (no HID events), so `cursors` runs the same resolution the trackers use at
/// points over each part, and `hits` sends in-process clicks (`NSWindow.sendEvent`,
/// never posted to the system) and records what they open.
enum OverlayChecks {

    static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var out: [T] = []
        if let v = view as? T { out.append(v) }
        for s in view.subviews where !s.isHidden { out += all(type, in: s) }
        return out
    }

    /// One line per probe: `<part>: <cursor> (<view under the mouse>)`.
    static func cursorReport(in window: NSWindow) -> [String] {
        guard let root = window.contentView else { return [] }
        var out: [String] = []
        func probe(_ name: String, _ view: NSView, _ p: NSPoint) {
            let wp = view.convert(p, to: nil)
            guard let hit = OverlayCursor.hitView(in: window, at: wp) else { out.append("\(name): no view"); return }
            let c = hit is BitTextView ? NSCursor.iBeam : OverlayCursor.cursor(for: hit, windowPoint: wp)
            out.append("\(name): \(cursorName(c)) (\(type(of: hit)))")
        }
        for (n, pane) in all(MacCollectionPane.self, in: root).enumerated() {
            pane.probeCursors { probe("pane\(n)\(pane.fixedViewId == nil ? "" : "[embed]").\($0)", $1, $2) }
        }
        for props in all(MacPropertiesView.self, in: root) { props.probeCursors { probe("properties.\($0)", $1, $2) } }
        for (n, t) in all(NSView.self, in: root).compactMap({ $0 as? any CheckableTable }).enumerated() {
            probe("table\(n).cell", t.tableView, NSPoint(x: 30, y: t.tableView.rect(ofRow: 0).midY))
            probe("table\(n).header", t, NSPoint(x: 30, y: 6))
        }
        for tv in all(BitTextView.self, in: root) {
            probe("text", tv, NSPoint(x: tv.textContainerOrigin.x + 40, y: tv.textContainerOrigin.y + 10))
        }
        return out
    }

    private static func cursorName(_ c: NSCursor) -> String {
        switch c {
        case .arrow: "arrow"
        case .iBeam: "iBeam"
        case .pointingHand: "pointingHand"
        default: "other"
        }
    }

    /// One line per probe: `<part> → <what the click did>`.
    static func hitReport(in window: NSWindow) async -> [String] {
        guard let root = window.contentView else { return [] }
        var out: [String] = []
        for (n, pane) in all(MacCollectionPane.self, in: root).enumerated() {
            for probe in pane.hitProbes() {
                let hit = OverlayCursor.hitView(in: window, at: probe.view.convert(probe.point, to: nil))
                var did = await pane.recording { await click(probe.view, at: probe.point, count: probe.clicks, direct: false) }
                if did.isEmpty { did = await pane.recording { await click(probe.view, at: probe.point, count: probe.clicks, direct: true) } }
                out.append("pane\(n)\(pane.fixedViewId == nil ? "" : "[embed]").\(probe.name) → \(did.isEmpty ? "nothing" : did.joined(separator: ", ")) (hit \(hit.map { "\(type(of: $0))" } ?? "none"))")
            }
        }
        for props in all(MacPropertiesView.self, in: root) {
            props.probeCursors { name, view, p in
                let hit = OverlayCursor.hitView(in: window, at: view.convert(p, to: nil))
                out.append("properties.\(name) hits \(hit.map { "\(type(of: $0))" } ?? "none")")
            }
        }
        return out
    }

    /// An in-process click (down then up) at a point in `view`.
    private static func click(_ view: NSView, at p: NSPoint, count: Int, direct: Bool) async {
        guard let window = view.window else { return }
        let wp = view.convert(p, to: nil)
        for n in 1...max(1, count) {
            func event(_ type: NSEvent.EventType) -> NSEvent? {
                NSEvent.mouseEvent(with: type, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: 1)
            }
            guard let down = event(.leftMouseDown), let up = event(.leftMouseUp),
                  let hit = OverlayCursor.hitView(in: window, at: wp) else { return }
            // Controls track the mouse until the up arrives: queue it first. The
            // down goes to the view under the point, as NSWindow would send it
            // in a key window (a check runs in the background, where the first
            // click would only bring the window forward).
            NSApp.postEvent(up, atStart: false)
            if direct { hit.mouseDown(with: down) } else { window.sendEvent(down) }
            if let pending = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) {
                if direct { hit.mouseUp(with: pending) } else { window.sendEvent(pending) }
            }
        }
        try? await Task.sleep(for: .milliseconds(80))
    }
}

/// `-BitShow tabletest`: drives a table view through its real editing paths
/// (cell edit + Tab, undo, sort, insert row, Tab past the end) and logs the
/// table's markdown after each step. No mouse or keys needed.
enum TableSelfTest {
    static func run(in text: BitTextView, log: @escaping (String) -> Void) async {
        let window = text.window
        func tableText() -> String {
            text.engine.tables.first.map { (text.string as NSString).substring(with: NSRange(location: $0.range.lowerBound, length: $0.range.count)) } ?? "(no table)"
        }
        func editing(_ view: any CheckableTable) -> String {
            view.editingPosition.map { "row \($0.row) col \($0.column)" } ?? "nothing"
        }
        func pause() async { try? await Task.sleep(for: .milliseconds(250)) }
        await pause()
        guard let view = text.checkableTables.first else { return log("tabletest: no table view") }
        let tv = view.tableView
        log("tabletest start rows=\(tv.numberOfRows) cols=\(tv.numberOfColumns)")

        // 1. Edit row 0, column 2 ("Pages") and Tab to the next cell.
        tv.editColumn(2, row: 0, with: nil, select: true)
        await pause()
        guard let editor = window?.firstResponder as? NSTextView else { return log("tabletest: no field editor (first responder \(String(describing: window?.firstResponder)))") }
        editor.insertText("300", replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await pause()
        log("tabletest after edit+tab, editing \(editing(view)):\n\(tableText())")
        (window?.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        await pause()

        // 2. Undo restores the text.
        text.undoManager?.undo()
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
        log("tabletest after tab past the end rows=\(tv.numberOfRows), editing \(editing(view)):\n\(tableText())")
        window?.makeFirstResponder(text)
        log("tabletest view frame \(view.frame) text height \(text.frame.height)")
        // 6. Keyboard from a cell: ⌘↩ adds a row below, ⌥⌘→ a column to the right.
        let rowsBefore = tv.numberOfRows, colsBefore = tv.numberOfColumns
        tv.editColumn(0, row: 0, with: nil, select: true)
        await pause()
        func key(_ chars: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        _ = view.performKeyEquivalent(with: key("\r", 36, .command))
        await pause()
        log("tabletest ⌘↩: rows \(rowsBefore) → \(tv.numberOfRows), editing \(editing(view))")
        _ = view.performKeyEquivalent(with: key(String(Character(UnicodeScalar(NSRightArrowFunctionKey)!)), 124, [.command, .option, .function]))
        await pause()
        log("tabletest ⌥⌘→: columns \(colsBefore) → \(tv.numberOfColumns)")
        window?.makeFirstResponder(text)

        // 7. The caret never stops inside the table: arrowing into it lands past it.
        if let t = text.engine.tables.first {
            text.setSelectedRange(NSRange(location: t.range.lowerBound - 1, length: 0))
            text.setSelectedRange(NSRange(location: t.range.lowerBound + 4, length: 0))
            await pause()
            log("tabletest caret into the table → \(text.selectedRange().location) (table \(t.range)), \(text.checkableTables.count) table views")
        }
    }
}
