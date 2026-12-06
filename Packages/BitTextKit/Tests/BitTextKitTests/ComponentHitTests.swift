#if os(macOS)
import AppKit
import Testing
@_spi(Checks) @testable import BitTextKit
import BitKit

/// Mac components answer the first click where they are drawn: hit tests, tracking areas and
/// recognizer decisions, checked headless (no pointer).
@MainActor
@Suite struct ComponentHitTests {
    /// A table wide enough to fill the column, then a line of text.
    static let wideTable = "# T\n| " + (1...9).map { "Column \($0)" }.joined(separator: " | ") + " |\n|"
        + String(repeating: " --- |", count: 9) + "\n| " + (1...9).map { "v\($0)" }.joined(separator: " | ") + " |\nafter\n"

    /// The overlays' full pass runs from `DispatchQueue.main.async`, which never drains while a
    /// test runs on the main queue: run it by hand, after the turn that laid the lines out.
    func table(_ e: AppLikeEditor) throws -> BitTableView {
        e.turn()
        e.text.layoutOverlays()
        e.turn()
        let t = try #require(e.text.tableViews.first)
        t.layoutSubtreeIfNeeded()
        return t
    }

    /// B-09: the hover area holds the table and both + buttons (the Add Column button sits past
    /// a table that fills the column, the New Row one under it), so the buttons stay up on the
    /// way to them, and a click on one reaches it.
    @Test func tableAddButtonsAreReachable() throws {
        let e = AppLikeEditor()
        e.text.load(Self.wideTable)
        let t = try table(e)
        let area = try #require(t.hoverArea)
        #expect(!area.options.contains(.inVisibleRect))
        #expect(e.text.trackingAreas.contains(area))
        #expect(area.rect.contains(t.frame))
        for b in [t.addRow, t.addColumn] {
            let f = t.convert(b.frame, to: e.text)
            #expect(area.rect.contains(f), "\(b.toolTip ?? "") outside the hover area")
            #expect(e.text.bounds.contains(f), "\(b.toolTip ?? "") outside the text view")
        }
        #expect(!t.frame.contains(t.convert(t.addColumn.frame, to: e.text)))
        t.setHover(true)
        for b in [t.addRow, t.addColumn] {
            let p = e.text.convert(NSPoint(x: b.frame.midX, y: b.frame.midY), from: t)
            #expect(e.text.hitTest(e.text.convert(p, to: e.text.superview)) === b)
        }
    }

    /// B-10: one gesture per meaning on a column header. A double-click renames; a single click
    /// (the rename's first) never sorts: no column carries a sort prototype, so the header view
    /// has nothing to sort by, and a sorted table still shows its chevron from the `{: }` line.
    @Test func headerClickNeverSorts() throws {
        let e = AppLikeEditor()
        e.text.load("# T\n| a | b |\n| --- | --- |\n| 2 | x |\n| 1 | y |\n{: sort=1}\nafter\n")
        let t = try table(e)
        #expect(t.tableView.doubleAction != nil)
        #expect(t.tableView.tableColumns.allSatisfy { $0.sortDescriptorPrototype == nil })
        #expect(t.tableView.sortDescriptors.isEmpty)
        #expect((t.tableView.headerView as? QuietHeaderView)?.sort?.column == 0)
    }

    /// A press at `p` (in `root`) the way AppKit delivers it: to the view `hitTest` finds, which
    /// must be `root` itself (a click outside its control). Returns whether it was.
    func press(_ root: NSView, at p: NSPoint) -> Bool {
        guard let window = root.window, let superview = root.superview, root.hitTest(root.convert(p, to: superview)) === root else { return false }
        root.mouseDown(with: mouseDown(root, at: p, window: window))
        return true
    }

    /// The text field the window is editing in, if any.
    func editingField(_ window: NSWindow) -> NSTextField? { (window.firstResponder as? NSTextView)?.delegate as? NSTextField }

    /// B-12: a click anywhere in a drawn cell edits it, not only on its inset text: a pipe
    /// table's cell, and a property value (collection tables and the properties grid).
    @Test func tableCellClickAnywhereEdits() throws {
        let e = AppLikeEditor()
        e.text.load("# T\n| name | note |\n| --- | --- |\n| a | b |\nafter\n")
        let t = try table(e)
        let cell = try #require(t.tableView.view(atColumn: 1, row: 0, makeIfNecessary: true) as? NSTableCellView)
        let field = try #require(cell.textField)
        cell.layoutSubtreeIfNeeded()
        #expect(!field.frame.contains(NSPoint(x: 2, y: 2)))                  // the corner is outside the field
        #expect(press(cell, at: NSPoint(x: 2, y: 2)))
        #expect(editingField(e.window) === field)
        e.window.makeFirstResponder(nil)
    }

