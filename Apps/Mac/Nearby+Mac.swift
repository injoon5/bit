import AppKit
import BitKit
import BitTextKit

/// Nearby on the Mac: the quiet **Open on <Device>** items while
/// a device is connected, the incoming `open` signal, and Handoff. No other
/// UI: no peer list, no badge (§0.3).
@MainActor
enum Nearby {

    // MARK: - Open on <Device>

    /// One item per connected device, for a page (and the caret's line, when it's open).
    static func items(pageId: String, line: Int?) -> [NSMenuItem] {
        PeerController.shared.peers.map { peer in
            let item = NSMenuItem(title: "Open on \(PeerController.shared.name(of: peer))",
                                  action: #selector(Actions.openOnDevice(_:)), keyEquivalent: "")
            item.target = Actions.shared
            item.representedObject = Target(page: pageId, line: line, peer: peer)
            item.tag = fileMenuTag
            return item
        }
    }

    private final class Target: NSObject {
        let page: String, line: Int?, peer: PeerSync.Peer
        init(page: String, line: Int?, peer: PeerSync.Peer) { self.page = page; self.line = line; self.peer = peer }
    }

    final class Actions: NSObject {
        static let shared = Actions()
        @objc func openOnDevice(_ sender: NSMenuItem) {
            guard let t = sender.representedObject as? Target else { return }
            PeerController.shared.open(page: t.page, line: t.line, on: t.peer)
        }
    }

    // MARK: - File menu twin

    static let fileMenuTag = 0x9B17

    /// File ▸ Open on <Device>, after Open in Split View, for the key window's page.
    final class FileMenuDelegate: NSObject, NSMenuDelegate {
        static let shared = FileMenuDelegate()
        func menuNeedsUpdate(_ menu: NSMenu) {
            for item in menu.items where item.tag == fileMenuTag { menu.removeItem(item) }
            guard let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? NSApp.mainWindow?.windowController as? MainWindowController ?? AppDelegate.shared.windows.first,
                  let id = wc.targetPageId,
                  let anchor = menu.items.firstIndex(where: { $0.action == #selector(MainWindowController.openInSplitView(_:)) }) else { return }
            let line = id == wc.pageId ? caretLine(wc.editor.textView) : nil
            for (i, item) in items(pageId: id, line: line).enumerated() { menu.insertItem(item, at: anchor + 1 + i) }
        }
    }

    // MARK: - Lines

    /// The caret's line (0-based) in a text view.
    static func caretLine(_ tv: NSTextView) -> Int {
        let s = tv.string as NSString
        let loc = min(tv.selectedRange().location, s.length)
        var line = 0, i = 0
        while i < loc {
            let r = s.range(of: "\n", options: [], range: NSRange(location: i, length: loc - i))
            guard r.location != NSNotFound else { break }
            line += 1
            i = r.location + 1
        }
        return line
    }

    /// Puts the caret at the start of `line` and scrolls it into view.
    static func reveal(line: Int, in tv: NSTextView) {
        let s = tv.string as NSString
        var loc = 0
        for _ in 0..<max(0, line) {
            let r = s.range(of: "\n", options: [], range: NSRange(location: loc, length: s.length - loc))
            guard r.location != NSNotFound else { break }
            loc = r.location + 1
        }
        tv.setSelectedRange(NSRange(location: min(loc, s.length), length: 0))
        tv.scrollRangeToVisible(NSRange(location: min(loc, s.length), length: 0))
    }

    // MARK: - Opening (an `open` signal, or Handoff)

    /// Opens a place in the key window (or a new one), the caret on `line` once the text is in.
    static func open(_ place: Place, line: Int?, activate: Bool) {
        if let id = place.pageId, App.store.pageOrUnsavedDay(id) == nil { return }
        let delegate = AppDelegate.shared
        let wc = NSApp.keyWindow?.windowController as? MainWindowController ?? delegate.windows.first ?? delegate.newWindow(nil)
        wc.open(place)
        if activate {
            NSApp.activate()
            wc.window?.makeKeyAndOrderFront(nil)
        }
        guard let line, let id = place.pageId else { return }
        let editor = wc.editor
        DispatchQueue.main.async {
            guard editor.session?.pageId == id else { return }
            reveal(line: line, in: editor.textView)
        }
    }

    /// At launch: incoming `open` signals, sleep and wake.
    static func install() {
        PeerController.shared.onOpen = { page, line in
            SyncController.shared.logHandler?("peers: open \(page) line \(line.map(String.init) ?? "-")")
            // `-BitBackground YES` (tests): never take focus from the person using the Mac.
            open(.page(page), line: line, activate: !LaunchOptions.current.background)
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PeerController.shared.setActive(false) }
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PeerController.shared.setActive(true) }
        }
    }

    // MARK: - Handoff

    /// `dev.ij5.bit.page`: `page` (an id) or `place` (`:journal`, `:tasks`), `day` (a daily
    /// note's date, made or unsaved), and `line` (the caret's).
    static let activityType = "dev.ij5.bit.page"

    static func activity(for place: Place) -> NSUserActivity {
        let a = NSUserActivity(activityType: activityType)
        a.isEligibleForHandoff = true
        a.isEligibleForSearch = false
        a.isEligibleForPublicIndexing = false
        a.title = place.title ?? place.pageId.flatMap { App.store.summary($0)?.displayTitle }
        a.addUserInfoEntries(from: userInfo(place, line: nil))
        return a
    }

    static func userInfo(_ place: Place, line: Int?) -> [String: Any] {
        var info: [String: Any] = place.pageId.map { ["page": $0] } ?? ["place": place.id]
        if let day = place.day { info["day"] = day }
        if let line { info["line"] = line }
        return info
    }

    /// The place an activity names, and its line.
    static func place(of activity: NSUserActivity) -> (Place, Int?)? {
        guard activity.activityType == activityType, let info = activity.userInfo else { return nil }
        let line = info["line"] as? Int
        // A day opens as a day, made or not (its id alone can't name one with no page yet).
        if let day = info["day"] as? String, DailyNotes.date(fromISO: day) != nil { return (.day(day), line) }
        if let id = info["page"] as? String { return (.page(id), line) }
        if let id = info["place"] as? String, let p = Place(id: id) { return (p, line) }
        return nil
    }
}
