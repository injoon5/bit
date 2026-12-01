import AppKit
import BitKit
import BitTextKit

/// Link previews (M7-2): resting the pointer on a page link for half a
/// second shows a transient stock `NSPopover` with the page's start (its
/// title, properties and first lines, or from the heading a heading link
/// names), read-only and styled by the editor itself. Moving off the link
/// (and off the popover) closes it; a click still opens the page.
final class LinkPreviewController {
    private weak var textView: BitTextView?
    private var timer: Timer?
    private var popover: NSPopover?
    private var shown: HoveredLink?

    static let delay: TimeInterval = 0.5

    init(textView: BitTextView) {
        self.textView = textView
        textView.onHoverLink = { [weak self] link in self?.hover(link) }
    }

    private func hover(_ link: HoveredLink?) {
        timer?.invalidate()
        timer = nil
        guard let link else { closeSoon(); return }
        if link == shown, popover?.isShown == true { return }
        close()
        let timer = Timer(timeInterval: Self.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.show(link) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Shows a link's preview now (launch hooks; the hover waits `delay`).
    func preview(_ link: HoveredLink) { show(link, force: true) }

    private func show(_ link: HoveredLink, force: Bool = false) {
        guard let textView, force || (textView.window?.isKeyWindow == true && NSEvent.pressedMouseButtons == 0),
              let page = App.store.page(link.pageId) else { return }
        let properties = page.propertyRows(schema: App.store.schema(forRow: page.id)).compactMap { row -> (name: String, value: PropValue)? in
            guard let v = row.value, !v.isEmpty else { return nil }
            return (row.def.name, v)
        }
        let start = PageStart(body: page.body, properties: properties, heading: link.heading)
        let content = PagePreviewViewController(start: start, page: page)
        content.onExit = { [weak self] in self?.closeSoon() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = content
        popover.show(relativeTo: link.rect, of: textView, preferredEdge: .maxY)
        self.popover = popover
        shown = link
    }

    /// The pointer left the link: close, unless it went into the popover (it closes when it leaves that).
    private func closeSoon() {
        guard popover?.isShown == true else { shown = nil; return }
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let window = self.popover?.contentViewController?.view.window else { self?.close(); return }
                if !window.frame.contains(NSEvent.mouseLocation) { self.close() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func close() {
        timer?.invalidate()
        timer = nil
        popover?.close()
        popover = nil
        shown = nil
    }
}

/// The popover's content: the page's start in a read-only editor (the
/// editor's own styler, at a smaller size), its properties under the title.
final class PagePreviewViewController: NSViewController {
    private let start: PageStart
    private let page: Page
    var onExit: (() -> Void)?

    static let width: CGFloat = 400
    static let maxHeight: CGFloat = 340

    init(start: PageStart, page: Page) {
        self.start = start
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        var theme = EditorTheme(font: PageFont(rawValue: page.font ?? "") ?? .sfPro, width: .narrow, bodySize: 13, hangMargin: 0)
        theme.width = .narrow
        let text = BitTextView(theme: theme)
        text.automaticFullLayout = false
        text.isEditable = false
        text.isSelectable = false
        text.textContainerInset = NSSize(width: 16, height: 14)
        text.frame = NSRect(x: 0, y: 0, width: Self.width, height: 100)
        if !start.properties.isEmpty {
            let label = NSTextField(labelWithString: start.properties)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            text.titleAccessory = label
            text.titleAccessoryHeight = 18
        }
        text.load(start.markdown + (start.hasMore ? "\n…" : ""))
        let scroll = NSScrollView(frame: text.frame)
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        scroll.documentView = text
        // The text's height, once laid out (TextKit 2), up to the popover's limit.
        var height: CGFloat = 120
        if let tlm = text.textLayoutManager {
            text.setFrameSize(NSSize(width: Self.width, height: Self.maxHeight))
            tlm.ensureLayout(for: tlm.documentRange)
            // The last fragment's bottom, paragraph spacing included (usage bounds leave it out).
            var bottom: CGFloat = 0
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { f in
                bottom = max(bottom, f.layoutFragmentFrame.maxY)
                return true
            }
            height = max(bottom, tlm.usageBoundsForTextContainer.height) + text.textContainerInset.height * 2
        }
        let size = NSSize(width: Self.width, height: min(Self.maxHeight, max(60, height.rounded(.up))))
        text.frame.size = size
        scroll.frame.size = size
        let root = HoverExitView(frame: NSRect(origin: .zero, size: size))
        root.onExit = { [weak self] in self?.onExit?() }
        scroll.autoresizingMask = [.width, .height]
        // More page than the popover holds: its last lines blur and fade out, not a hard cut.
        if height > Self.maxHeight + 1 {
            let soft = SoftBottomView(frame: root.bounds)
            soft.autoresizingMask = [.width, .height]
            soft.addSubview(scroll)
            soft.follow(scroll)
            root.addSubview(soft)
        } else {
            root.addSubview(scroll)
        }
        view = root
        preferredContentSize = size
    }
}

/// Holds the preview's text where it is cut off: a progressive blur and a fade over its bottom
/// (`BottomBlur`), gone once the text is scrolled to its end.
private final class SoftBottomView: NSView {
    private weak var scroll: NSScrollView?
    private var soft = false
    private var laidOut = CGSize.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func follow(_ scroll: NSScrollView) {
        self.scroll = scroll
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    @objc private func scrolled() { update() }

    override func layout() {
        super.layout()
        update()
    }

    private func update() {
        guard let layer, let scroll, let document = scroll.documentView else { return }
        // Text left under the bottom edge.
        let more = document.frame.height - scroll.contentView.bounds.maxY > 1 || document.frame.height <= scroll.contentView.bounds.height + 1
        guard more != soft || laidOut != bounds.size else { return }
        soft = more
        laidOut = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if more {
            layer.filters = BottomBlur.filter(height: bounds.height, scale: window?.backingScaleFactor ?? 2, opaque: false).map { [$0] }
            layer.mask = BottomBlur.fadeMask(bounds: bounds, bottomIsZero: true)
        } else {
            layer.filters = nil
            layer.mask = nil
        }
        CATransaction.commit()
    }
}

/// Tells when the pointer leaves the popover.
private final class HoverExitView: NSView {
    var onExit: (() -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }
    override func mouseExited(with event: NSEvent) { onExit?() }
}