    @Test func valueCellClickAnywhereEdits() throws {
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 300, height: 100), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let value = ValueCell(frame: CGRect(x: 0, y: 0, width: 240, height: 30))
        window.contentView?.addSubview(value)
        value.configure(def: PropDef(key: "k", name: "Note", type: .text), value: nil, row: "r", theme: .mac, padding: 8,
                        collection: nil, onLoosePage: false)
        value.layoutSubtreeIfNeeded()
        let valueField = try #require(value.subviews.compactMap { $0 as? NSTextField }.first)
        for p in [NSPoint(x: 2, y: 2), NSPoint(x: 238, y: 28)] {
            window.makeFirstResponder(nil)
            #expect(!valueField.frame.contains(p))
            #expect(press(value, at: p))
            #expect(editingField(window) === valueField, "a click at \(p) didn't edit the value")
        }
        window.makeFirstResponder(nil)
    }

    func mouseUp(_ view: NSView, at p: NSPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseUp, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
    }

    /// B-20: a page pill and a calendar chip open on the mouse-up inside them, like a button;
    /// a press dragged off and let go elsewhere opens nothing.
    @Test func pillAndChipOpenOnMouseUpInside() throws {
        let window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 800, height: 900), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        var opened: [String] = []

        let pills = PillsView(frame: CGRect(x: 0, y: 0, width: 300, height: 24))
        window.contentView?.addSubview(pills)
        pills.set([.page(id: "p1", title: "Plan", symbol: "doc.text", tint: nil)], font: .systemFont(ofSize: 13), family: .sfPro)
        pills.onOpen = { opened.append($0) }
        let on = try #require(stride(from: 1.0, to: 300, by: 1).map { NSPoint(x: $0, y: 12) }.first { pills.cursor(at: $0) == .pointingHand })
        let off = NSPoint(x: 299, y: 12)
        #expect(pills.cursor(at: off) != .pointingHand)
        pills.mouseDown(with: mouseDown(pills, at: on, window: window))
        #expect(opened.isEmpty)                                            // not on the press
        pills.mouseUp(with: mouseUp(pills, at: on, window: window))
        #expect(opened == ["p1"])
        pills.mouseDown(with: mouseDown(pills, at: on, window: window))
        pills.mouseUp(with: mouseUp(pills, at: off, window: window))
        #expect(opened == ["p1"])                                          // dragged off: cancelled

        opened = []
        let calendar = CalendarGridView(frame: CGRect(x: 0, y: 30, width: 700, height: CalendarGridView.height(compact: false)))
        window.contentView?.addSubview(calendar)
        let iso = calendar.days[10].iso
        calendar.byDay = [iso: [CollectionRow(id: "c1", title: "Chip")]]
        calendar.onOpen = { opened.append($0) }
        let chip = calendar.chipRect(calendar.cellRect(10), 0)
        let center = NSPoint(x: chip.midX, y: chip.midY)
        #expect(calendar.hit(at: center) == .chip("c1"))
        calendar.mouseDown(with: mouseDown(calendar, at: center, window: window))
        #expect(opened.isEmpty)
        calendar.mouseUp(with: mouseUp(calendar, at: center, window: window))
        #expect(opened == ["c1"])
        let elsewhere = NSPoint(x: calendar.cellRect(20).midX, y: calendar.cellRect(20).midY)
        calendar.mouseDown(with: mouseDown(calendar, at: center, window: window))
        calendar.mouseUp(with: mouseUp(calendar, at: elsewhere, window: window))
        #expect(opened == ["c1"])
    }

    /// B-23: an image copied with its address (a browser's Copy Image: the image first, the URL
    /// as text after) pastes as the image; text whose item also has a picture stays text.
    @Test func pastePrefersAnImageThatComesFirst() throws {
        let e = HeadlessEditor("# T\n")
        var stored: [String] = []
        e.text.callbacks.storeAttachment = { _, mime, _ in stored.append(mime); return nil }
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(rep.representation(using: .png, properties: [:]))
        func pasteboard(_ write: (NSPasteboardItem) -> Void) -> NSPasteboard {
            let pb = NSPasteboard(name: .init("bit-test-\(UUID().uuidString)"))
            pb.clearContents()
            let item = NSPasteboardItem()
            write(item)
            pb.writeObjects([item])
            return pb
        }
        let image = pasteboard { $0.setData(png, forType: .png); $0.setString("https://example.com/a.png", forType: .string) }
        #expect(e.text.insertAttachments(from: image))
        let text = pasteboard { $0.setString("words", forType: .string); $0.setData(png, forType: .png) }
        #expect(!e.text.insertAttachments(from: text))
        image.releaseGlobally()
        text.releaseGlobally()
    }

    /// B-22: an image dragged out of the page carries its file: its data, its type and its name
    /// (the app gives the file; without it there is nothing to carry out). On the Mac a move
    /// becomes that drag once it passes the page's visible edge.
    @Test func imageDragOutCarriesTheFile() throws {
        let oldFile = Attachments.file
        defer { Attachments.file = oldFile }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-drag-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Harbour.png")
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try #require(rep.representation(using: .png, properties: [:])).write(to: url)
        Attachments.file = nil
        #expect(Attachments.itemProvider("blob:abc") == nil)
        Attachments.file = { src in src == "blob:abc" ? url : nil }
        let provider = try #require(Attachments.itemProvider("blob:abc"))
        #expect(provider.registeredContentTypes.contains { $0.conforms(to: .png) })
        #expect(provider.suggestedName?.hasPrefix("Harbour") == true)

        let e = HeadlessEditor("# T\n")
        let inside = NSPoint(x: e.text.visibleRect.midX, y: e.text.visibleRect.midY)
        #expect(!e.text.imageDragLeavesPage(at: inside))
        #expect(e.text.imageDragLeavesPage(at: NSPoint(x: e.text.visibleRect.maxX + 5, y: inside.y)))
    }

    func mouseDown(_ text: NSView, at p: NSPoint, window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: text.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    /// B-11: a press on a hovered image's resize handle is the handle's: neither the image's pan
    /// (which would move the image) nor its click (Quick Look) looks at it. The handle is 20 pt.
    @Test func imageResizeHandleOwnsItsPress() throws {
        let oldInfo = Attachments.info
        defer { Attachments.info = oldInfo }
        Attachments.info = { src in Attachments.Info(kind: .image, pixels: CGSize(width: 400, height: 300), name: src) }
        let e = HeadlessEditor("# T\n\n![a.png](blob:handletest)\n\nafter")
        e.text.textLayoutManager?.ensureLayout(for: e.text.textLayoutManager!.documentRange)
        e.layout()
        let hit = try #require(e.text.currentHit(line: 2))
        let handle = e.text.makeImageHandle()
        handle.hit = hit
        handle.place()
        handle.isHidden = false
        #expect(handle.frame.width >= 20 && handle.frame.height >= 20)
        #expect(hit.rect.contains(handle.frame))
        let recognizers = (e.text.gestureRecognizers).filter { $0.delegate === e.text }
        let pan = try #require(recognizers.first { $0 is NSPanGestureRecognizer })
        let click = try #require(recognizers.first { $0 is NSClickGestureRecognizer })
        let onHandle = NSPoint(x: handle.frame.midX, y: handle.frame.midY)
        let corner = NSPoint(x: handle.frame.minX + 1, y: handle.frame.minY + 1)
        let onImage = NSPoint(x: hit.rect.midX, y: hit.rect.midY)
        for p in [onHandle, corner] {
            #expect(!e.text.gestureRecognizer(pan, shouldAttemptToRecognizeWith: mouseDown(e.text, at: p, window: e.window)))
            #expect(!e.text.gestureRecognizer(click, shouldAttemptToRecognizeWith: mouseDown(e.text, at: p, window: e.window)))
        }
        #expect(e.text.gestureRecognizer(pan, shouldAttemptToRecognizeWith: mouseDown(e.text, at: onImage, window: e.window)))
        #expect(e.text.gestureRecognizer(click, shouldAttemptToRecognizeWith: mouseDown(e.text, at: onImage, window: e.window)))
        // The handle is what a click there reaches.
        #expect(e.text.hitTest(e.text.convert(onHandle, to: e.text.superview)) === handle)
    }
}
#endif
