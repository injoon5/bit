#if os(macOS)
import AppKit

/// Self-checks for what is laid over the text (PLAN §20.6), run behind
/// `-BitShow cursors` and `-BitShow hits`. The mouse can't be moved in a check
/// (no HID events), so `cursors` runs the same resolution the trackers use at
/// points over each part, and `hits` sends in-process clicks (`NSWindow.sendEvent`,
/// never posted to the system) and records what they open.
public enum OverlayChecks {

    @MainActor
    public static func all<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var out: [T] = []
        if let v = view as? T { out.append(v) }
        for s in view.subviews where !s.isHidden { out += all(type, in: s) }
        return out
    }

    /// One line per probe: `<part>: <cursor> (<view under the mouse>)`.
    @MainActor
    public static func cursorReport(in window: NSWindow) -> [String] {
        guard let root = window.contentView else { return [] }
        var out: [String] = []
        func probe(_ name: String, _ view: NSView, _ p: NSPoint) {
            let wp = view.convert(p, to: nil)
            guard let hit = OverlayCursor.hitView(in: window, at: wp) else { out.append("\(name): no view"); return }
            let c = hit is BitTextView ? NSCursor.iBeam : OverlayCursor.cursor(for: hit, windowPoint: wp)
            out.append("\(name): \(OverlayCursor.name(c)) (\(type(of: hit)))")
        }
        for (n, pane) in all(MacCollectionPane.self, in: root).enumerated() {
            pane.probeCursors { probe("pane\(n)\(pane.fixedViewId == nil ? "" : "[embed]").\($0)", $1, $2) }
        }
        for props in all(MacPropertiesView.self, in: root) { props.probeCursors { probe("properties.\($0)", $1, $2) } }
        for (n, t) in all(BitTableView.self, in: root).enumerated() {
            probe("table\(n).cell", t.tableView, NSPoint(x: 30, y: t.tableView.rect(ofRow: 0).midY))
            probe("table\(n).header", t, NSPoint(x: 30, y: 6))
        }
        for tv in all(BitTextView.self, in: root) {
            probe("text", tv, NSPoint(x: tv.textContainerOrigin.x + 40, y: tv.textContainerOrigin.y + 10))
        }
        return out
    }

    /// One line per probe: `<part> → <what the click did>`.
    @MainActor
    public static func hitReport(in window: NSWindow) async -> [String] {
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
    @MainActor
    static func click(_ view: NSView, at p: NSPoint, count: Int, direct: Bool) async {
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
#endif
