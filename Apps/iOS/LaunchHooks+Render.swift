import UIKit
import QuartzCore
import CryptoKit
import BitKit
@_spi(Checks) import BitTextKit

/// The rendering track's checks on the iPhone, the
/// counterparts of the Mac's in `Apps/Mac/LaunchHooks+Render.swift`, on a `-BitFixture YES` store.
/// No gestures: the caret is set and edits are applied in-process. Each logs `BITCHECK <name>:`
/// lines on stderr and in `tmp/bitcheck.log` of the app's container, ending in `PASS` or `FAIL`.
/// `-BitRenderBefore YES` runs any of them on the rendering as it was before steps C, D and F
/// reached the iPhone (and the benches too), for the numbers before.
///
/// - `surfaces`: how UIKit shows the text (the views under the text view, by class), who lays
///   the viewport out, and which call draws one fragment again without a layout.
/// - `embedswitch`: two embeds of the Bookshelf; the first goes through every view, undo, redo
///   and a narrower screen: the reserved line against what the view needs.
/// - `blockviews`: a table and an embed typed in above three blocks, then removed: every
///   earlier block keeps the very view it had, as tall as its line.
/// - `layoutrepair[:off]` with `-BitPage long`: a change from elsewhere touching the top and the
///   end of the long note, then a scroll to the end counting height changes.
/// - `decode` with `-BitDelayImages 1.5`: while late images arrive and fade in, restyles and
///   viewport layouts must stay at 0 and the image fragments must draw; then 200 caret moves
///   through plain text restyle nothing.
/// - `decode:scroll` with `-BitDelayImages 3`: two photos scrolled past as skeletons, one arriving
///   off screen; stepping back down, none on screen may still be its skeleton.
/// - `overlaylag`: a line typed above a table and an embed, then the layout pass the display
///   cycle would run: each view's distance from its line in that same frame must be 0.
/// - `pixels`: six pages scrolled down and up in 24 pt steps, edited, and switched to dark and
///   light, with what is on screen hashed along the way; the hashes with and without
///   `-BitRenderBefore YES` must be the same.
/// - `find`: Find in Page on the sample page with `-BitQuery` (default "the"), then a scroll, held
///   for a screenshot of the highlights.
/// - `back[:before]`: "Photos" scrolled to its first gallery, another page pushed over it, dark
///   switched on while it is hidden, the page popped, then a selection over the gallery. After
///   each step what is on screen is hashed against the same view with every fragment drawn
///   afresh: equal, so no fragment kept a stale or lost drawing (C-18). Held at the end (in
///   dark, the gallery selected) for a screenshot; `:before` holds before the push.
/// - `reveal[:small|:hold]`: the caret onto the single image's line of "Photos and files" (its
///   source shows, the image stays drawn under it) and away again. `:hold` stops with the
///   caret on the line, for a screenshot.
@MainActor
enum RenderShow {
    static let shows: Set<String> = ["surfaces", "embedswitch", "blockviews", "layoutrepair", "layoutrepair:off", "decode", "decode:scroll",
                                     "overlaylag", "reveal", "reveal:small", "reveal:hold", "pixels", "find", "back", "back:before"]

    static func run(_ what: String, library: LibraryViewController) async {
        let before = BitTextView.rendersAsBefore ? " (the rendering before C, D and F)" : ""
        log(what, "start\(before)")
        switch what {
        case "surfaces": await surfaces(library)
        case "embedswitch": await embedSwitch(library)
        case "blockviews": await blockViews(library)
        case "layoutrepair", "layoutrepair:off": await layoutRepair(library, repairs: what == "layoutrepair")
        case "decode": await decode(library)
        case "decode:scroll": await decodeScroll(library)
        case "overlaylag": await overlayLag(library)
        case "pixels": await pixels(library)
        case "find": await find(library)
        case "back", "back:before": await back(library, holdBefore: what == "back:before")
        default: await reveal(library, variant: what.split(separator: ":").dropFirst().first.map(String.init))
        }
    }

    // MARK: - Helpers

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

