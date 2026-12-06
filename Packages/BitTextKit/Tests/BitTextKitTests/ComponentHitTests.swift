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
