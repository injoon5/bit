import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// Checks for the rendering track (research/perf/rendering-audit.md), on scratch stores.
/// No system events: the caret is set directly and clicks are sent in-process.
///
/// - `-BitShow reveal[:long|:short|:small|:keys]`: on "Photos and files" (the demo's, or made here),
///   the caret goes onto the single image's line (its source shows, and the image stays drawn
///   under it: the page may grow by that one line only) and away again (a click
///   on the first paragraph; `:keys` sets the selection instead). After each step it logs the
///   text view's geometry (`BITCHECK reveal:`): the frame against what the text uses, how far
///   the viewport reaches, where the blocks below the image are, and whether AppKit's own
///   fragment views have anything drawn in them (the bug was layout right, views empty). `:long` appends 60 lines
///   first (a page taller than the window); `:short` makes the window 420 pt tall; `:small` sets the
///   image at 360 pt, so the page is shorter than the window in both states. With
///   `-BitSnapshot <png>`, the hidden state goes to `<png>`, the state with the source showing to
///   `<png>-source.png` and the state after a 4 pt window resize to `<png>-resized.png`.
/// - `-BitShow embedswitch` on a `-BitSeed YES` store: a page with two embeds of the Bookshelf;
///   the first goes through every view and back, then the window narrows and widens. Each time
///   the reserved line is compared with what the pane needs, and the text under it with the
///   pane's frame (`BITCHECK embedswitch:`). (After perf-a's hand-off sketch.)
/// - `-BitShow blockheights` on a `-BitSeed YES` store: a page shorter than the window with the
///   blocks whose height changes late (an image, math, an embed), then a first property, a
///   30-line paste, its undo and redo; after each the text must all be there (`BITCHECK blockheights:`).
/// - `-BitShow decode -BitDelayImages 1.5`: "Photos and files" opened with its images arriving
///   1.5 s late (skeletons first). While they arrive and fade in: how often the editor restyled,
///   how often the viewport was laid out, and how often the image fragments drew
///   (`BITCHECK decode:`). An arrival must draw and must not restyle or lay out; then 200 caret
///   moves through plain text must restyle nothing.
/// - `-BitShow decode:scroll -BitDelayImages 3`: a page of five photos; it scrolls to the end and
///   back while they are still skeletons, lets them arrive (most of them off screen, where
///   nothing is redrawn or restyled), then steps down the page: no photo on screen may still be
///   its skeleton, and the page's height must not have changed.
/// - `-BitShow overlaylag` on a `-BitSeed YES` store: a page with a table and an embed under a
///   paragraph. A new line is typed above them and the pending layout pass is run, as the
///   display cycle would: the table's and the embed's views must already be on their lines, not
///   a run-loop turn later (`BITCHECK overlaylag:`, the distance of each view from its line).
/// - `-BitShow blockviews` on a `-BitSeed YES` store: a page with an embed, a table and a second
///   embed. A new table and a new embed are typed above them, then removed again (undo): every
///   block that was there must keep the very view it had, showing what it showed, as tall as
///   the line it sits on (`BITCHECK blockviews:`).
/// - `-BitShow layoutrepair[:off] -BitPage long`: the 20,000-word note, laid out whole. A change
///   from elsewhere is applied that touches a line near the top and one near the end (so the
///   lines between are restyled, most of them off screen). Then the page is scrolled top to
///   bottom: its height must not change on the way (`BITCHECK layoutrepair:`). `:off` is the
///   same without the repair, for the count before.
extension LaunchHooks {
    static func showRender(_ what: String, in wc: MainWindowController) -> Bool {
        switch what {
        case "reveal", "reveal:long", "reveal:short", "reveal:keys", "reveal:small":
            Task { @MainActor in await RevealCheck.run(wc, variant: what.split(separator: ":").dropFirst().first.map(String.init)) }
        case "embedswitch":
            Task { @MainActor in await EmbedSwitchCheck.run(wc) }
        case "blockheights":
            Task { @MainActor in await BlockHeightsCheck.run(wc) }
        case "decode":
            Task { @MainActor in await DecodeCheck.run(wc) }
        case "decode:scroll":
            Task { @MainActor in await DecodeCheck.runScroll(wc) }
        case "overlaylag":
            Task { @MainActor in await OverlayLagCheck.run(wc) }
        case "blockviews":
            Task { @MainActor in await BlockViewsCheck.run(wc) }
        case "layoutrepair", "layoutrepair:off":
            Task { @MainActor in await LayoutRepairCheck.run(wc, repairs: what == "layoutrepair") }
        default: return false
        }
        return true
    }
}

@MainActor
enum RenderChecks {
    static let names: Set<String> = ["reveal", "reveal:long", "reveal:short", "reveal:keys", "reveal:small", "embedswitch", "blockheights", "decode", "decode:scroll", "overlaylag", "blockviews", "layoutrepair", "layoutrepair:off"]

    /// Lets layout and display run for a while, as the run loop would.
    static func settle(_ wc: MainWindowController, _ ms: Int = 400) async { await pause(ms) }

