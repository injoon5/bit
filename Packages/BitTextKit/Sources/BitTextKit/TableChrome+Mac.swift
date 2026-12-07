#if os(macOS)
import AppKit
import BitKit

// The chrome the Mac's tables share (pipe tables and collection tables):
// the quiet header, the booktabs rules and the hover "+" buttons.

/// The header: no fill, no bezels; text drawn by `QuietHeaderCell`, the rules by `RulesView`.
final class QuietHeaderView: NSTableHeaderView {
    var sort: PipeTable.Sort?
    /// The context menu for a right-click on a column's header (nil: the stock behaviour).
    var onMenu: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let c = column(at: convert(event.locationInWindow, from: nil))
        if let onMenu, c >= 0 { return onMenu(c) }
        return super.menu(for: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        for (i, column) in table.tableColumns.enumerated() {
            let rect = headerRect(ofColumn: i)
            guard rect.intersects(dirtyRect), let cell = column.headerCell as? QuietHeaderCell else { continue }
            cell.sortIndicator = sort?.column == i ? TableLook.chevron(descending: sort!.descending) : nil
            cell.draw(withFrame: rect, in: self)
        }
    }
}

final class QuietHeaderCell: NSTableHeaderCell {
    var sortIndicator: String?
    /// The first column of a collection table starts on the rules' edge.
    var leadingInset: CGFloat?

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        let padding = (cellFrame.height * 0.28).rounded()
        var textRect = cellFrame.insetBy(dx: padding, dy: 0)
        if let leadingInset { textRect.size.width += textRect.minX - cellFrame.minX - leadingInset; textRect.origin.x = cellFrame.minX + leadingInset }
        if let symbol = sortIndicator, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: TableLook.chevronPointSize, weight: .semibold)
                .applying(.init(paletteColors: [.secondaryLabelColor]))) {
            let size = image.size
            let place = TableLook.chevronLayout(text: textRect, chevron: size, rightAligned: alignment == .right)
            image.draw(in: CGRect(x: place.chevronX, y: (cellFrame.midY - size.height / 2).rounded(), width: size.width, height: size.height))
            textRect = place.text
        }
        let text = attributedStringValue
        let h = text.size().height
        text.draw(with: CGRect(x: textRect.minX, y: cellFrame.midY - h / 2, width: textRect.width, height: h),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// The rules (`TableLook`) under a table view.
final class RulesView: NSView {
    var rowHeight: CGFloat = 28
    var rows = 0
    var contentWidth: CGFloat = 0
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let rules = TableLook.rules(rows: rows, rowHeight: rowHeight, width: contentWidth, hair: 1 / (window?.backingScaleFactor ?? 2))
        TableLook.firmRule.setFill()
        rules.firm.forEach { $0.fill() }
        TableLook.headerRule.setFill()
        rules.header.fill()
        NSColor.separatorColor.setFill()
        rules.between.forEach { $0.fill() }
    }
}

/// A small borderless "+" (or "+ New Row") that appears on hover.
final class HoverButton: NSButton {
    convenience init(symbol: String, title: String? = nil, help: String) {
        self.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium))
        self.title = title ?? ""
        imagePosition = title == nil ? .imageOnly : .imageLeading
        isBordered = false
        font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        contentTintColor = .tertiaryLabelColor
        toolTip = help
        setAccessibilityLabel(help)
    }
}
#endif
