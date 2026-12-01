import AppKit
import BitKit
@_spi(Checks) import BitTextKit

/// What a test launch does on the Mac (screenshots, self-checks, exports,
/// benchmarks), decided in one place from `LaunchOptions`. Every flag is in
/// tools/README.md. Runs on scratch stores only (`-BitDatabase`).
enum LaunchHooks {
    private static var options: LaunchOptions { .current }

    /// The one thing a launch does once the first window is up. When several
    /// flags are given, the first case here wins.
    enum Action {
        /// `-BitShow cursors|hits`: the overlay self-checks, logged.
        case overlayCheck(String)
        /// `-BitShow propreorder|addproperty [-BitSnapshot <png>]`: the properties grid mid-drag, or
        /// the Add Property sheet with a name completing (the sheet is drawn to `<png>-sheet.png`).
        case properties(String, snapshot: String?)
        /// `-BitSnapshot <png> [-BitShow …] [-BitCaretAfter … [-BitSelectThrough …]] [-BitScrollFraction f]`.
        case snapshot(String, show: String?)
        /// `-BitShow …` alone: opened for a real screenshot from outside (tools/macshot.sh).
        case show(String)
        /// `-BitCaretAfter …` or `-BitScrollFraction f` alone: the page placed there for a real screenshot.
        case place
        case exportMarkdown(String)
        case exportPDF(String)
        case bench(Set<String>)
    }

    static var action: Action? {
        let o = options
        if let what = o.show, what == "cursors" || what == "hits" { return .overlayCheck(what) }
        if let what = o.show, what == "propreorder" || what == "addproperty" { return .properties(what, snapshot: o.snapshot) }
        // The rendering checks take their own snapshots, when they are done.
        if let what = o.show, RenderChecks.names.contains(what) { return .show(what) }
        if let path = o.snapshot { return .snapshot(path, show: o.show) }
        if let what = o.show { return .show(what) }
        if o.caretAfter != nil || o.scrollFraction > 0 { return .place }
        if let path = o.exportMarkdown { return .exportMarkdown(path) }
        if let path = o.exportPDF { return .exportPDF(path) }
        if !o.bench.isEmpty { return .bench(o.bench) }
        return nil
    }