    /// Waits on the main queue's clock. A caution for checks with `-BitDelayImages`: every late
    /// image holds a thread of the concurrency pool while it waits, and with as many of them
    /// as the pool has threads no task comes back from any wait until they are done (measured
    /// with ten: a 0.9 s wait returned after 4.03 s, while the main thread itself never
    /// stalled). So such a check keeps to a handful of images.
    static func pause(_ ms: Int) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms)) { c.resume() }
        }
    }

    /// Before a check resizes the window: the frame it leaves must not be saved. A scratch
    /// launch shares the app's defaults, and the next window of the owner's own bit would open
    /// at the check's size.
    static func forgetFrame(_ wc: MainWindowController) {
        wc.window?.setFrameAutosaveName("")
    }

    static func finish(_ wc: MainWindowController) {
        if LaunchOptions.current.quitAfterSnapshot { LaunchHooks.quitAfterSnapshot() }
    }

    /// An in-process click (down, then up) on the text at `p` (the text view's coordinates).
    static func click(_ tv: BitTextView, at p: NSPoint) async {
        guard let window = tv.window else { return }
        let wp = tv.convert(p, to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: wp, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        guard let down = event(.leftMouseDown), let up = event(.leftMouseUp) else { return }
        // The text view tracks the mouse until the up arrives: queue it first.
        NSApp.postEvent(up, atStart: false)
        tv.checkActsAsMouse = true
        tv.mouseDown(with: down)
        tv.checkActsAsMouse = false
        await pause(80)
    }

    /// The views AppKit shows the text in (macOS 27: a content view holding one view per
    /// fragment in the viewport), by their class names: there is no public way to ask.
    struct Surfaces: CustomStringConvertible {
        /// The content view's height (it should be the text view's).
        var contentHeight: CGFloat = 0
        /// Each fragment's view: its place in the text view, and whether it has anything to show.
        var fragments: [(minY: CGFloat, maxY: CGFloat, drawn: Bool)] = []
        var empty: Int { fragments.filter { !$0.drawn }.count }
        var description: String {
            "content \(Int(contentHeight)), \(fragments.count) fragment views, \(empty) empty"
                + (empty > 0 ? " (" + fragments.filter { !$0.drawn }.map { "\(Int($0.minY)) to \(Int($0.maxY))" }.joined(separator: ", ") + ")" : "")
        }
    }

    static func surfaces(of tv: BitTextView) -> Surfaces {
        var out = Surfaces()
        for sub in tv.subviews where String(describing: type(of: sub)) == "_NSTextContentView" {
            out.contentHeight = sub.frame.height
            for element in sub.subviews where !element.isHidden {
                let f = element.convert(element.bounds, to: tv)
                // Shown: it has its drawing (a sublayer) and the content view doesn't clip it away.
                out.fragments.append((f.minY, f.maxY, (element.layer?.sublayers?.count ?? 0) > 0 && f.minY < sub.frame.maxY))
            }
        }
        out.fragments.sort { $0.minY < $1.minY }
        return out
    }

    /// Whether the text is all there: the view is as tall as its text, the viewport reaches the
    /// last line the scroll view shows, and every fragment's view on screen has something drawn.
    static func reaches(_ tv: BitTextView) -> Bool {
        let r = tv.layoutReport
        // What the text needs: the last fragment's bottom when the viewport reaches it (the usage
        // bounds can stay at an older, larger height after text was removed).
        let needed = (r.viewportEnd >= r.length ? r.lastFragmentMaxY : r.usageMaxY) + 2 * tv.textContainerInset.height
        let clip = tv.enclosingScrollView.map { tv.convert($0.contentView.bounds, from: $0.contentView) } ?? tv.bounds
        let viewportReaches = r.viewportEnd >= r.length || r.lastFragmentMaxY + tv.textContainerOrigin.y >= min(clip.maxY, needed) - 1
        let s = surfaces(of: tv)
        // A table's or an embed's reserved line draws nothing itself (a view lies over it), and
        // AppKit leaves its fragment view empty while it runs past the window's bottom: not a blank.
        var reserved: [CGRect] = []
        if let storage = tv.textStorage {
            storage.enumerateAttribute(NSAttributedString.Key("bit.table"), in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                guard value as? String == "t", let f = tv.lineFrame(at: range.location) else { return }
                reserved.append(f.offsetBy(dx: 0, dy: tv.textContainerOrigin.y).insetBy(dx: -4000, dy: -20))
            }
        }
        let drawn = !s.fragments.contains { f in
            !f.drawn && f.maxY > clip.minY && f.minY < clip.maxY && !reserved.contains { $0.minY <= f.minY && f.maxY <= $0.maxY }
        }
        return r.frameHeight >= needed - 1 && viewportReaches && drawn && (s.fragments.isEmpty || s.contentHeight >= min(r.frameHeight, clip.maxY) - 1)
    }
}