    private static func pause(_ ms: Int) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { c.resume() }
        }
    }

    private static func open(_ id: String, in library: LibraryViewController, settle ms: Int = 1500) async -> EditorViewController {
        let editor = EditorViewController(pageId: id)
        library.navigationController?.pushViewController(editor, animated: false)
        await pause(ms)
        return editor
    }

    private static func shelf() -> String? { App.store.summaries().first(where: { $0.kind == .collection })?.id }

    private static func embeds(in tv: BitTextView) -> [EmbeddedCollectionView] {
        tv.subviews.compactMap { $0 as? EmbeddedCollectionView }.sorted { $0.frame.minY < $1.frame.minY }
    }

    /// The table grids over the text (the class is the text package's own).
    private static func grids(in tv: BitTextView) -> [UIView] {
        tv.subviews.filter { NSStringFromClass(type(of: $0)).hasSuffix("BitTableGrid") && !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
    }

    private static func column(_ tv: BitTextView) -> CGFloat { tv.bounds.width - tv.textContainerInset.left - tv.textContainerInset.right }

    /// The top of the line that starts with `needle`, in the text view's coordinates.
    private static func place(_ needle: String, in tv: BitTextView) -> CGFloat? {
        let r = (tv.text as NSString).range(of: needle)
        return r.location == NSNotFound ? nil : tv.lineFrame(at: r.location).map { $0.minY + tv.textContainerInset.top }
    }

    /// "Photos and files" as the Mac's check makes it: one image, a gallery of three, a chip.
    private static func photosAndFiles(small: Bool = false) async -> String? {
        let title = small ? "Photos and files, small" : "Photos and files"
        if let p = App.store.summaries().first(where: { $0.title == title }) { return p.id }
        var images: [String] = []
        for p in Fixture.photos().prefix(4) { if let l = try? await App.store.addBlob(p.data, mime: p.mime, name: p.name) { images.append(l) } }
        guard images.count == 4, let pdf = try? await App.store.addBlob(Data("%PDF-1.4\n%%EOF\n".utf8), mime: "application/pdf", name: "Notes.pdf") else { return nil }
        if small, let r = images[0].range(of: "](") { images[0].replaceSubrange(r, with: "|200](") }
        let body = "# \(title)\nPaste or drop images. One image shows at its own shape:\n\(images[0])\n"
            + "Images on consecutive lines make a gallery:\n\(images[1])\n\(images[2])\n\(images[3])\n"
            + "Other files, like this PDF, show as a chip. Tap any of them for Quick Look.\n\(pdf)\n"
        return try? await App.store.createPage(body: body).id
    }

    /// UIKit's own views under the text view, by class: there is no public way to ask.
    private static func tree(_ v: UIView, depth: Int = 0, limit: inout Int, into out: inout [String]) {
        for sub in v.subviews {
            let name = NSStringFromClass(type(of: sub))
            guard limit > 0 else { return }
            let isOurs = !name.hasPrefix("_UI") && !name.hasPrefix("UI")
            limit -= 1
            out.append(String(repeating: "  ", count: depth) + "\(name) \(Int(sub.frame.minX)),\(Int(sub.frame.minY)) \(Int(sub.frame.width))x\(Int(sub.frame.height))"
                       + " layer \(NSStringFromClass(type(of: sub.layer))) sublayers \(sub.layer.sublayers?.count ?? 0)"
                       + (sub.responds(to: NSSelectorFromString("layoutFragment")) ? " has layoutFragment" : "") + (sub.isHidden ? " hidden" : ""))
            if !isOurs, depth < 3 { tree(sub, depth: depth + 1, limit: &limit, into: &out) }
        }
    }

    /// The views UIKit shows the fragments in.
    private static func fragmentViews(of tv: BitTextView) -> (count: Int, classes: Set<String>, views: [UIView]) {
        var views: [UIView] = []
        var classes: Set<String> = []
        func walk(_ v: UIView, _ depth: Int) {
            for sub in v.subviews {
                let name = NSStringFromClass(type(of: sub))
                guard name.hasPrefix("_UIText") else { continue }
                if name.contains("Fragment") { views.append(sub); classes.insert(name) } else if depth < 3 { walk(sub, depth + 1) }
            }
        }
        walk(tv, 0)
        return (views.count, classes, views)
    }

    // MARK: - find

    /// Find in Page on the sample page with a query, then a scroll: the highlights are for a screenshot.
    private static func find(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("find", s) }
        guard let page = App.page(matching: Fixture.Titles.sample) else { return log("no sample page") }
        let editor = await open(page.id, in: library, settle: 1500)
        let tv = editor.textView
        tv.findInteraction?.searchText = LaunchOptions.current.query ?? "the"
        tv.findInteraction?.presentFindNavigator(showingReplace: false)
        await pause(1500)
        tv.contentOffset.y += 180
        await pause(600)
        log("navigator visible \(tv.findInteraction?.isFindNavigatorVisible ?? false), page y \(Int(tv.contentOffset.y)); holding")
    }

    // MARK: - pixels

    /// What is on screen, hashed, while pages are scrolled the way a finger scrolls them (24 pt
    /// steps, down and back up), after an edit, and in dark and light. Run once with
    /// `-BitRenderBefore YES` and once without: the same hashes mean the same pixels at every
    /// sampled position, so no paragraph kept a drawing it should have replaced.
    private static func pixels(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("pixels", s) }
        func hash(_ tv: BitTextView) -> String {
            let size = tv.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                tv.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            let digest = SHA256.hash(data: image.pngData() ?? Data())
            return digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        }
        let titles = [Fixture.Titles.sample, Fixture.Titles.long, "Photos and files", "Two photos", "Block views", "Two embeds"]
        for title in titles {
            guard let page = App.store.summaries().first(where: { $0.title == title }) else { log("\(title): no such page"); continue }
            let editor = await open(page.id, in: library, settle: 2500)
            let tv = editor.textView
            tv.showsVerticalScrollIndicator = false
            tv.showsHorizontalScrollIndicator = false
            let top = -tv.adjustedContentInset.top
            func sweep(to end: CGFloat, by delta: CGFloat) -> [String] {
                var out: [String] = []
                var y = tv.contentOffset.y, n = 0
                while delta > 0 ? y < end : y > end {
                    y = delta > 0 ? min(end, y + delta) : max(end, y + delta)
                    tv.contentOffset = CGPoint(x: 0, y: y)
                    tv.layoutIfNeeded()
                    CATransaction.flush()
                    n += 1
                    if n % 25 == 0 { out.append(hash(tv)) }
                }
                out.append(hash(tv))
                return out
            }
            let bottom = min(max(top, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom), top + 7200)
            let down = sweep(to: bottom, by: 24)
            let up = sweep(to: top, by: -24)
            // An edit (a line typed in after the title, then taken out again before it is saved), and dark and light.
            let at = (tv.text as NSString).lineRange(for: NSRange(location: 0, length: 0)).upperBound
            tv.apply(TextEdit(range: at..<at, replacement: "A typed line with **bold** and `code`.\n", selection: at..<at))
            tv.layoutIfNeeded()
            // (A turn, so the views over the text are on their lines in both modes: this check is about the text's own drawing.)
            await pause(60)
            let edited = hash(tv)
            tv.undoManager?.undo()
            tv.layoutIfNeeded()
            let undone = hash(tv)
            tv.window?.overrideUserInterfaceStyle = .dark
            await pause(400)
            let dark = hash(tv)
            tv.window?.overrideUserInterfaceStyle = .light
            await pause(400)
            let light = hash(tv)
            tv.window?.overrideUserInterfaceStyle = .unspecified
            log("\(title): down \(down.joined(separator: " ")); up \(up.joined(separator: " ")); edited \(edited); undone \(undone); dark \(dark); light \(light)")
            library.navigationController?.popViewController(animated: false)
            await pause(500)
        }
        log("done")
    }

    // MARK: - surfaces

    private static func surfaces(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("surfaces", s) }
        guard let id = await photosAndFiles() else { return log("couldn’t make the page") }
        let editor = await open(id, in: library, settle: 2000)
        let tv = editor.textView
        var lines: [String] = []
        var limit = 60
        tree(tv, limit: &limit, into: &lines)
        for l in lines { log("view: \(l)") }
        let f = fragmentViews(of: tv)
        log("fragment views \(f.count), classes \(f.classes.sorted())")

        // Who lays the viewport out: inside the text view's own layout pass, or somewhere else.
        var stacks: [String] = []
        var inPass = 0, outside = 0
        tv.onViewportLayout = { inside in
            if inside { inPass += 1 } else { outside += 1 }
            if stacks.count < 2 {
                stacks.append(Thread.callStackSymbols.dropFirst(2).prefix(16).map { line in
                    line.split(separator: " ", omittingEmptySubsequences: true).dropFirst(3).joined(separator: " ")
                }.joined(separator: " | "))
            }
        }
        tv.contentOffset.y += 40
        tv.layoutIfNeeded()
        await pause(200)
        log("a 40 pt scroll: viewport layouts inside the view's layout pass \(inPass), outside it \(outside)")
        inPass = 0; outside = 0
        _ = tv.becomeFirstResponder()
        await pause(900)
        let para = (tv.text as NSString).range(of: "One image shows")
        tv.selectedRange = NSRange(location: para.location + 3, length: 0)
        await pause(300)
        inPass = 0; outside = 0
        tv.insertText("x")
        let afterInsert = (inPass, outside)
        tv.window?.layoutIfNeeded()
        log("a typed letter: viewport layouts before the layout pass \(afterInsert.0) in / \(afterInsert.1) out; after it \(inPass) in / \(outside) out")
        await pause(300)
        tv.deleteBackward()
        await pause(300)
        tv.onViewportLayout = nil
        for (n, s) in stacks.enumerated() { log("viewport layout stack \(n): \(s)") }

        // Which call draws the single image's fragment again, and whether it lays the viewport out.
        let text = tv.text as NSString
        let image = text.range(of: "\n![")
        guard image.location != NSNotFound, let tlm = tv.textLayoutManager, let cm = tlm.textContentManager else { return log("no image line") }
        let at = image.location + 1
        tv.resignFirstResponder()
        await pause(600)
        let views = tv.lineFrame(at: at).map { frame in
            fragmentViews(of: tv).views.filter { abs($0.convert($0.bounds, to: tv).midY - (frame.midY + tv.textContainerInset.top)) < 1 }
        } ?? []
        log("the image’s fragment (line at \(at), frame \(tv.lineFrame(at: at).map { "\(Int($0.minY))+\(Int($0.height))" } ?? "none")): \(views.count) view(s) found: "
            + views.map { "\(NSStringFromClass(type(of: $0))) \(Int($0.frame.minY))+\(Int($0.frame.height))" }.joined(separator: ", "))
        let range: NSTextRange? = cm.location(cm.documentRange.location, offsetBy: at).flatMap { a in
            cm.location(a, offsetBy: 1).flatMap { NSTextRange(location: a, end: $0) }
        }
        let ways: [(String, () -> Void)] = [
            ("setNeedsDisplay on the text view", { tv.setNeedsDisplay() }),
            ("invalidateRenderingAttributes", { if let range { tlm.invalidateRenderingAttributes(for: range) } }),
            ("setNeedsDisplay on the fragment’s view", { views.forEach { $0.setNeedsDisplay() } }),
            ("setNeedsDisplay on that view’s layer", { views.forEach { $0.layer.setNeedsDisplay() } }),
            ("invalidateLayout", { if let range { tlm.invalidateLayout(for: range) } }),
        ]
        for (name, act) in ways {
            let d0 = BitTextView.drawCounts.attachments, l0 = tv.viewportLayouts, p0 = tv.layoutPasses
            act()
            await pause(300)
            log("redraw by \(name): attachment draws +\(BitTextView.drawCounts.attachments - d0), viewport layouts +\(tv.viewportLayouts - l0), layout passes +\(tv.layoutPasses - p0)")
        }
        // At rest nothing lays out (a layout loop would show here).
        let p0 = tv.layoutPasses, l0 = tv.viewportLayouts
        await pause(1000)
        log("a second at rest: layout passes +\(tv.layoutPasses - p0), viewport layouts +\(tv.viewportLayouts - l0)")
        // What a scroll step does to the fragments' views: how many draw, and whether UIKit keeps the views.
        tv.contentOffset.y = -tv.adjustedContentInset.top
        tv.layoutIfNeeded()
        CATransaction.flush()
        await pause(300)
        var draws: [Int] = [], keptViews: [Int] = [], counts: [Int] = []
        var before = Set(fragmentViews(of: tv).views.map(ObjectIdentifier.init))
        for _ in 0..<12 {
            let d0 = BitTextView.drawCounts.all
            tv.contentOffset.y += 24
            tv.layoutIfNeeded()
            CATransaction.flush()
            let now = Set(fragmentViews(of: tv).views.map(ObjectIdentifier.init))
            draws.append(BitTextView.drawCounts.all - d0)
            keptViews.append(now.intersection(before).count)
            counts.append(now.count)
            before = now
        }
        log("12 scroll steps of 24 pt: fragment draws per step \(draws), fragment views \(counts), of them the same objects as the step before \(keptViews)")
        log("done")
    }

    // MARK: - embedswitch (B)

    private static func embedSwitch(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("embedswitch", s) }
        let title = "Two embeds"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            guard let shelf = shelf() else { return log("no collection (-BitFixture YES)") }
            page = try? await App.store.createPage(body: "# \(title)\nThe first:\n\(CollectionEmbed.markdown(collection: shelf, view: "gallery"))\n"
                                                   + "Between the two.\n\(CollectionEmbed.markdown(collection: shelf, view: "table"))\nAfter both.\n").id
        }
        guard let page else { return }
        let editor = await open(page, in: library, settle: 1800)
        let tv = editor.textView
        var failures = 0
        func check(_ label: String) {
            let views = embeds(in: tv)
            guard views.count == 2, let between = place("Between the two.", in: tv), let after = place("After both.", in: tv) else {
                log("\(label): embed views \(views.count)")
                failures += 1
                return
            }
            let first = views[0], second = views[1]
            let need = first.fittingHeight(width: column(tv)), need2 = second.fittingHeight(width: column(tv))
            let ok = first.frame.maxY <= between + 0.5 && abs(first.frame.height - need) < 1 && second.frame.minY >= between
                && second.frame.maxY <= after + 0.5 && abs(second.frame.height - need2) < 1
            if !ok { failures += 1 }
            log("\(label): shows \(first.view ?? "?"), column \(Int(column(tv))): first \(Int(first.frame.minY)) to \(Int(first.frame.maxY)), needs \(Int(need)), text at \(Int(between)); "
                + "second \(Int(second.frame.minY)) to \(Int(second.frame.maxY)), needs \(Int(need2)), text at \(Int(after)); content \(Int(tv.contentSize.height)) \(ok ? "ok" : "WRONG")")
        }
        check("start")
        for (n, view) in ["list", "gallery", "table", "gallery", "list", "calendar", "gallery"].enumerated() {
            embeds(in: tv).first?.onChangeView?(view)
            await pause(700)
            check("\(n + 1)-\(view)")
        }
        embeds(in: tv).first?.onChangeView?("list")
        await pause(700)
        check("8-list")
        tv.undoManager?.undo()
        await pause(700)
        check("undo")
        tv.undoManager?.redo()
        await pause(700)
        check("redo")
        // A list's rows wrap by the width: a narrower screen (as a split view on an iPad gives), then back.
        let full = editor.view.frame
        editor.view.frame = CGRect(x: full.minX, y: full.minY, width: 300, height: full.height)
        editor.view.layoutIfNeeded()
        await pause(700)
        check("narrow (\(Int(tv.bounds.width)) pt)")
        editor.view.frame = full
        editor.view.layoutIfNeeded()
        await pause(700)
        check("wide (\(Int(tv.bounds.width)) pt)")
        log(failures == 0 ? "PASS" : "FAIL \(failures)")
    }

    // MARK: - blockviews (E)

    private static func blockViews(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("blockviews", s) }
        let title = "Block views"
        guard let shelf = shelf() else { return log("no collection (-BitFixture YES)") }
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            let body = "# \(title)\nIntro.\n\(CollectionEmbed.markdown(collection: shelf, view: "gallery"))\nBetween.\n"
                + "| A | B |\n| --- | --- |\n| first | 2 |\nMore.\n\(CollectionEmbed.markdown(collection: shelf, view: "list"))\nAfter.\n"
            page = try? await App.store.createPage(body: body).id
        }
        guard let page else { return }
        let editor = await open(page, in: library, settle: 1800)
        let tv = editor.textView
        /// Each overlay view, top to bottom: which object, what it shows, how far its height is from what it should be.
        func views() -> [(kind: String, object: ObjectIdentifier, shows: String, off: CGFloat)] {
            var out: [(String, ObjectIdentifier, String, CGFloat, CGFloat)] = []
            for v in embeds(in: tv) { out.append(("embed", ObjectIdentifier(v), v.view ?? "?", v.frame.height - v.fittingHeight(width: column(tv)), v.frame.minY)) }
            for v in grids(in: tv) {
                // A grid is as tall as the line it sits on: the line whose top is its top.
                var off: CGFloat = .infinity
                let text = tv.text as NSString
                var at = 0
                while at < text.length {
                    if let f = tv.lineFrame(at: at), abs(f.minY + tv.textContainerInset.top - v.frame.minY) < 0.5, f.height > 1 { off = v.frame.height - f.height; break }
                    at = NSMaxRange(text.lineRange(for: NSRange(location: at, length: 0)))
                }
                out.append(("table", ObjectIdentifier(v), "\(Int(v.frame.height)) pt", off, v.frame.minY))
            }
            return out.sorted { $0.4 < $1.4 }.map { ($0.0, $0.1, $0.2, $0.3) }
        }
        func show(_ v: [(kind: String, object: ObjectIdentifier, shows: String, off: CGFloat)]) -> String {
            v.map { "\($0.kind) \($0.shows)\(abs($0.off) > 0.5 ? " (\($0.off.isFinite ? "\(Int($0.off)) pt off" : "not on a line"))" : "")" }.joined(separator: ", ")
        }
        let before = views()
        log("at rest: \(show(before))")
        let at = (tv.text as NSString).range(of: "Intro.\n")
        let added = "| New | T |\n| --- | --- |\n| added | 9 |\nThen:\n\(CollectionEmbed.markdown(collection: shelf, view: "table"))\n"
        tv.apply(TextEdit(range: NSMaxRange(at)..<NSMaxRange(at), replacement: added, selection: NSMaxRange(at)..<NSMaxRange(at)))
        await pause(900)
        let after = views()
        let kept = after.count == before.count + 2 && zip(after.suffix(before.count), before).allSatisfy { $0.object == $1.object && $0.shows == $1.shows && abs($0.off) < 0.5 }
        log("a table and an embed added above: \(show(after)); the earlier three kept their views \(kept ? "ok" : "WRONG")")
        let r = (tv.text as NSString).range(of: added)
        if r.location != NSNotFound { tv.apply(TextEdit(range: r.location..<NSMaxRange(r), replacement: "", selection: r.location..<r.location)) }
        await pause(900)
        let back = views()
        let restored = back.count == before.count && zip(back, before).allSatisfy { $0.object == $1.object && $0.shows == $1.shows && abs($0.off) < 0.5 }
        log("removed again: \(show(back)); the same views as at rest \(restored ? "ok" : "WRONG")")
        // A view switch makes a new view on the iPhone (one per view kind); the others keep theirs.
        embeds(in: tv).first?.onChangeView?("table")
        await pause(700)
        let switched = views()
        let same = switched.count == before.count && switched.first.map { $0.shows == "table" && abs($0.off) < 0.5 } ?? false
            && zip(switched.dropFirst(), before.dropFirst()).allSatisfy { $0.object == $1.object && abs($0.off) < 0.5 }
        log("the first embed switched to its table: \(show(switched)); the other two kept theirs \(same ? "ok" : "WRONG")")
        log(kept && restored && same ? "PASS" : "FAIL")
    }

    // MARK: - layoutrepair (G)

    private static func layoutRepair(_ library: LibraryViewController, repairs: Bool) async {
        func log(_ s: String) { Self.log("layoutrepair", s) }
        FullLayoutScheduler.repairs = repairs
        guard let editor = library.navigationController?.topViewController as? EditorViewController else { return log("open the long note (-BitPage long)") }
        let tv = editor.textView
        for _ in 0..<100 where !tv.fullLayout.isComplete { await pause(100) }
        await pause(400)
        let exact = tv.contentSize.height
        let text = tv.text as NSString
        guard text.length > 20_000 else { return log("open the long note (-BitPage long)") }
        func letter(near fraction: Double) -> Int? {
            var i = Int(Double(text.length) * fraction)
            while i + 2 < text.length {
                let a = text.character(at: i), b = text.character(at: i + 1), c = text.character(at: i + 2)
                if (97...122).contains(a), (97...122).contains(b), (97...122).contains(c) { return i + 1 }
                i += 1
            }
            return nil
        }
        guard let first = letter(near: 0.04), let second = letter(near: 0.96) else { return }
        let changed = NSMutableString(string: text)
        for at in [first, second] {
            let ch = text.character(at: at)
            changed.replaceCharacters(in: NSRange(location: at, length: 1), with: String(UnicodeScalar(ch == 110 ? 117 : 110)!))
        }
        let restyles = tv.stats.restyledLines
        tv.applyExternalText(changed as String)
        await pause(150)
        let rightAfter = tv.contentSize.height
        await pause(2500)
        let settled = tv.contentSize.height
        log("\(repairs ? "with" : "without") the repair: \(tv.stats.restyledLines - restyles) lines restyled by the change; "
            + "height \(Int(exact)) before, \(Int(rightAfter)) right after, \(Int(settled)) settled; repairs done \(tv.fullLayout.repairsDone)")
        var changes = 0, largest: CGFloat = 0, last = tv.contentSize.height
        var y = -tv.adjustedContentInset.top
        while true {
            let maxY = max(0, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
            guard y < maxY else { break }
            y = min(maxY, y + 400)
            tv.contentOffset = CGPoint(x: 0, y: y)
            tv.layoutIfNeeded()
            let h = tv.contentSize.height
            if abs(h - last) > 0.5 { changes += 1; largest = max(largest, abs(h - last)) }
            last = h
        }
        let ok = changes == 0 && abs(last - exact) < 1
        log("scrolled to the end: \(changes) height changes (largest \(Int(largest)) pt), height \(Int(last)) at the end against \(Int(exact)) \(ok ? "PASS" : "FAIL")")
    }

    // MARK: - decode (C)

    private static func decode(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("decode", s) }
        guard let id = await photosAndFiles() else { return log("couldn’t make the page") }
        let delay = LaunchOptions.current.delayImages
        let editor = await open(id, in: library, settle: 500)
        let tv = editor.textView
        let start = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts, draws: BitTextView.drawCounts.attachments, height: tv.contentSize.height)
        log("opened (images \(delay) s late): restyles \(start.restyles), viewport layouts \(start.layouts), attachment draws \(start.draws), skeletons \(BitTextView.skeletonLast.count)")
        await pause(Int(delay * 1000) + 1200)
        let after = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts, draws: BitTextView.drawCounts.attachments)
        let fading = tv.attachmentSources().filter { Attachments.fadeFraction($0) < 1 }.count
        let skeletons = tv.attachmentSources().filter { BitTextView.skeletonLast.contains($0) }.count
        let arrivalsOK = after.restyles == start.restyles && after.layouts == start.layouts && after.draws > start.draws && fading == 0 && skeletons == 0
        log("after the images arrived: restyles +\(after.restyles - start.restyles), viewport layouts +\(after.layouts - start.layouts), "
            + "attachment draws +\(after.draws - start.draws), still fading \(fading), still a skeleton \(skeletons), "
            + "content \(Int(start.height)) to \(Int(tv.contentSize.height)) \(arrivalsOK ? "ok" : "WRONG")")
        let text = tv.text as NSString
        let plain = text.range(of: "One image shows")
        var movesOK = true
        if plain.location != NSNotFound {
            _ = tv.becomeFirstResponder()
            await pause(900)
            tv.selectedRange = NSRange(location: plain.location + 2, length: 0)
            await pause(300)
            let before = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts)
            for k in 0..<200 { tv.selectedRange = NSRange(location: plain.location + 2 + (k % 12), length: 0) }
            await pause(300)
            movesOK = tv.stats.restyles == before.restyles
            log("200 caret moves in plain text: restyles +\(tv.stats.restyles - before.restyles), viewport layouts +\(tv.viewportLayouts - before.layouts) \(movesOK ? "ok" : "WRONG")")
            let r0 = tv.stats.restyles
            tv.selectedRange = NSRange(location: 3, length: 0)
            await pause(300)
            let revealed = tv.stats.restyles > r0
            if !revealed { movesOK = false }
            log("caret onto the title: restyles +\(tv.stats.restyles - r0) \(revealed ? "ok" : "WRONG")")
        }
        log(arrivalsOK && movesOK ? "PASS" : "FAIL")
    }

    private static func decodeScroll(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("decode:scroll", s) }
        // Two photos, a screen of text after each. (Not the Mac's five: every late image holds a thread of
        // the concurrency pool while it waits, an editor asks for each at two sizes as it opens, and with
        // ten waiting on the Simulator no task's wait came back until they had all arrived.)
        let title = "Two photos"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            var body = "# \(title)\n"
            let photos = Fixture.photos()
            for k in 0..<2 where !photos.isEmpty {
                let p = photos[k % photos.count]
                guard let line = try? await App.store.addBlob(p.data + Data([UInt8(k + 40)]), mime: p.mime, name: "Photo \(k + 1).jpg") else { continue }
                body += "Photo \(k + 1):\n\(line)\n" + String(repeating: "A line of text after photo \(k + 1), so the page is longer than the screen.\n", count: 14)
            }
            page = try? await App.store.createPage(body: body).id
        }
        guard let page else { return }
        let delay = LaunchOptions.current.delayImages
        let opened = CACurrentMediaTime()
        var arrivals: [Double] = []
        let observer = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { arrivals.append(CACurrentMediaTime() - opened) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let editor = await open(page, in: library, settle: 700)
        let tv = editor.textView
        let top = -tv.adjustedContentInset.top
        func scrollTo(_ y: CGFloat) {
            let maxY = max(top, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
            tv.contentOffset = CGPoint(x: 0, y: min(maxY, max(top, y)))
            tv.layoutIfNeeded()
        }
        let height = tv.contentSize.height
        for step in stride(from: top, through: height, by: 300) { scrollTo(step); await pause(60) }
        scrollTo(top)
        await pause(100)
        let start = (restyles: tv.stats.restyles, height: tv.contentSize.height, skeletons: BitTextView.skeletonLast.count)
        log(String(format: "%.2f s: ", CACurrentMediaTime() - opened) + "scrolled down and back while they were skeletons: arrivals so far \(arrivals.count), \(start.skeletons) photos drew a skeleton, content \(Int(start.height))")
        await pause(Int(delay * 1000) + 1500)
        let arrived = (restyles: tv.stats.restyles, height: tv.contentSize.height)
        log("arrivals at \(arrivals.map { String(format: "%.2f", $0) }.joined(separator: " ")) s; restyles +\(arrived.restyles - start.restyles), content \(Int(start.height)) to \(Int(arrived.height))")
        var stale = 0
        let sources = tv.attachmentSources()
        for step in stride(from: top, through: height, by: 200) {
            scrollTo(step)
            await pause(150)
            let visible = CGRect(origin: tv.contentOffset, size: tv.bounds.size)
            let onScreen = sources.filter { tv.attachmentRect($0).map { $0.intersects(visible) } ?? false }
            let still = onScreen.filter { BitTextView.skeletonLast.contains($0) }
            stale += still.count
            if !still.isEmpty { log("at \(Int(step)): \(still.count) of \(onScreen.count) on screen still a skeleton") }
        }
        let ok = stale == 0 && arrived.restyles == start.restyles && abs(tv.contentSize.height - start.height) < 0.5 && start.skeletons > 0
        log("stepping down: \(stale) stale, restyles +\(tv.stats.restyles - start.restyles), content \(Int(tv.contentSize.height)) \(ok ? "PASS" : "FAIL")")
    }

    // MARK: - overlaylag (D)

    private static func overlayLag(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("overlaylag", s) }
        let title = "Overlay lag"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            var body = "# \(title)\nA paragraph above the blocks.\n| A | B |\n| --- | --- |\n| 1 | 2 |\nBetween.\n"
            if let shelf = shelf() { body += CollectionEmbed.markdown(collection: shelf, view: "list") + "\n" }
            page = try? await App.store.createPage(body: body + "After.\n").id
        }
        guard let page else { return }
        let editor = await open(page, in: library)
        let tv = editor.textView
        _ = tv.becomeFirstResponder()
        await pause(1000)
        /// How far each overlay view's top is from its line's top.
        func offsets() -> [(String, CGFloat)] {
            var out: [(String, CGFloat)] = []
            if let line = place("| A |", in: tv), let grid = grids(in: tv).first { out.append(("table", grid.frame.minY - line)) }
            if let line = place("```bit-view", in: tv), let embed = embeds(in: tv).first { out.append(("embed", embed.frame.minY - line)) }
            return out
        }
        let rest = offsets()
        func lags() -> [(String, CGFloat)] { zip(offsets(), rest).map { ($0.0, $0.1 - $1.1) } }
        func show(_ l: [(String, CGFloat)]) -> String { l.map { "\($0.0) \(Int($0.1.rounded())) pt" }.joined(separator: ", ") }
        log("at rest: \(show(rest)) from their lines (the embed’s padding)")
        guard rest.count == 2 else { return log("FAIL: \(rest.count) overlay views") }
        var worst: CGFloat = 0
        let passes = tv.layoutPasses
        for step in ["a new line above", "a second one", "both deleted"] {
            let at = (tv.text as NSString).range(of: "A paragraph above the blocks.")
            tv.selectedRange = NSRange(location: NSMaxRange(at), length: 0)
            if step == "both deleted" {
                tv.selectedRange = NSRange(location: NSMaxRange(at), length: 2)
                tv.deleteBackward()
            } else {
                tv.insertText("\n")
            }
            // The layout pass the display cycle runs before it draws this change.
            tv.window?.layoutIfNeeded()
            let now = lags()
            worst = max(worst, now.map { abs($0.1) }.max() ?? 0)
            await pause(250)
            log("\(step): in the frame that shows it: \(show(now)); a turn later: \(show(lags()))")
        }
        await pause(1000)
        let p1 = tv.layoutPasses
        await pause(1000)
        log("layout passes during the three edits and the second after: \(p1 - passes); in a second at rest: \(tv.layoutPasses - p1)")
        log(worst < 0.5 ? "PASS" : "FAIL: a view was \(Int(worst.rounded())) pt off its line in the frame that showed the change")
    }

    // MARK: - reveal (F)

    private static func back(_ library: LibraryViewController, holdBefore: Bool) async {
        func log(_ s: String) { Self.log("back", s) }
        func hash(_ tv: BitTextView) -> String {
            let size = tv.bounds.size
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                tv.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
            return SHA256.hash(data: image.pngData() ?? Data()).prefix(4).map { String(format: "%02x", $0) }.joined()
        }
        var failed = false
        // What is on screen, against the same with every fragment view drawn afresh.
        func check(_ tv: BitTextView, _ step: String) async {
            let shown = hash(tv)
            // (Invalidating the layout lets go of every kept drawing, `BitTextLayoutManager`.)
            if let tlm = tv.textLayoutManager {
                tlm.invalidateLayout(for: tlm.documentRange)
                tlm.textViewportLayoutController.layoutViewport()
            }
            for v in fragmentViews(of: tv).views { v.setNeedsDisplay() }
            await pause(300)
            let fresh = hash(tv)
            if shown != fresh { failed = true }
            log("\(step): shown \(shown), drawn afresh \(fresh) \(shown == fresh ? "ok" : "STALE") "
                + "[marks dropped \(FragmentSurfaces.dropped), let through \(FragmentSurfaces.passed)]")
        }
        guard let photos = App.store.summaries().first(where: { $0.title == Fixture.Titles.photos }),
              let other = App.store.summaries().first(where: { $0.title == Fixture.Titles.trip }) else { return log("no fixture pages") }
        let editor = await open(photos.id, in: library, settle: 2500)
        let tv = editor.textView
        tv.showsVerticalScrollIndicator = false
        let text = tv.text as NSString
        let caption = text.range(of: "*A gallery caption*")
        guard caption.location != NSNotFound, let y = place("*Caption 1*", in: tv) else { return log("no gallery") }
        tv.contentOffset = CGPoint(x: 0, y: y - tv.adjustedContentInset.top - 40)
        // Images decoded, and a scroll's worth of marks dropped.
        await pause(1500)
        for d in [24.0, -24.0, 24.0, -24.0] { tv.contentOffset.y += d; tv.layoutIfNeeded(); CATransaction.flush() }
        await pause(300)
        await check(tv, "open at the gallery")
        if holdBefore { return log("holding before the push") }
        _ = await open(other.id, in: library, settle: 1200)
        // (The page's text view is out of the window now; the navigation controller's view isn't.)
        let window = library.navigationController?.view.window
        log("hidden: the page's text view \(tv.window == nil ? "out of" : "in") the window")
        window?.overrideUserInterfaceStyle = .dark
        await pause(1200)
        library.navigationController?.popViewController(animated: false)
        await pause(1200)
        await check(tv, "popped back, in dark")
        // The selection over the gallery: from the first caption to the gallery's caption.
        _ = tv.becomeFirstResponder()
        await pause(800)
        let start = text.range(of: "*Caption 1*").location
        tv.selectedRange = NSRange(location: start, length: NSMaxRange(caption) - start)
        await pause(800)
        if let y = place("*Caption 1*", in: tv) { tv.contentOffset = CGPoint(x: 0, y: y - tv.adjustedContentInset.top - 60) }
        await pause(500)
        await check(tv, "the gallery selected")
        log(failed ? "FAIL" : "PASS")
        log("holding, in dark, with the gallery selected")
    }

    private static func reveal(_ library: LibraryViewController, variant: String?) async {
        func log(_ s: String) { Self.log("reveal", s) }
        guard let id = await photosAndFiles(small: variant == "small") else { return log("couldn’t make the page") }
        let editor = await open(id, in: library, settle: 1800)
        let tv = editor.textView
        let text = tv.text as NSString
        let image = text.range(of: "\n![")
        guard image.location != NSNotFound else { return log("no image line") }
        let imageLine = image.location + 1
        let imageEnd = text.lineRange(for: NSRange(location: imageLine, length: 0)).upperBound - 1
        let galleryText = imageEnd + 1
        let firstParagraph = (text.components(separatedBy: "\n")[0] as NSString).length + 1
        func state(_ step: String) -> CGFloat {
            let h = tv.contentSize.height
            let drawn = tv.attachmentSources().first.flatMap { tv.attachmentRect($0) }
            let f = fragmentViews(of: tv)
            log("\(step): content \(Int(h)); the image’s line \(tv.lineFrame(at: imageLine).map { "\(Int($0.minY))+\(Int($0.height))" } ?? "none"), "
                + "the line after it at \(tv.lineFrame(at: galleryText).map { "\(Int($0.minY))" } ?? "none"); the image \(drawn.map { "drawn at \(Int($0.minY)) to \(Int($0.maxY))" } ?? "not drawn"); "
                + "\(f.count) fragment views")
            return h
        }
        _ = tv.becomeFirstResponder()
        await pause(1000)
        tv.selectedRange = NSRange(location: firstParagraph + 4, length: 0)
        await pause(500)
        let openHeight = state("open, editing")
        let drawnBefore = tv.attachmentSources().first.flatMap { tv.attachmentRect($0) }
        tv.selectedRange = NSRange(location: imageEnd, length: 0)
        tv.scrollRangeToVisible(tv.selectedRange)
        await pause(700)
        let revealedHeight = state("the caret on the image’s line")
        let kept = tv.attachmentSources().first.flatMap { tv.attachmentRect($0) }
        let caret = tv.selectedTextRange.map { tv.caretRect(for: $0.start) } ?? .zero
        let grew = revealedHeight - openHeight
        let source = (tv.text as NSString).substring(with: NSRange(location: imageLine, length: imageEnd - imageLine))
        // Its source shows (a blob's source wraps to a few lines on a phone) and the image stays, under it, at its size.
        let keptOK = kept != nil && grew > 0 && grew < 140 && abs((kept?.height ?? 0) - (drawnBefore?.height ?? -1)) < 0.5 && caret.maxY <= (kept?.minY ?? 0) + 0.5
        log("with the caret on its line (\(source.prefix(16))…): the image is \(kept.map { "drawn at \(Int($0.minY)) to \(Int($0.maxY))" } ?? "not drawn"), "
            + "the caret at \(Int(caret.minY)) to \(Int(caret.maxY)), the page \(Int(grew)) pt taller \(keptOK ? "ok" : "WRONG")")
        if variant == "hold" { return log("holding with the caret on the image’s line") }
        tv.selectedRange = NSRange(location: firstParagraph + 4, length: 0)
        await pause(700)
        let hidden = state("the caret away again")
        let back = abs(hidden - openHeight) < 0.5 && tv.attachmentSources().first.flatMap({ tv.attachmentRect($0) }) == drawnBefore
        log("back as it was \(back ? "ok" : "WRONG")")
        log(keptOK && back ? "PASS" : "FAIL")
    }
}
