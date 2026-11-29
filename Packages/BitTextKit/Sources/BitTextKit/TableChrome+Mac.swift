#if os(macOS)
import AppKit
import BitKit

// The chrome the Mac's tables share (pipe tables and collection tables):
// the quiet header, the booktabs rules and the hover "+" buttons.

/// The header: no fill, no bezels; text drawn by `QuietHeaderCell`, the rules by `RulesView`.
final class QuietHeaderView: NSTableHeaderView {
    var sort: PipeTable.Sort?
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
            let gap = TableLook.chevronGap
            let x = alignment == .right ? textRect.minX : textRect.maxX - size.width
            image.draw(in: CGRect(x: x, y: (cellFrame.midY - size.height / 2).rounded(), width: size.width, height: size.height))
            if alignment == .right { textRect.origin.x += size.width + gap }
            textRect.size.width -= size.width + gap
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
        let w = contentWidth
        let scale = window?.backingScaleFactor ?? 2
        let hair = 1 / scale
        TableLook.firmRule.setFill()
        CGRect(x: 0, y: 0, width: w, height: TableLook.firmRuleWidth).fill()
        CGRect(x: 0, y: rowHeight * CGFloat(rows + 1), width: w, height: TableLook.firmRuleWidth).fill()
        TableLook.headerRule.setFill()
        CGRect(x: 0, y: rowHeight - hair, width: w, height: max(hair, TableLook.headerRuleWidth)).fill()
        NSColor.separatorColor.setFill()
        for r in 1..<max(1, rows) {
            CGRect(x: 0, y: rowHeight * CGFloat(r + 1) - hair, width: w, height: hair).fill()
        }
    }
}

/// A small borderless "+" (or "+ New Row") that appears on hover; `help`
/// is its tooltip and what VoiceOver reads.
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