    /// `-BitTripTextKit1 YES`, before anything else: touching `layoutManager`
    /// must be caught (asserts in Debug). Logs, then quits. True when it ran.
    static func runTextKit1TripTest() -> Bool {
        guard options.tripTextKit1 else { return false }
        let wc = AppDelegate.shared.newWindow(nil)
        let tv = wc.editor.textView
        benchLog("before: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
        _ = tv.layoutManager
        benchLog("after: textKit2=\(tv.textLayoutManager != nil) fallbacks=\(BitTextView.fallbackCount)")
        NSApp.terminate(nil)
        return true
    }

    /// Every new window, before its first page: `-BitFont` for pages without their own.
    static func configure(_ wc: MainWindowController) {
        if let font = options.font { wc.editor.setFont(font) }
    }

    /// After launch, with the first window up.
    static func run(_ wc: MainWindowController) {
        if options.startsSync, let arg = options.sharePage { LaunchShare.run(arg) }
        // Real-input tests: this editor's own input source (e.g. 2-Set Korean),
        // without touching the system's.
        if let source = options.inputSource {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                wc.window?.makeFirstResponder(wc.editor.textView)
                wc.editor.textView.inputContext?.selectedKeyboardInputSource = source
                benchLog("input source \(wc.editor.textView.inputContext?.selectedKeyboardInputSource ?? "nil")")
            }
        }
        guard let action else { return }
        Task { @MainActor in
            switch action {
            case .overlayCheck(let what):
                try? await Task.sleep(for: .milliseconds(1500))
                guard let window = wc.window else { return }
                let lines = what == "cursors" ? OverlayChecks.cursorReport(in: window) : await OverlayChecks.hitReport(in: window)
                for line in lines { benchLog("\(what): \(line)") }

            case .properties(let what, let path):
                try? await Task.sleep(for: .milliseconds(1200))
                guard let window = wc.window, let content = window.contentView,
                      let grid = OverlayChecks.all(MacPropertiesView.self, in: content).first else {
                    benchLog("no properties grid")
                    if options.quitAfterSnapshot { quitAfterSnapshot() }
                    return
                }
                grid.showForScreenshot(what)
                try? await Task.sleep(for: .milliseconds(900))
                guard let path else { return }
                if what == "addproperty", let sheet = window.attachedSheet {
                    let popup = OverlayChecks.all(NSPopUpButton.self, in: sheet.contentView ?? NSView()).first
                    benchLog("addproperty: type preset to \(popup?.titleOfSelectedItem ?? "none")")
                    snapshot(sheet, to: path.replacingOccurrences(of: ".png", with: "-sheet.png"))
                }
                snapshot(window, to: path)
                if options.quitAfterSnapshot { quitAfterSnapshot() }

            case .snapshot(let path, let what):
                try? await Task.sleep(for: .milliseconds(900))
                if let caret = options.caretAfter { placeCaret(in: wc.editor, after: caret, selectingThrough: options.selectThrough) }
                if let what { show(what, in: wc) }
                scrollToFraction(wc)
                try? await Task.sleep(for: .milliseconds(900))
                // `-BitShow settings:<pane>` draws the Settings window instead.
                let target = what?.hasPrefix("settings:") == true ? AppDelegate.shared.settingsWindowController?.window : wc.window
                if let window = target { snapshot(window, to: path) }
                // A sheet over it (Revert To's diff) goes to `<png>-sheet.png`.
                if let sheet = target?.attachedSheet { snapshot(sheet, to: path.replacingOccurrences(of: ".png", with: "-sheet.png")) }
                // A popover or panel over it (the filter editor, Open Quickly) goes to `<png>-popover.png`.
                for w in NSApp.windows where w.isVisible && w !== target && w !== AppDelegate.shared.settingsWindowController?.window
                    && (w is NSPanel || String(describing: type(of: w)).contains("Popover")) {
                    snapshot(w, to: path.replacingOccurrences(of: ".png", with: "-popover.png"))
                }
                if let w = AppDelegate.shared.settingsWindowController?.window, target === w {
                    benchLog("settings window \(w.frame) content \(w.contentLayoutRect) preferred \(w.contentViewController?.preferredContentSize ?? .zero)")
                }
                if options.quitAfterSnapshot { quitAfterSnapshot() }

            case .show(let what):
                try? await Task.sleep(for: .milliseconds(900))
                show(what, in: wc)

            case .place:
                try? await Task.sleep(for: .milliseconds(900))
                if let caret = options.caretAfter { placeCaret(in: wc.editor, after: caret, selectingThrough: options.selectThrough) }
                scrollToFraction(wc)

            case .exportMarkdown(let path):
                do {
                    let zip = try await Export.zip(rootId: nil, name: "bit-export")
                    try? FileManager.default.removeItem(atPath: path)
                    try FileManager.default.copyItem(at: zip, to: URL(fileURLWithPath: path))
                    benchLog("markdown export \(path)")
                } catch { benchLog("markdown export failed: \(error)") }
                NSApp.terminate(nil)

            case .exportPDF(let path):
                await SamplePDFs.export(to: path, template: options.template, font: options.font ?? .newYork)
                NSApp.terminate(nil)

            case .bench(let which):
                await MacBench(window: wc).run(which)
                if options.quitAfterBench { NSApp.terminate(nil) }
            }
        }
    }

    /// `-BitScrollFraction f`: the page scrolled that far down.
    private static func scrollToFraction(_ wc: MainWindowController) {
        let fraction = options.scrollFraction
        guard fraction > 0 else { return }
        let sv = wc.editor.scrollView
        let maxY = (sv.documentView?.frame.height ?? 0) - sv.contentView.bounds.height
        sv.contentView.scroll(to: NSPoint(x: 0, y: maxY * fraction))
        sv.reflectScrolledClipView(sv.contentView)
    }

    // MARK: - -BitShow

