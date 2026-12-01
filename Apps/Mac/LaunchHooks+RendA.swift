import AppKit
import BitKit

/// Checks for the rendering fixes (research/perf/rend-a) on a `-BitSeed` store.
extension LaunchHooks {
    /// `-BitShow sideways`: opens "Sideways" (a wide table and a gallery embed, made once),
    /// logs where the table and the embed are on screen, then for 40 s the page's y and
    /// every inner scroller's x whenever one moves (`BITCHECK sideways:`), and quits.
    /// tools/swipe.swift sends the trackpad swipes.
    /// `-BitShow sidebartree`: tree changes through the store (a rename, a new page, a reorder, a pin,
    /// moves out of, into and between open rows, a new page under a closed row, a trash),
    /// each followed by whether the sidebar's rows match its model under every open row,
    /// whether the rows it had open are still open and what is selected (`BITCHECK sidebartree:`).
    static func showRendA(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "sideways":
            Task { @MainActor in await sideways(in: wc) }
            return true
        case "sidebartree":
            Task { @MainActor in await sidebarTree(in: wc) }
            return true
        default:
            return false
        }
    }

    private static func sidebarTree(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK sidebartree: \(s)") }
        let store = App.store
        let sidebar = wc.sidebar
        guard let a = try? await store.createPage(title: "Tree A"),
              let a1 = try? await store.createPage(title: "A1", parentId: a.id),
              let a2 = try? await store.createPage(title: "A2", parentId: a.id),
              let b = try? await store.createPage(title: "Tree B"),
              (try? await store.createPage(title: "B1", parentId: b.id)) != nil,
              let c = try? await store.createPage(title: "Tree C"),
              let c1 = try? await store.createPage(title: "C1", parentId: c.id) else { return log("couldn't make pages") }
        try? await Task.sleep(for: .milliseconds(400))
        // A and C open (A by selecting A1), B closed.
        sidebar.reveal(.page(c.id))
        sidebar.outlineView.expandItem(sidebar.outlineView.item(atRow: sidebar.outlineView.selectedRow))
        sidebar.reveal(.page(a1.id))
        try? await Task.sleep(for: .milliseconds(300))
        func report(_ step: String) async {
            try? await Task.sleep(for: .milliseconds(400))
            let rows = sidebar.visibleRowTitles()
            let pages = rows.drop { !$0.hasSuffix("Pages") }.dropFirst().filter { !$0.contains("notes") }
            let selected = sidebar.outlineView.selectedRow
            let title = selected >= 0 ? rows[selected].trimmingCharacters(in: .whitespaces) : "none"
            log("\(step): rows match the model \(sidebar.outlineMismatch() ?? "yes"); selected \(title); rows \(pages.joined(separator: " | "))")
        }
        await report("start")
        _ = try? await store.updateBody(a1.id, body: "# A1 renamed\n")
        await report("rename A1")
        let a3 = try? await store.createPage(title: "A3", parentId: a.id)
        await report("new A3 under A")
        if let a3 { try? await store.move(a3.id, toParent: a.id, index: 0) }
        await report("A3 first in A")
        try? await store.move(a2.id, toParent: nil, index: 0)
        await report("A2 to the top level")
        try? await store.move(b.id, toParent: a.id, index: 1)
        await report("B (closed) into A")
        _ = try? await store.createPage(title: "B2", parentId: b.id)
        await report("new B2 under closed B")
        if let a3 { try? await store.trash(a3.id) }
        await report("A3 to the Trash")
        try? await store.move(a.id, toParent: c.id, index: 0)
        await report("A (open, its child selected) into C")
        // Pinned pages lead Pages and aren't repeated in the tree; unpinned, they're back in place.
        try? await store.setPinned(c1.id, true)
        await report("C1 pinned (first, gone from C)")
        try? await store.setPinned(c1.id, false)
        await report("C1 unpinned (back in C)")
        log("done")
        NSApp.terminate(nil)
    }

    private static func sideways(in wc: MainWindowController) async {
        func log(_ s: String) { benchLog("BITCHECK sideways: \(s)") }
        guard let id = await RendASamples.sidewaysPage() else { return log("no Bookshelf (-BitSeed)") }
        wc.open(id)
        try? await Task.sleep(for: .milliseconds(1500))
        NSApp.activate()
        // Above other apps' windows for the swipes (a background launch may not come forward).
        wc.window?.level = .floating
        wc.window?.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(500))
        let editor = wc.editor
        let page = editor.scrollView
        func scrollers(_ v: NSView) -> [NSScrollView] {
            v.subviews.flatMap { s -> [NSScrollView] in
                if let sc = s as? NSScrollView { return sc.isHidden || sc.frame.isEmpty ? [] : [sc] }
                return scrollers(s)
            }
        }
        let inner = scrollers(editor.textView)
        guard inner.count >= 2, let window = wc.window, let screen = NSScreen.screens.first else { return log("found \(inner.count) scrollers") }
        func center(_ v: NSView) -> CGPoint {
            let r = window.convertToScreen(v.convert(v.bounds, to: nil))
            return CGPoint(x: r.midX, y: screen.frame.maxY - r.midY)
        }
        for (n, s) in inner.enumerated() {
            log("scroller \(n) \(type(of: s.superview!)) doc \(Int(s.documentView?.frame.width ?? 0)) clip \(Int(s.contentView.bounds.width)) at \(center(s))")
        }
        let offsets = OffsetLog(page: page, inner: inner, log: log)
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated { offsets.sample() } }
        RunLoop.main.add(timer, forMode: .common)
        offsets.sample()
        let table = inner.first { "\(type(of: $0.superview!))".contains("TableView") } ?? inner[0]
        let embed = inner.first { $0 !== table } ?? inner[0]
        // Where tools/swipe.swift should swipe (global display coordinates, top left origin).
        log("table at \(Int(center(table).x)) \(Int(center(table).y)) embed at \(Int(center(embed).x)) \(Int(center(embed).y))")
        try? await Task.sleep(for: .seconds(40))
        timer.invalidate()
        log("done")
        NSApp.terminate(nil)
    }
}

/// Logs the page's y and every inner scroller's x when one of them moved.
private final class OffsetLog {
    let page: NSScrollView
    let inner: [NSScrollView]
    let log: (String) -> Void
    private var last = ""
    private let start = CACurrentMediaTime()

    init(page: NSScrollView, inner: [NSScrollView], log: @escaping (String) -> Void) {
        self.page = page
        self.inner = inner
        self.log = log
    }

    func sample() {
        let s = "page y \(String(format: "%.1f", page.contentView.bounds.origin.y)) "
            + inner.enumerated().map { "scroller \($0.offset) x \(String(format: "%.1f", $0.element.contentView.bounds.origin.x))" }.joined(separator: " ")
        guard s != last else { return }
        last = s
        log(String(format: "t %.3f ", CACurrentMediaTime() - start) + s)
    }
}
