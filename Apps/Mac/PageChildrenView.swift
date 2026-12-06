import AppKit
import BitKit
import BitTextKit

/// A page's subpages under its text, as on iPhone: page rows (each page's
/// icon, its title in the body size, the editor's list indent; no bullet,
/// because nothing here can be typed in), each row
/// with a count of its own subpages and, when it has some, a disclosure
/// button that opens it in place. A row highlights under the pointer; a click
/// opens the page (⌥-click: the other pane, as in the sidebar); a right-click
/// shows the sidebar's page menu. A quiet last row adds a subpage. Nothing
/// shows for a page without subpages. The rows come from
/// `PageTree.subpages`, the iPhone's rule.
final class PageChildrenView: NSView {
    var onOpen: ((String) -> Void)?
    var onNewPage: ((String) -> Void)?
    var pageMenu: ((String) -> NSMenu?)?
    var onHeightChange: (() -> Void)?

    private var pageId: String?
    private var pages: [PageSummary] = []
    private var expanded = Set<String>()
    private var shown: [PageTree.SubpageRow] = []
    private var rows: [SubpageRowView] = []
    private let newRow = SubpageRowView()
    private(set) var bodySize: CGFloat = EditorTheme.mac.bodySize

    static let rowHeight: CGFloat = 30
    static let topPadding: CGFloat = 6

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        newRow.configureNew()
        newRow.onClick = { [weak self] in
            guard let self, let id = pageId else { return }
            onNewPage?(id)
        }
        addSubview(newRow)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var isEmpty: Bool { shown.isEmpty }
    var fittingHeight: CGFloat { isEmpty ? 0 : Self.topPadding + CGFloat(shown.count + 1) * Self.rowHeight }

    /// Another page: nothing open in place, no rows until its pages come.
    func show(pageId: String?) {
        guard pageId != self.pageId else { return }
        self.pageId = pageId
        expanded = []
        pages = []
        rebuild()
    }

    func update(_ pages: [PageSummary]) {
        self.pages = pages
        rebuild()
    }

    func setBodySize(_ size: CGFloat) {
        guard size != bodySize else { return }
        bodySize = size
        for r in rows + [newRow] { r.bodySize = size }
    }

    private func rebuild() {
        let list = pageId.map { PageTree.subpages(of: $0, in: pages, expanded: expanded) } ?? []
        guard list != shown else { return }
        let before = fittingHeight
        shown = list
        while rows.count < shown.count {
            let r = SubpageRowView()
            r.bodySize = bodySize
            r.onClick = { [weak self, unowned r] in if let id = r.pageId { self?.onOpen?(id) } }
            r.onToggle = { [weak self, unowned r] in if let id = r.pageId { self?.toggle(id) } }
            r.onMenu = { [weak self, unowned r] in r.pageId.flatMap { self?.pageMenu?($0) } }
            rows.append(r)
            addSubview(r)
        }
        for (i, r) in rows.enumerated() {
            guard i < shown.count else { r.isHidden = true; continue }
            let row = shown[i]
            r.isHidden = false
            r.configure(row, expanded: expanded.contains(row.summary.id))
        }
        newRow.isHidden = shown.isEmpty
        needsLayout = true
        if fittingHeight != before { onHeightChange?() }
    }

    /// What shows, for the launch checks: "Title (count)" per row, indented by depth.
    var report: String {
        shown.isEmpty ? "none" : shown.map { String(repeating: "  ", count: $0.depth) + $0.summary.displayTitle + ($0.count > 0 ? " (\($0.count))" : "") }
            .joined(separator: ", ") + " frame=\(frame.integral)"
    }

    func expandFirst() {
        if let id = shown.first(where: \.expandable)?.summary.id { toggle(id) }
    }

    private func toggle(_ id: String) {
        if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        rebuild()
    }

    override func layout() {
        super.layout()
        var y = Self.topPadding
        for (i, r) in rows.enumerated() where i < shown.count {
            r.frame = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
            y += Self.rowHeight
        }
        newRow.frame = NSRect(x: 0, y: y, width: bounds.width, height: Self.rowHeight)
    }
}