@MainActor
enum RevealCheck {
    static func run(_ wc: MainWindowController, variant: String?) async {
        // The demo's page (`-BitDemo YES` with photos), or the same page made here from drawn photos.
        var found = App.store.summaries().first(where: { $0.title == "Photos and files" })?.id
        if found == nil {
            var images: [String] = []
            for p in SamplePhotos.make().prefix(4) { if let l = try? await App.store.addBlob(p.data, mime: p.mime, name: p.name) { images.append(l) } }
            let pdf = try? await App.store.addBlob(Data("%PDF-1.4\n%%EOF\n".utf8), mime: "application/pdf", name: "Notes.pdf")
            if images.count == 4, let pdf {
                let body = "# Photos and files\nPaste or drop images (on iPhone: the photo button above the keyboard). One image shows at its own shape:\n\(images[0])\n"
                    + "Images on consecutive lines make a gallery:\n\(images[1])\n\(images[2])\n\(images[3])\n"
                    + "Other files, like this PDF, show as a chip. Click or tap any of them for Quick Look.\n\(pdf)\n"
                found = try? await App.store.createPage(body: body).id
            }
        }
        guard var page = found else {
            benchLog("BITCHECK reveal: couldn’t make “Photos and files”")
            return RenderChecks.finish(wc)
        }
        if variant == "long", let body = App.store.page(page)?.body {
            let filler = String(repeating: "A line of filler under the page, so the page is taller than the window.\n", count: 60)
            let title = "Photos and files, long"
            if let made = App.store.summaries().first(where: { $0.title == title })?.id { page = made }
            else if let made = try? await App.store.createPage(body: body.replacingOccurrences(of: "# Photos and files", with: "# " + title) + filler) { page = made.id }
        }
        if variant == "small", let body = App.store.page(page)?.body {
            // The single image at 360 pt: the whole page is shorter than the window, drawn or as source.
            let title = "Photos and files, small"
            if let made = App.store.summaries().first(where: { $0.title == title })?.id { page = made }
            else if let r = body.range(of: "]("),
                    let made = try? await App.store.createPage(body: body.replacingCharacters(in: r, with: "|360](").replacingOccurrences(of: "# Photos and files", with: "# " + title)) {
                page = made.id
            }
        }
        RenderChecks.forgetFrame(wc)
        if variant == "short", let w = wc.window {
            w.setContentSize(NSSize(width: w.contentLayoutRect.width, height: 420))
        }
        wc.open(page)
        await RenderChecks.settle(wc, 1800)
        let tv = wc.editor.textView
        let text = tv.string as NSString
        let image = text.range(of: "\n![")
        let lines = text.components(separatedBy: "\n")
        guard image.location != NSNotFound, lines.count > 3 else { benchLog("BITCHECK reveal: no image line"); return RenderChecks.finish(wc) }
        let imageLine = image.location + 1
        let imageEnd = text.lineRange(for: NSRange(location: imageLine, length: 0)).upperBound - 1
        // The blocks under the image: the gallery's text line, the gallery, the chip's text line and the chip.
        var below: [(String, Int)] = []
        var at = imageEnd + 1
        for name in ["gallery text", "gallery", "skip", "skip", "chip text", "chip"] where at < text.length {
            if name != "skip" { below.append((name, at)) }
            at = text.lineRange(for: NSRange(location: at, length: 0)).upperBound
        }
        // Where to click away: the middle of the first paragraph's first line (above the image, so it never moves).
        let firstParagraph = (lines[0] as NSString).length + 1
        let away = tv.rect(for: NSRange(location: firstParagraph + 4, length: 1)).map { NSPoint(x: $0.midX, y: $0.midY) }

        func log(_ step: String) -> Bool {
            let r = tv.layoutReport
            let ok = RenderChecks.reaches(tv)
            let window = wc.editor.scrollView.contentView.bounds.height
            let places = below.map { name, at in "\(name) \(tv.lineFrame(at: at).map { "\(Int($0.minY))+\(Int($0.height))" } ?? "none")" }.joined(separator: ", ")
            benchLog("BITCHECK reveal: \(step): \(r), window \(Int(window)); \(places); \(RenderChecks.surfaces(of: tv)) \(ok ? "ok" : "BLANK")")
            return ok
        }
        var failures = 0
        if !log("open") { failures += 1 }
        let openHeight = tv.frame.height
        tv.window?.makeFirstResponder(tv)
        if variant == "keys" {
            tv.setSelectedRange(NSRange(location: imageEnd, length: 0))
        } else if let f = tv.lineFrame(at: imageLine) {
            // A click in the image, as the owner did (straight to the text view: no gesture recognizer, so no Quick Look).
            await RenderChecks.click(tv, at: NSPoint(x: tv.textContainerOrigin.x + 120, y: tv.textContainerOrigin.y + f.minY + 150))
            benchLog("BITCHECK reveal: clicked the image, caret at \(tv.selectedRange().location) (the image's line is \(imageLine) to \(imageEnd))")
        }
        await RenderChecks.settle(wc, 700)
        if !log("revealed") { failures += 1 }
        // Its source shows and the image stays, under it: the page grew by the source's line, no more.
        let source = (tv.string as NSString).substring(with: NSRange(location: imageLine, length: imageEnd - imageLine))
        let grew = tv.frame.height - openHeight
        let kept = tv.attachmentSources().first.flatMap { tv.attachmentRect($0) }
        // (A blob's source is long: it can wrap to a second or third line.)
        let keptOK = kept != nil && grew > 0 && grew < 80
        if !keptOK { failures += 1 }
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path.replacingOccurrences(of: ".png", with: "-source.png")) }
        benchLog("BITCHECK reveal: with the caret on its line (\(source.prefix(18))…): the image is \(kept.map { "drawn at \(Int($0.minY)) to \(Int($0.maxY))" } ?? "not drawn"), the page \(Int(grew)) pt taller \(keptOK ? "ok" : "WRONG")")
        if variant == "keys" || away == nil {
            tv.setSelectedRange(NSRange(location: firstParagraph + 4, length: 0))
        } else if let away {
            await RenderChecks.click(tv, at: away)
        }
        await RenderChecks.settle(wc, 700)
        if !log("hidden") { failures += 1 }
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path) }
        // What a resize of the window does to it (it should change nothing).
        if let w = wc.window {
            var f = w.frame
            f.size.height += 4
            w.setFrame(f, display: true)
            await RenderChecks.settle(wc, 500)
            if !log("after a 4 pt resize") { failures += 1 }
            if let path = LaunchOptions.current.snapshot { LaunchHooks.snapshot(w, to: path.replacingOccurrences(of: ".png", with: "-resized.png")) }
        }
        benchLog("BITCHECK reveal: \(failures == 0 ? "PASS" : "FAIL \(failures)")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum EmbedSwitchCheck {
    static func run(_ wc: MainWindowController) async {
        let title = "Two embeds"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            guard let shelf = App.store.summaries().first(where: { $0.kind == .collection })?.id else {
                benchLog("BITCHECK embedswitch: no collection (-BitSeed YES)")
                return RenderChecks.finish(wc)
            }
            page = try? await App.store.createPage(body: "# \(title)\nThe first:\n\(CollectionEmbed.markdown(collection: shelf, view: "gallery"))\n"
                                                   + "Between the two.\n\(CollectionEmbed.markdown(collection: shelf, view: "table"))\nAfter both.\n").id
        }
        guard let page else { return RenderChecks.finish(wc) }
        RenderChecks.forgetFrame(wc)
        wc.open(page)
        await RenderChecks.settle(wc, 1800)
        let tv = wc.editor.textView
        var failures = 0
        func place(_ needle: String) -> CGFloat? {
            let r = (tv.string as NSString).range(of: needle)
            return r.location == NSNotFound ? nil : tv.lineFrame(at: r.location).map { $0.minY + tv.textContainerOrigin.y }
        }
        func check(_ label: String) async {
            let panes = OverlayChecks.all(MacCollectionPane.self, in: tv).sorted { $0.frame.minY < $1.frame.minY }
            guard panes.count == 2, let between = place("Between the two."), let after = place("After both.") else {
                benchLog("BITCHECK embedswitch: \(label): panes \(panes.count)")
                failures += 1
                return
            }
            let first = panes[0], second = panes[1]
            let need = first.fittingHeight(width: first.frame.width)
            let ok = first.frame.maxY <= between + 0.5 && abs(first.frame.height - need) < 1 && second.frame.minY >= between
                && second.frame.maxY <= after + 0.5 && RenderChecks.reaches(tv)
            if !ok { failures += 1 }
            // Every line's frame, and the view the first block names (what an undo should change).
            let text = tv.string as NSString
            var frames: [String] = []
            var at = 0
            while at < text.length {
                let line = text.lineRange(for: NSRange(location: at, length: 0))
                frames.append(tv.lineFrame(at: at).map { "\(Int($0.minY))+\(String(format: "%.4g", $0.height))" } ?? "none")
                at = NSMaxRange(line)
            }
            let view = text.range(of: "view=").location == NSNotFound ? "?" : text.substring(with: text.lineRange(for: text.range(of: "view="))).components(separatedBy: "view=").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
            benchLog("BITCHECK embedswitch: \(label): text names \(view); lines \(frames.joined(separator: " "))")
            benchLog("BITCHECK embedswitch: \(label): first \(Int(first.frame.minY)) to \(Int(first.frame.maxY)), needs \(Int(need)), "
                     + "text at \(Int(between)); second \(Int(second.frame.minY)) to \(Int(second.frame.maxY)), text at \(Int(after)); "
                     + "\(tv.layoutReport); \(RenderChecks.surfaces(of: tv)) \(ok ? "ok" : "WRONG")")
            if !ok, let path = LaunchOptions.current.snapshot, let w = wc.window {
                LaunchHooks.snapshot(w, to: path.replacingOccurrences(of: ".png", with: "-\(label).png"))
            }
        }
        await check("start")
        for (n, view) in ["List", "Gallery", "Table", "Gallery", "List", "Calendar", "Gallery"].enumerated() {
            OverlayChecks.all(MacCollectionPane.self, in: tv).sorted { $0.frame.minY < $1.frame.minY }.first?.showView(titled: view)
            await RenderChecks.settle(wc, 700)
            await check("\(n + 1)-\(view.lowercased())")
        }
        // Undo and redo. (A check runs without events, so every switch above is one undo
        // group: undo goes back to the page as it opened, a gallery, and redo to the list.)
        OverlayChecks.all(MacCollectionPane.self, in: tv).sorted { $0.frame.minY < $1.frame.minY }.first?.showView(titled: "List")
        await RenderChecks.settle(wc, 700)
        await check("8-list")
        tv.undoManager?.undo()
        await RenderChecks.settle(wc, 700)
        await check("undo")
        tv.undoManager?.redo()
        await RenderChecks.settle(wc, 700)
        await check("redo")
        // A gallery's height depends on the width: narrow the window, then widen it again.
        OverlayChecks.all(MacCollectionPane.self, in: tv).sorted { $0.frame.minY < $1.frame.minY }.first?.showView(titled: "Gallery")
        await RenderChecks.settle(wc, 700)
        await check("9-gallery")
        if let w = wc.window {
            let frame = w.frame
            w.setFrame(NSRect(x: frame.minX, y: frame.minY, width: 760, height: frame.height), display: true)
            await RenderChecks.settle(wc, 700)
            await check("narrow")
            w.setFrame(frame, display: true)
            await RenderChecks.settle(wc, 700)
            await check("wide")
        }
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path) }
        benchLog("BITCHECK embedswitch: \(failures == 0 ? "PASS" : "FAIL \(failures)")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum BlockHeightsCheck {
    static func run(_ wc: MainWindowController) async {
        let title = "Block heights"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            var lines: [String] = []
            for p in SamplePhotos.make().prefix(4) { if let l = try? await App.store.addBlob(p.data, mime: p.mime, name: p.name) { lines.append(l) } }
            guard lines.count >= 4 else { benchLog("BITCHECK blockheights: no photos"); return RenderChecks.finish(wc) }
            // Small blocks: the whole page stays shorter than the window, where a late height change showed blank.
            var body = "# \(title)\nOne image:\n\(lines[0].replacingOccurrences(of: "](", with: "|240]("))\nAfter the image.\n"
            body += "$$\n\\sum_{i=1}^{n} i = \\frac{n(n+1)}{2}\n$$\nAfter the math.\n"
            if let shelf = App.store.summaries().first(where: { $0.kind == .collection })?.id {
                body += CollectionEmbed.markdown(collection: shelf, view: "table") + "\nAfter the embed.\n"
            }
            body += "The last line."
            page = try? await App.store.createPage(body: body).id
        }
        guard let page else { return RenderChecks.finish(wc) }
        wc.open(page)
        await RenderChecks.settle(wc, 2200)
        let tv = wc.editor.textView
        var failures = 0
        func check(_ step: String) {
            let ok = RenderChecks.reaches(tv)
            if !ok { failures += 1 }
            benchLog("BITCHECK blockheights: \(step): \(tv.layoutReport); \(RenderChecks.surfaces(of: tv)) \(ok ? "ok" : "BLANK")")
            if !ok, let path = LaunchOptions.current.snapshot, let w = wc.window {
                LaunchHooks.snapshot(w, to: path.replacingOccurrences(of: ".png", with: "-\(step.replacingOccurrences(of: " ", with: "-")).png"))
            }
        }
        check("open")
        tv.window?.makeFirstResponder(tv)
        let text = tv.string as NSString
        for (name, needle, offset) in [("image", "One image:\n!", 0), ("math", "$$\n\\sum", 0)] {
            let r = text.range(of: needle)
            guard r.location != NSNotFound else { continue }
            tv.setSelectedRange(NSRange(location: NSMaxRange(r) + offset, length: 0))
            await RenderChecks.settle(wc, 600)
            check("caret in the \(name)")
            tv.setSelectedRange(NSRange(location: 3, length: 0))
            await RenderChecks.settle(wc, 600)
            check("caret out of the \(name)")
        }
        // A first property: the grid's room opens under the title.
        try? await App.store.setProp(page, key: "Status", .select("Reading"))
        await RenderChecks.settle(wc, 900)
        check("a property added")
        // A long paste at the end, then its undo and redo.
        let end = (tv.string as NSString).length
        tv.setSelectedRange(NSRange(location: end, length: 0))
        tv.insertText(String(repeating: "\nA pasted line.", count: 30), replacementRange: NSRange(location: end, length: 0))
        await RenderChecks.settle(wc, 600)
        check("30 lines pasted")
        tv.undoManager?.undo()
        await RenderChecks.settle(wc, 600)
        check("undo")
        tv.undoManager?.redo()
        await RenderChecks.settle(wc, 600)
        check("redo")
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path) }
        benchLog("BITCHECK blockheights: \(failures == 0 ? "PASS" : "FAIL \(failures)")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum DecodeCheck {
    static func runScroll(_ wc: MainWindowController) async {
        let title = "Five photos"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            var body = "# \(title)\n"
            let photos = SamplePhotos.make()
            for k in 0..<5 where !photos.isEmpty {
                // Five different files from four pictures: a byte after the JPEG's end changes the hash, not the image.
                let p = photos[k % photos.count]
                guard let line = try? await App.store.addBlob(p.data + Data([UInt8(k)]), mime: p.mime, name: "Photo \(k + 1).jpg") else { continue }
                body += "Photo \(k + 1):\n\(line)\nText after photo \(k + 1).\n"
            }
            page = try? await App.store.createPage(body: body).id
        }
        guard let page else { return RenderChecks.finish(wc) }
        let delay = LaunchOptions.current.delayImages
        let opened = CACurrentMediaTime()
        func elapsed() -> String { String(format: "%.2f s", CACurrentMediaTime() - opened) }
        var arrivals: [Double] = []
        let observer = NotificationCenter.default.addObserver(forName: Attachments.didLoad, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { arrivals.append(CACurrentMediaTime() - opened) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        wc.open(page)
        let tv = wc.editor.textView
        let scroll = wc.editor.scrollView
        func scrollTo(_ y: CGFloat) {
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: min(maxY, max(0, y))))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        // Opened and laid out (the idle layout too): the page has its real height.
        await RenderChecks.settle(wc, 900)
        benchLog("BITCHECK decode:scroll: \(elapsed()) opened: page \(Int(scroll.documentView?.frame.height ?? 0)) pt, attachment draws \(BitTextView.drawCounts.attachments), skeletons \(BitTextView.skeletonLast.count), first photo is \(tv.attachmentSources().first.map { "\(Attachments.describe($0).kind)" } ?? "none")")
        // Down and back while everything is a skeleton, so every photo has drawn one.
        let height = scroll.documentView?.frame.height ?? 0
        for step in stride(from: CGFloat(0), through: height, by: 400) { scrollTo(step); await RenderChecks.settle(wc, 60) }
        scrollTo(0)
        await RenderChecks.settle(wc, 100)
        benchLog("BITCHECK decode:scroll: \(elapsed()) scrolled down and back: arrivals so far \(arrivals.count), attachment draws \(BitTextView.drawCounts.attachments), skeletons \(BitTextView.skeletonLast.count)")
        let start = (restyles: tv.stats.restyles, height: tv.frame.height, skeletons: BitTextView.skeletonLast.count)
        await RenderChecks.settle(wc, Int(delay * 1000) + 1500)
        let arrived = (restyles: tv.stats.restyles, height: tv.frame.height)
        benchLog("BITCHECK decode:scroll: \(elapsed()) arrivals at \(arrivals.map { String(format: "%.2f", $0) }.joined(separator: " "))")
        benchLog("BITCHECK decode:scroll: \(start.skeletons) photos drew a skeleton; after they arrived: restyles +\(arrived.restyles - start.restyles), page height \(Int(start.height)) to \(Int(arrived.height))")
        // Step down the page: what is on screen must be the photo.
        var stale = 0
        let sources = tv.attachmentSources()
        for step in stride(from: CGFloat(0), through: height, by: 300) {
            scrollTo(step)
            await RenderChecks.settle(wc, 150)
            let visible = tv.visibleRect
            let onScreen = sources.filter { tv.attachmentRect($0).map { $0.intersects(visible) } ?? false }
            let still = onScreen.filter { BitTextView.skeletonLast.contains($0) }
            stale += still.count
            if !still.isEmpty { benchLog("BITCHECK decode:scroll: at \(Int(step)): \(still.count) of \(onScreen.count) on screen still a skeleton") }
        }
        let ok = stale == 0 && arrived.restyles == start.restyles && abs(tv.frame.height - start.height) < 0.5 && RenderChecks.reaches(tv)
        benchLog("BITCHECK decode:scroll: stepping down: \(stale) stale, restyles +\(tv.stats.restyles - start.restyles), page height \(Int(tv.frame.height)), \(RenderChecks.surfaces(of: tv)) \(ok ? "PASS" : "FAIL")")
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path) }
        RenderChecks.finish(wc)
    }

    static func run(_ wc: MainWindowController) async {
        var found = App.store.summaries().first(where: { $0.title == "Photos and files" })?.id
        if found == nil {
            var images: [String] = []
            for p in SamplePhotos.make().prefix(4) { if let l = try? await App.store.addBlob(p.data, mime: p.mime, name: p.name) { images.append(l) } }
            if images.count == 4 {
                found = try? await App.store.createPage(body: "# Photos and files\nOne image shows at its own shape:\n\(images[0])\nA gallery:\n\(images[1])\n\(images[2])\n\(images[3])\nAnd a line of plain text after them, long enough to move the caret through.\n").id
            }
        }
        guard let page = found else { benchLog("BITCHECK decode: couldn’t make the page"); return RenderChecks.finish(wc) }
        let delay = LaunchOptions.current.delayImages
        wc.open(page)
        let tv = wc.editor.textView
        // Opened: the skeletons are up, nothing has arrived.
        await RenderChecks.settle(wc, 500)
        let start = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts, draws: BitTextView.drawCounts.attachments)
        benchLog("BITCHECK decode: opened (images \(delay) s late): restyles \(start.restyles), viewport layouts \(start.layouts), attachment draws \(start.draws)")
        // The arrivals and their fades.
        await RenderChecks.settle(wc, Int(delay * 1000) + 1200)
        let after = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts, draws: BitTextView.drawCounts.attachments)
        let fading = tv.attachmentSources().filter { Attachments.fadeFraction($0) < 1 }.count
        let arrivalsOK = after.restyles == start.restyles && after.layouts == start.layouts && after.draws > start.draws && fading == 0
        benchLog("BITCHECK decode: after the images arrived: restyles +\(after.restyles - start.restyles), viewport layouts +\(after.layouts - start.layouts), "
                 + "attachment draws +\(after.draws - start.draws), still fading \(fading) \(arrivalsOK ? "ok" : "WRONG")")
        if let path = LaunchOptions.current.snapshot, let w = wc.window { LaunchHooks.snapshot(w, to: path) }
        // The caret through plain text: nothing shows or hides, so nothing restyles.
        let text = tv.string as NSString
        let plain = text.range(of: "One image shows")
        var movesOK = true
        if plain.location != NSNotFound {
            tv.window?.makeFirstResponder(tv)
            tv.setSelectedRange(NSRange(location: plain.location + 2, length: 0))
            await RenderChecks.settle(wc, 300)
            let before = (restyles: tv.stats.restyles, layouts: tv.viewportLayouts)
            for k in 0..<200 { tv.setSelectedRange(NSRange(location: plain.location + 2 + (k % 20), length: 0)) }
            await RenderChecks.settle(wc, 300)
            movesOK = tv.stats.restyles == before.restyles
            benchLog("BITCHECK decode: 200 caret moves in plain text: restyles +\(tv.stats.restyles - before.restyles), viewport layouts +\(tv.viewportLayouts - before.layouts) \(movesOK ? "ok" : "WRONG")")
            // Onto the title (its `#` shows) and back: that one must restyle.
            let r0 = tv.stats.restyles
            tv.setSelectedRange(NSRange(location: 3, length: 0))
            await RenderChecks.settle(wc, 300)
            let revealed = tv.stats.restyles > r0
            if !revealed { movesOK = false }
            benchLog("BITCHECK decode: caret onto the title: restyles +\(tv.stats.restyles - r0) \(revealed ? "ok" : "WRONG")")
        }
        benchLog("BITCHECK decode: \(arrivalsOK && movesOK ? "PASS" : "FAIL")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum OverlayLagCheck {
    static func run(_ wc: MainWindowController) async {
        let title = "Overlay lag"
        var page = App.store.summaries().first { $0.title == title }?.id
        if page == nil {
            var body = "# \(title)\nA paragraph above the blocks.\n| A | B |\n| --- | --- |\n| 1 | 2 |\nBetween.\n"
            if let shelf = App.store.summaries().first(where: { $0.kind == .collection })?.id {
                body += CollectionEmbed.markdown(collection: shelf, view: "list") + "\n"
            }
            page = try? await App.store.createPage(body: body + "After.\n").id
        }
        guard let page else { return RenderChecks.finish(wc) }
        wc.open(page)
        await RenderChecks.settle(wc, 1500)
        let tv = wc.editor.textView
        tv.window?.makeFirstResponder(tv)
        /// How far each overlay view's top is from where its line says it should be.
        func lags() -> [(String, CGFloat)] {
            let text = tv.string as NSString
            var out: [(String, CGFloat)] = []
            let table = text.range(of: "| A |")
            if table.location != NSNotFound, let f = tv.lineFrame(at: table.location),
               let view = OverlayChecks.all(NSView.self, in: tv).first(where: { $0 is any CheckableTable }) {
                out.append(("table", view.frame.minY - (f.minY + tv.textContainerOrigin.y)))
            }
            let embed = text.range(of: "```bit-view")
            if embed.location != NSNotFound, let f = tv.lineFrame(at: embed.location), let pane = OverlayChecks.all(MacCollectionPane.self, in: tv).first {
                out.append(("embed", pane.frame.minY - (f.minY + tv.textContainerOrigin.y) - 6))
            }
            return out
        }
        func show(_ l: [(String, CGFloat)]) -> String { l.map { "\($0.0) \(Int($0.1.rounded())) pt" }.joined(separator: ", ") }
        benchLog("BITCHECK overlaylag: at rest: \(show(lags()))")
        var worst: CGFloat = 0
        for step in ["a new line above", "a second one", "both deleted"] {
            let at = (tv.string as NSString).range(of: "A paragraph above the blocks.")
            tv.setSelectedRange(NSRange(location: NSMaxRange(at), length: 0))
            if step == "both deleted" {
                tv.setSelectedRange(NSRange(location: NSMaxRange(at), length: 2))
                tv.insertText("", replacementRange: tv.selectedRange())
            } else {
                tv.insertText("\n", replacementRange: tv.selectedRange())
            }
            // The layout pass the display cycle runs before it draws this change.
            wc.window?.layoutIfNeeded()
            let now = lags()
            worst = max(worst, now.map { abs($0.1) }.max() ?? 0)
            await RenderChecks.settle(wc, 200)
            benchLog("BITCHECK overlaylag: \(step): in the frame that shows it: \(show(now)); a turn later: \(show(lags()))")
        }
        benchLog("BITCHECK overlaylag: \(worst < 0.5 ? "PASS" : "FAIL: a view was \(Int(worst.rounded())) pt off its line in the frame that showed the change")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum BlockViewsCheck {
    static func run(_ wc: MainWindowController) async {
        let title = "Block views"
        var page = App.store.summaries().first { $0.title == title }?.id
        guard let shelf = App.store.summaries().first(where: { $0.kind == .collection })?.id else {
            benchLog("BITCHECK blockviews: no collection (-BitSeed YES)")
            return RenderChecks.finish(wc)
        }
        if page == nil {
            let body = "# \(title)\nIntro.\n\(CollectionEmbed.markdown(collection: shelf, view: "gallery"))\nBetween.\n"
                + "| A | B |\n| --- | --- |\n| first | 2 |\nMore.\n\(CollectionEmbed.markdown(collection: shelf, view: "list"))\nAfter.\n"
            page = try? await App.store.createPage(body: body).id
        }
        guard let page else { return RenderChecks.finish(wc) }
        wc.open(page)
        await RenderChecks.settle(wc, 1800)
        let tv = wc.editor.textView
        tv.window?.makeFirstResponder(tv)
        /// Each overlay view, top to bottom: which object it is, what it shows, and how far its height is from its line's.
        func views() -> [(kind: String, object: ObjectIdentifier, shows: String, off: CGFloat)] {
            var out: [(String, ObjectIdentifier, String, CGFloat, CGFloat)] = []
            for pane in OverlayChecks.all(MacCollectionPane.self, in: tv) {
                out.append(("embed", ObjectIdentifier(pane), pane.fixedViewId ?? "?", pane.frame.height - pane.fittingHeight(width: pane.frame.width), pane.frame.minY))
            }
            for view in OverlayChecks.all(NSView.self, in: tv) {
                guard let table = view as? any CheckableTable else { continue }
                let first = (table.tableView.numberOfRows > 0 ? (table.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue : nil) ?? "?"
                out.append(("table", ObjectIdentifier(view), first, 0, view.frame.minY))
            }
            return out.sorted { $0.4 < $1.4 }.map { ($0.0, $0.1, $0.2, $0.3) }
        }
        func show(_ v: [(kind: String, object: ObjectIdentifier, shows: String, off: CGFloat)]) -> String {
            v.map { "\($0.kind) \($0.shows)\(abs($0.off) > 0.5 ? " (\(Int($0.off)) pt off)" : "")" }.joined(separator: ", ")
        }
        let before = views()
        benchLog("BITCHECK blockviews: at rest: \(show(before))")
        // A table and an embed typed in above them all.
        let at = (tv.string as NSString).range(of: "Intro.\n")
        let added = "| New | T |\n| --- | --- |\n| added | 9 |\nThen:\n\(CollectionEmbed.markdown(collection: shelf, view: "table"))\n"
        // (At that place by range: a caret set there is moved past the embed, as carets never rest in a block's hidden text.)
        tv.insertText(added, replacementRange: NSRange(location: NSMaxRange(at), length: 0))
        await RenderChecks.settle(wc, 900)
        let after = views()
        // The three that were there are the last three now: same objects, same contents.
        let kept = after.count == before.count + 2 && zip(after.suffix(before.count), before).allSatisfy { $0.object == $1.object && $0.shows == $1.shows && abs($0.off) < 0.5 }
        benchLog("BITCHECK blockviews: a table and an embed added above: \(show(after)); the earlier three kept their views \(kept ? "ok" : "WRONG")")
        // And taken out again.
        let r = (tv.string as NSString).range(of: added)
        if r.location != NSNotFound { tv.insertText("", replacementRange: r) }
        await RenderChecks.settle(wc, 900)
        let back = views()
        let restored = back.count == before.count && zip(back, before).allSatisfy { $0.object == $1.object && $0.shows == $1.shows && abs($0.off) < 0.5 }
        benchLog("BITCHECK blockviews: removed again: \(show(back)); the same views as at rest \(restored ? "ok" : "WRONG")")
        // A view switch keeps the pane too (the block's text is rewritten, not the block).
        let first = OverlayChecks.all(MacCollectionPane.self, in: tv).sorted { $0.frame.minY < $1.frame.minY }.first
        first?.showView(titled: "Table")
        await RenderChecks.settle(wc, 700)
        let switched = views()
        let same = switched.first.map { $0.object == before.first?.object && $0.shows == "table" && abs($0.off) < 0.5 } ?? false
        benchLog("BITCHECK blockviews: the first embed switched to its table: \(show(switched)); still its own pane \(same ? "ok" : "WRONG")")
        benchLog("BITCHECK blockviews: \(kept && restored && same && RenderChecks.reaches(tv) ? "PASS" : "FAIL")")
        RenderChecks.finish(wc)
    }
}

@MainActor
enum LayoutRepairCheck {
    static func run(_ wc: MainWindowController, repairs: Bool) async {
        FullLayoutScheduler.repairs = repairs
        let tv = wc.editor.textView
        let scroll = wc.editor.scrollView
        // The first whole-document layout.
        for _ in 0..<100 where !tv.fullLayout.isComplete { await RenderChecks.pause(100) }
        await RenderChecks.pause(300)
        let exact = tv.frame.height
        let text = tv.string as NSString
        guard text.length > 20_000 else { benchLog("BITCHECK layoutrepair: open the long note (-BitPage long)"); return RenderChecks.finish(wc) }
        // One letter changed near the top and one near the end: same lengths, same wrapping, so the true height is the same.
        func letter(near fraction: Double) -> Int? {
            var i = Int(Double(text.length) * fraction)
            while i + 2 < text.length {
                let a = text.character(at: i), b = text.character(at: i + 1), c = text.character(at: i + 2)
                if (97...122).contains(a), (97...122).contains(b), (97...122).contains(c) { return i + 1 }
                i += 1
            }
            return nil
        }
        guard let first = letter(near: 0.04), let second = letter(near: 0.96) else { return RenderChecks.finish(wc) }
        let changed = NSMutableString(string: text)
        for at in [first, second] {
            let ch = text.character(at: at)
            changed.replaceCharacters(in: NSRange(location: at, length: 1), with: String(UnicodeScalar(ch == 110 ? 117 : 110)!))   // n, or u for an n: the same width class
        }
        let restyles = tv.stats.restyledLines
        tv.applyExternalText(changed as String)
        await RenderChecks.pause(150)
        let rightAfter = tv.frame.height
        // Time for the repair (or for nothing, when it is off).
        await RenderChecks.pause(2500)
        let settled = tv.frame.height
        benchLog("BITCHECK layoutrepair: \(repairs ? "with" : "without") the repair: \(tv.stats.restyledLines - restyles) lines restyled by the change; "
                 + "height \(Int(exact)) before, \(Int(rightAfter)) right after, \(Int(settled)) settled; repairs done \(tv.fullLayout.repairsDone)")
        // Top to bottom, as the scroll bench does.
        let clip = scroll.contentView
        var changes = 0, largest: CGFloat = 0, last = tv.frame.height, y: CGFloat = 0
        while true {
            let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
            guard y < maxY else { break }
            y = min(maxY, y + 400)
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            wc.window?.layoutIfNeeded()
            wc.window?.displayIfNeeded()
            let h = tv.frame.height
            if abs(h - last) > 0.5 { changes += 1; largest = max(largest, abs(h - last)) }
            last = h
        }
        let ok = changes == 0 && abs(last - exact) < 1
        benchLog("BITCHECK layoutrepair: scrolled to the end: \(changes) height changes (largest \(Int(largest)) pt), height \(Int(last)) at the end against \(Int(exact)) \(ok ? "PASS" : "FAIL")")
        RenderChecks.finish(wc)
    }
}