    /// `-BitShow settings|quickopen|icon|trash|newpage|emptycaret|spelling|images|print|export|tabletest|completion`.
    static func show(_ what: String, in wc: MainWindowController) {
        let editor = wc.editor
        switch what {
        case "settings": wc.showPageSettings(nil)
        case _ where what.hasPrefix("settings:"):
            AppDelegate.shared.showSettings(nil)
            if let pane = SettingsPane(rawValue: String(what.dropFirst("settings:".count))) {
                AppDelegate.shared.settingsWindowController?.show(pane, animate: false)
            }
        case "findbar":
            // The find bar over the editor's container view (the text isn't the scroll view's document).
            let item = NSMenuItem(title: "Find", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "")
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            wc.window?.makeFirstResponder(editor.textView)
            editor.textView.performTextFinderAction(item)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                benchLog("findbar visible \(editor.scrollView.isFindBarVisible) bar \(editor.scrollView.findBarView?.frame ?? .zero) clip \(editor.scrollView.contentView.frame)")
            }
        case "sidebarend":
            // The sidebar scrolled to its last row: is it clear of the New Page bar?
            wc.sidebar.outlineView.scrollRowToVisible(wc.sidebar.outlineView.numberOfRows - 1)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                let o = wc.sidebar.outlineView
                let last = o.convert(o.rect(ofRow: o.numberOfRows - 1), to: nil)
                let clip = o.enclosingScrollView.map { $0.convert($0.bounds, to: nil) } ?? .zero
                benchLog("sidebar last row \(last) scroll view \(clip) insets \(o.enclosingScrollView?.contentInsets.bottom ?? -1)")
            }
        case "designcheck":
            Task { @MainActor in await DesignChecks.run(wc) }
        case "sidebarmenu":
            // The sidebar's right-click menu for the first page row, logged (menus can't be drawn).
            if let id = wc.pageId { benchLog("sidebar menu: \(wc.sidebar.menuTitles(for: id))") }
        case "menus":
            for item in wc.window?.toolbar?.items ?? [] {
                let subs = (item as? NSToolbarItemGroup)?.subitems.map { "\($0.label)(\($0.toolTip ?? ""))" }.joined(separator: " ") ?? ""
                benchLog("toolbar \(item.itemIdentifier.rawValue): \(item.label) tip=\(item.toolTip ?? "-") hidden=\(item.isHidden) \(subs)")
            }
            NSApp.mainMenu?.update()
            for top in NSApp.mainMenu?.items ?? [] {
                guard let m = top.submenu else { continue }
                m.delegate?.menuNeedsUpdate?(m)
                m.update()
                benchLog("menu \(top.title): " + m.items.map { $0.isSeparatorItem ? "|" : $0.title + ($0.keyEquivalent.isEmpty ? "" : "[\(Self.keyName($0))]") + ($0.isEnabled ? "" : "(off)") + ($0.state == .on ? "✓" : "") }.joined(separator: ", "))
            }
        case "quickopen": QuickOpenController.shared.show(for: wc, query: options.query ?? "")
        case "quicksave": quickSaveCheck(wc)
        case _ where what.hasPrefix("view:"):
            // M6-1: the open collection shows the view with this name.
            wc.editor.collectionPaneForMenus?.showView(titled: String(what.dropFirst(5)))
        case "filters", _ where what.hasPrefix("filters:"):
            // M6-3: the open collection's filter editor (`filters:<view>`: that view's).
            let pane = wc.editor.collectionPaneForMenus
            if what.hasPrefix("filters:") { pane?.showView(titled: String(what.dropFirst(8))) }
            pane?.showFilters()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                for line in pane?.filterEditor?.report() ?? ["no editor"] { benchLog("filters: \(line)") }
            }
        case "collectionbar":
            // M6-1: the switcher and the bar as laid out (segmented controls don't draw in -BitSnapshot).
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard let pane = wc.editor.collectionPaneForMenus else { benchLog("collectionbar: no pane"); return }
                for line in pane.barReport() { benchLog("collectionbar: \(line)") }
            }
        case "template":
            // M6-4: the open collection's row template, opened like a page.
            if let id = wc.pageId, let t = App.store.rowTemplate(of: id) { wc.open(t.id) }
        case "icon": if let pageId = wc.pageId { wc.sidebar.showIconPicker(for: pageId) }
        case "trash":
            // Scratch stores only (-BitSeed): put two sample pages in the Trash first.
            Task { @MainActor in
                for title in [SampleDocuments.Titles.typography, SampleDocuments.Titles.appKitNotes] {
                    if let s = App.store.summaries().first(where: { $0.title == title }) { try? await App.store.trash(s.id) }
                }
                AppDelegate.shared.showTrash(nil)
            }
        case "newpage":
            wc.newPage(nil)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                var actual = NSRange()
                let r = editor.textView.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actual)
                benchLog("empty page caret rect \(r) font \(String(describing: editor.textView.typingAttributes[.font]))")
            }
        case "emptycaret":
            // M2-30 check: the caret on a blank line, and whether AppKit resets
            // the insertion indicator's frame later (blink, layout, typing).
            placeCaret(in: editor, after: options.caretAfter ?? SampleDocuments.caretAfter)
            Task { @MainActor in
                let tv = editor.textView
                @MainActor func log(_ label: String) {
                    func find(_ v: NSView) -> NSView? {
                        if v is NSTextInsertionIndicator { return v }
                        for s in v.subviews { if let f = find(s) { return f } }
                        return nil
                    }
                    let ind = tv.window?.contentView.flatMap(find)
                    benchLog("emptycaret \(label): key \(tv.window?.isKeyWindow ?? false) indicator \(ind.map { "\($0.frame) in \(type(of: $0.superview!)) (tv? \($0.superview === tv))" } ?? "none") sel \(tv.selectedRange().location) emptyH \(tv.emptyLineCaretHeight(at: tv.selectedRange().location) ?? -1)")
                }
                // The blank line after the first paragraph.
                tv.moveRight(nil)
                for t in [100, 400, 900, 1500, 2500] {
                    try? await Task.sleep(for: .milliseconds(t == 100 ? 100 : 400))
                    log("\(t) ms")
                }
                tv.insertText("x", replacementRange: tv.selectedRange())
                try? await Task.sleep(for: .milliseconds(200)); log("after typing x")
                tv.deleteBackward(nil)
                try? await Task.sleep(for: .milliseconds(200)); log("after delete")
                try? await Task.sleep(for: .milliseconds(1500)); log("idle 1.5 s")
            }
        case "spelling":
            // M3-1 check: bit's Korean marks next to system spelling, and the right-click menu.
            editor.focusEnd()
            let tv = editor.textView
            tv.insertText("\n몇일 걸려요? 내일 할께요. 이건 할수있다. 선생님들께 드렸다. Teh typo.", replacementRange: tv.selectedRange())
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                benchLog("spelling stats \(KoreanCheckStats.shared.summary)")
                let text = tv.string as NSString
                for word in ["몇일", "할께요", "할수있"] {
                    let r = text.range(of: word)
                    guard let rect = tv.rect(for: NSRange(location: r.location + 1, length: 0)), let window = tv.window else {
                        benchLog("spelling: no rect for \(word) at \(r)"); continue
                    }
                    let p = tv.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
                    let e = NSEvent.mouseEvent(with: .rightMouseDown, location: p, modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    let titles = tv.menu(for: e)?.items.prefix(9).map { $0.isSeparatorItem ? "—" : "\($0.title)[\($0.action.map(NSStringFromSelector) ?? "-")]" } ?? []
                    benchLog("spelling menu at \(word): \(titles)")
                }
            }
        case "images":
            // M3 check: one image alone, then three as a gallery, then a PDF chip (files from -BitImages <dir>).
            Task { @MainActor in
                guard let dir = options.images,
                      let files = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil)
                        .filter({ ["png", "jpg", "pdf"].contains($0.pathExtension) }).sorted(by: { $0.path < $1.path }) else { return }
                let lines = await AttachmentServices.lines(forFiles: Array(files.filter { $0.pathExtension != "pdf" }.prefix(4))
                                                                + files.filter { $0.pathExtension == "pdf" }.prefix(1))
                let tv = editor.textView
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).range(of: "\n").location, length: 0))
                tv.insertAttachmentLines(Array(lines.prefix(1)))
                tv.insertText("\nA gallery of three:", replacementRange: tv.selectedRange())
                tv.insertAttachmentLines(Array(lines.dropFirst().prefix(3)))
                tv.insertText("\nAnd a PDF:", replacementRange: tv.selectedRange())
                tv.insertAttachmentLines(Array(lines.suffix(1)))
                wc.window?.makeFirstResponder(nil)
            }
        case "print": editor.printPage(nil)
        case "export": editor.exportPDF(nil)
        case "tabletest":
            Task { @MainActor in await TableSelfTest.run(in: editor.textView) { benchLog($0) } }
        case "completion":
            editor.focusEnd()
            editor.textView.insertText(options.query ?? "\n[[wr", replacementRange: editor.textView.selectedRange())
        default: if !showM7(what, in: wc), !showM9(what, in: wc), !showRendA(what, in: wc), !showRender(what, in: wc), !showDesign(what, in: wc) { _ = showParity(what, in: wc) }
        }
    }

    /// The caret after `needle`, or a selection from there through the end of `through`.
    static func placeCaret(in editor: EditorViewController, after needle: String, selectingThrough through: String? = nil) {
        let textView = editor.textView
        let text = textView.string as NSString
        let r = text.range(of: needle)
        guard r.location != NSNotFound else { return }
        editor.view.window?.makeFirstResponder(textView)
        var end = NSMaxRange(r)
        if let through {
            let t = text.range(of: through, range: NSRange(location: end, length: text.length - end))
            if t.location != NSNotFound { end = NSMaxRange(t) }
        }
        textView.setSelectedRange(NSRange(location: NSMaxRange(r), length: end - NSMaxRange(r)))
        textView.scrollRangeToVisible(textView.selectedRange())
    }

    // MARK: - Snapshot

    /// Draws a window into a PNG (`-BitSnapshot`; screencapture needs Screen Recording permission).
    private static func keyName(_ item: NSMenuItem) -> String {
        let m = item.keyEquivalentModifierMask
        var s = ""
        if m.contains(.control) { s += "⌃" }
        if m.contains(.option) { s += "⌥" }
        if m.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased() { s += "⇧" }
        if m.contains(.command) { s += "⌘" }
        return s + (item.keyEquivalent == MenuKeys.delete ? "⌫" : item.keyEquivalent.uppercased())
    }

    static func snapshot(_ window: NSWindow, to path: String) {
        // With `-BitSnapshotChrome YES`, the window's frame view: title bar and toolbar too.
        guard let root = options.snapshotChrome ? (window.contentView?.superview ?? window.contentView) : window.contentView else { return }
        // On macOS 27 layer contents live in the window server, so neither
        // cacheDisplay nor CALayer.render see them. The print path draws every
        // view (TextKit 2 included, no fallback since macOS 15) into a PDF.
        let pdf = root.dataWithPDF(inside: root.bounds)
        guard let rep = NSPDFImageRep(data: pdf) else { return }
        let scale: CGFloat = 2
        let size = root.bounds.size
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            NSColor.windowBackgroundColor.setFill()
            NSRect(origin: .zero, size: size).fill()
            rep.draw(in: NSRect(origin: .zero, size: size))
        }
        NSGraphicsContext.restoreGraphicsState()
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("BITSNAPSHOT \(path)")
    }
}

extension LaunchHooks {
    /// `-BitQuitAfterSnapshot` (M9-7): quits even with a sheet or a modal panel
    /// up, which would otherwise hold `terminate` (a scratch instance left
    /// running). Sheets end, a modal session stops, then quit; if anything
    /// still holds on, the process exits two seconds later (nothing to save
    /// on a scratch store that isn't already saved).
    @MainActor static func quitAfterSnapshot() {
        PageSession.saveAll()
        for window in NSApp.windows {
            while let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        if NSApp.modalWindow != nil { NSApp.abortModal() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { exit(0) }
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }
}
