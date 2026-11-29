#if os(macOS)
import AppKit
import BitKit

// The probes and staging the Mac app's launch hooks use (`-BitShow cursors|hits|propreorder|addproperty|tabletest`).

extension MacCollectionPane {
    /// `-BitShow cursors`: probes over this pane's parts (`report(name, view, point in view)`).
    @_spi(Checks) public func probeCursors(_ report: (String, NSView, NSPoint) -> Void) {
        func mid(_ v: NSView) -> NSPoint { NSPoint(x: v.bounds.midX, y: v.bounds.midY) }
        report("bar", bar, NSPoint(x: bar.bounds.midX, y: 4))
        for (name, v) in [("title", titleLabel as NSView), ("switcher", switcher), ("sort", sortButton), ("filter", filterButton), ("new", newButton)]
            where !v.isHidden && v.window != nil { report(name, v, mid(v)) }
        if !tableScroll.isHidden, table.numberOfRows > 0 {
            let r0 = table.rect(ofRow: 0)
            report("table.rowTitle", table, NSPoint(x: 16, y: r0.midY))
            if table.numberOfColumns > 2 { report("table.value", table, NSPoint(x: table.rect(ofColumn: 2).minX + 12, y: r0.midY)) }
        }
        if !listScroll.isHidden, list.numberOfRows > 0 { let r = list.rect(ofRow: 0); report("list.row", list, NSPoint(x: r.maxX - 40, y: r.midY)) }
        if !galleryScroll.isHidden, let item = gallery.item(at: IndexPath(item: 0, section: 0)) { report("gallery.card", item.view, NSPoint(x: 8, y: 8)) }
        if !calendarGrid.isHidden { report("calendar", calendarGrid, NSPoint(x: calendarGrid.bounds.midX, y: calendarGrid.bounds.midY)) }
        if !more.isHidden { report("more", more, mid(more)) }
    }

    @_spi(Checks) public struct HitProbe {
        @_spi(Checks) public let name: String
        @_spi(Checks) public let view: NSView
        @_spi(Checks) public let point: NSPoint
        @_spi(Checks) public var clicks = 1
    }

    /// `-BitShow hits`: the places that should take a click, and where.
    @_spi(Checks) public func hitProbes() -> [HitProbe] {
        var out: [HitProbe] = []
        layoutSubtreeIfNeeded()
        if !titleLabel.isHidden {
            out.append(HitProbe(name: "title", view: titleLabel, point: NSPoint(x: titleLabel.bounds.maxX - 2, y: titleLabel.bounds.midY)))
        }
        if !tableScroll.isHidden, table.numberOfRows > 0 {
            let r = table.rect(ofRow: 0), c = table.rect(ofColumn: 0)
            out.append(HitProbe(name: "table.title(text)", view: table, point: NSPoint(x: c.minX + 30, y: r.midY)))
            out.append(HitProbe(name: "table.title(after text)", view: table, point: NSPoint(x: c.maxX - 6, y: r.midY)))
        }
        if !listScroll.isHidden, list.numberOfRows > 0 {
            let r = list.rect(ofRow: 0)
            out.append(HitProbe(name: "list.row(title)", view: list, point: NSPoint(x: r.minX + 60, y: r.midY - 6)))
            out.append(HitProbe(name: "list.row(right edge)", view: list, point: NSPoint(x: r.maxX - 4, y: r.midY)))
        }
        if !galleryScroll.isHidden, let item = gallery.item(at: IndexPath(item: 0, section: 0)) {
            let b = item.view.bounds
            out.append(HitProbe(name: "gallery.card(image)", view: item.view, point: NSPoint(x: b.midX, y: b.maxY - 30)))
            out.append(HitProbe(name: "gallery.card(empty corner)", view: item.view, point: NSPoint(x: b.maxX - 4, y: 4)))
        }
        if !calendarGrid.isHidden {
            let grid = calendarGrid
            if let day = grid.byDay.keys.sorted().first(where: { grid.grid.contains($0) }), let i = grid.index(of: day) {
                let chip = grid.chipRect(grid.cellRect(i), 0)
                out.append(HitProbe(name: "calendar.chip(\(day))", view: grid, point: NSPoint(x: chip.midX, y: chip.midY)))
            }
            if let empty = grid.days.firstIndex(where: { $0.inMonth && grid.byDay[$0.iso] == nil }) {
                let r = grid.cellRect(empty)
                out.append(HitProbe(name: "calendar.day(double-click \(grid.days[empty].iso))", view: grid,
                                    point: NSPoint(x: r.midX, y: r.maxY - 6), clicks: 2))
            }
        }
        if !more.isHidden { out.append(HitProbe(name: "more", view: more, point: NSPoint(x: more.bounds.maxX - 3, y: more.bounds.midY))) }
        return out
    }

    /// Runs `body` with opens and new rows recorded instead of done.
    @_spi(Checks) public func recording(_ body: () async -> Void) async -> [String] {
        var log: [String] = []
        let open = onOpen, new = calendarGrid.onNew
        onOpen = { log.append("open \($0 == self.collectionId ? "collection" : "row \($0.prefix(6))")") }
        calendarGrid.onNew = { log.append("new row dated \($0)") }
        await body()
        onOpen = open
        calendarGrid.onNew = new
        return log
    }
}

extension MacPropertiesView {
    /// Screenshots (`-BitShow propreorder|addproperty`): a row lifted mid-drag
    /// over the gap it would land in, or the Add Property sheet with `name` typed.
    @_spi(Checks) public func showForScreenshot(_ what: String, name: String = "Ta") {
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
        placeGhost(liftRow(0), at: Self.rowHeight * 1.55, from: 0)
    }

    static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let v = view as? T { return v }
        for s in view.subviews { if let f = find(type, in: s) { return f } }
        return nil
    }

    /// `-BitShow cursors`.
    @_spi(Checks) public func probeCursors(_ report: (String, NSView, NSPoint) -> Void) {
        if let label = labels.first { report("label", label, NSPoint(x: label.bounds.maxX - 6, y: label.bounds.midY)) }
        for (n, cell) in cells.enumerated() { report("value\(n)", cell, NSPoint(x: 20, y: cell.bounds.midY)) }
        report("gap", self, NSPoint(x: Self.labelWidth - 7, y: Self.rowHeight / 2))
    }
}


/// What the app's table self-test (`-BitShow tabletest`) and cursor check look at.
@_spi(Checks) public protocol CheckableTable: NSView {
    var tableView: NSTableView { get }
    var editingPosition: (row: Int, column: Int)? { get }
}

extension BitTableView: CheckableTable {
    var editingPosition: (row: Int, column: Int)? { editingCell.map { ($0.row, $0.column) } }
}

extension BitTextView {
    /// The table views laid over this text, in document order.
    @_spi(Checks) public var checkableTables: [any CheckableTable] { tableViews }
}
#endif