/// A row of the list: the page's icon (a plus on the New Page row), the title in
/// the body size, the count and the disclosure button at the trailing end,
/// as on iPhone. The pointer gets the arrow, as over every list laid on the
/// text.
final class SubpageRowView: NSView {
    private(set) var pageId: String?
    var onClick: (() -> Void)?
    var onToggle: (() -> Void)?
    var onMenu: (() -> NSMenu?)?
    var bodySize: CGFloat = EditorTheme.mac.bodySize {
        didSet { if bodySize != oldValue { applyFont(); needsLayout = true; needsDisplay = true } }
    }

    private let label = NSTextField(labelWithString: "")
    private let count = NSTextField(labelWithString: "")
    private let disclosure = NSButton()
    private let plus = NSImageView()
    private let icon = NSImageView()
    private var depth = 0
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.lineBreakMode = .byTruncatingTail
        label.cell?.truncatesLastVisibleLine = true
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        count.textColor = .tertiaryLabelColor
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(toggled(_:))
        plus.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        plus.contentTintColor = .tertiaryLabelColor
        plus.isHidden = true
        icon.imageScaling = .scaleNone
        for v in [label, count, plus, icon, disclosure] as [NSView] { addSubview(v) }
        applyFont()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func applyFont() {
        label.font = .systemFont(ofSize: bodySize)
        plus.symbolConfiguration = .init(pointSize: (bodySize * 0.75).rounded(), weight: .semibold)
        icon.symbolConfiguration = .init(pointSize: (bodySize * 0.9).rounded(), weight: .regular)
    }

    func configure(_ row: PageTree.SubpageRow, expanded: Bool) {
        pageId = row.summary.id
        depth = row.depth
        label.stringValue = row.summary.displayTitle
        label.textColor = row.summary.title.isEmpty ? .tertiaryLabelColor : .labelColor
        icon.image = NSImage(systemSymbolName: row.summary.symbol, accessibilityDescription: nil)
        icon.contentTintColor = row.summary.tint ?? .secondaryLabelColor
        count.stringValue = row.count > 0 ? "\(row.count)" : ""
        count.isHidden = row.count == 0
        disclosure.isHidden = !row.expandable
        disclosure.state = expanded ? .on : .off
        needsLayout = true
        needsDisplay = true
    }

    /// The last row: New Page, a plus where the icon goes.
    func configureNew() {
        pageId = nil
        icon.isHidden = true
        label.stringValue = "New Page"
        label.textColor = .tertiaryLabelColor
        plus.isHidden = false
        disclosure.isHidden = true
        count.isHidden = true
    }

    override func layout() {
        super.layout()
        let b = bounds
        let slot = EditorMetrics.bulletSlot(size: bodySize)
        let x = CGFloat(depth) * slot
        var right = b.width
        if !disclosure.isHidden {
            let size = disclosure.fittingSize
            disclosure.frame = NSRect(x: right - size.width, y: ((b.height - size.height) / 2).rounded(), width: size.width, height: size.height)
            right -= size.width + 6
        }
        if !count.isHidden {
            let size = count.fittingSize
            count.frame = NSRect(x: right - size.width, y: ((b.height - size.height) / 2).rounded(), width: size.width, height: size.height)
            right -= size.width + 8
        }
        let size = label.fittingSize
        let lx = x + slot
        label.frame = NSRect(x: lx, y: ((b.height - size.height) / 2).rounded(), width: max(0, right - lx), height: size.height)
        // The icon starts at the text's left edge; the title stands where a list item's text does.
        let iconWidth = min(slot - 4, (bodySize * 1.4).rounded())
        icon.frame = NSRect(x: x, y: 0, width: iconWidth, height: b.height)
        // The plus stands where a row's icon does.
        let plusWidth = bodySize * 0.6 + 2
        plus.frame = NSRect(x: (x + iconWidth / 2 - plusWidth / 2).rounded(), y: 0, width: plusWidth, height: b.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered || pressed else { return }
        (pressed ? NSColor.tertiarySystemFill : NSColor.quaternarySystemFill).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: -8, dy: 1), xRadius: 6, yRadius: 6).fill()
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { onMenu?() }

    @objc private func toggled(_ sender: NSButton) { onToggle?() }
}
