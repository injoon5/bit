import UIKit
import QuickLook
import BitKit
import BitTextKit

/// `-BitShow` checks for the rendering fixes (research/perf/rend-a) on a `-BitSeed` store:
/// - `sideways`: makes "Sideways" once (a wide table, a gallery embed of the Bookshelf,
///   text above and below), opens it, logs where the table and the embed sit on screen,
///   then on every frame where something moved, the page's vertical offset and each
///   sideways scroller's offset (`BITCHECK sideways:`). Drag on it with agent-device.
/// - `viewer`: "Photos" (M7's page) opened and its first image shown in the viewer; then,
///   every time it changes, whether the viewer is up and on which item, and once it closes,
///   which image is in the middle of the page (`BITCHECK viewer:`). Page, swipe down and
///   pinch with agent-device.
@MainActor
enum RendAShow {
    static let shows: Set<String> = ["sideways", "viewer"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
        case "sideways": await sideways(library)
        case "viewer": await viewer(library)
        default: break
        }
    }

    private static func viewer(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("viewer", s) }
        let id = await M7Show.photosPage()
        let editor = EditorViewController(pageId: id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(1200))
        let tv = editor.textView
        let sources = tv.attachmentSources()
        guard let first = sources.first else { return log("no images") }
        log("\(sources.count) attachments; opening the first")
        tv.callbacks.openAttachment?(first)
        var last = ""
        for _ in 0..<1200 {
            try? await Task.sleep(for: .milliseconds(100))
            let state: String
            if let ql = editor.presentedViewController as? QLPreviewController {
                state = "viewer up on item \(ql.currentPreviewItemIndex)"
            } else if editor.presentedViewController != nil {
                state = "something else up: \(type(of: editor.presentedViewController!))"
            } else {
                let mid = CGPoint(x: tv.bounds.midX, y: tv.bounds.midY)
                let centered = sources.enumerated().min { a, b in
                    let ra = tv.attachmentRect(a.element), rb = tv.attachmentRect(b.element)
                    return abs((ra?.midY ?? .infinity) - mid.y) < abs((rb?.midY ?? .infinity) - mid.y)
                }
                state = "viewer closed; page y \(Int(tv.contentOffset.y)); the image nearest the middle is \(centered?.offset ?? -1)"
            }
            if state != last { log(state); last = state }
        }
    }

    /// On stderr, and in `tmp/bitcheck.log` in the app's container (read it with
    /// `simctl get_app_container booted dev.ij5.bit data`; stderr is gone once a launch console closes).
    private static func log(_ name: String, _ s: String) {
        let line = Data("BITCHECK \(name): \(s)\n".utf8)
        FileHandle.standardError.write(line)
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("bitcheck.log")
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        } else {
            try? line.write(to: url)
        }
    }

    private static func sideways(_ library: LibraryViewController) async {
        guard let id = await RendASamples.sidewaysPage() else { return log("sideways", "no Bookshelf (-BitSeed)") }
        let editor = EditorViewController(pageId: id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(1200))
        let tv = editor.textView
        // The table's and the embed's sideways scrollers (inside the page's text view).
        func scrollers(_ v: UIView) -> [UIScrollView] {
            v.subviews.flatMap { s in (s as? UIScrollView).map { [$0] } ?? scrollers(s) }
        }
        let inner = scrollers(tv).filter { !$0.isHidden && $0.bounds.width > 0 }
        for (n, s) in inner.enumerated() {
            let r = s.convert(s.bounds, to: nil)
            log("sideways", "scroller \(n) \(type(of: s)) on screen x \(Int(r.minX))…\(Int(r.maxX)) y \(Int(r.minY))…\(Int(r.maxY)) "
                + "content \(Int(s.contentSize.width))")
        }
        let watcher = OffsetWatcher(page: tv, inner: inner) { log("sideways", $0) }
        watcher.start()
        watchers.append(watcher)
    }

    private static var watchers: [OffsetWatcher] = []

    /// Logs the page's y and every scroller's x on each frame where one changed.
    private final class OffsetWatcher: NSObject {
        let page: UIScrollView
        let inner: [UIScrollView]
        let log: (String) -> Void
        private var last = ""
        private var link: CADisplayLink?
        private let start0 = CACurrentMediaTime()

        init(page: UIScrollView, inner: [UIScrollView], log: @escaping (String) -> Void) {
            self.page = page
            self.inner = inner
            self.log = log
        }

        func start() {
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
            tick()
        }

        @objc private func tick() {
            let s = "page y \(String(format: "%.1f", page.contentOffset.y)) "
                + inner.enumerated().map { "scroller \($0.offset) x \(String(format: "%.1f", $0.element.contentOffset.x))" }.joined(separator: " ")
            guard s != last else { return }
            last = s
            log(String(format: "t %.3f ", CACurrentMediaTime() - start0) + s)
        }
    }
}
