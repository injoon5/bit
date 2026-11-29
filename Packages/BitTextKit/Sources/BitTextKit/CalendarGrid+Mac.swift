#if os(macOS)
import AppKit
import BitKit

/// A collection's calendar view on the Mac (2-3, M5-7): one drawn month grid
/// (weekday header, a cell per day with its number, up to three row chips and
/// "N more"), not a view per day, so a month with 500 rows draws as fast as an
/// empty one. A chip opens its row; "N more" lists the day's rows in a menu;
/// double-clicking a day, or the + that shows in its corner on hover, adds a
/// row dated that day.
final class CalendarGridView: NSView, CursorProviding {

    var grid = MonthGrid(year: 2026, month: 1, firstWeekday: 2) { didSet { if grid != oldValue { invalidate() } } }
    var firstWeekday = 2 { didSet { if firstWeekday != oldValue { invalidate() } } }
    var byDay: [String: [CollectionRow]] = [:] { didSet { needsDisplay = true; window?.invalidateCursorRects(for: self) } }
    var today = DailyNotes.today() { didSet { if today != oldValue { needsDisplay = true } } }
    /// `bit-view` blocks: shorter days, two chips.
    var compact = false { didSet { if compact != oldValue { invalidate() } } }
    var onOpen: ((String) -> Void)?
    var onNew: ((String) -> Void)?

    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }

    static let headerHeight: CGFloat = 24
    static let chipHeight: CGFloat = 18
    static let chipGap: CGFloat = 2
    static let dayTop: CGFloat = 24

    var chipsPerDay: Int { compact ? 2 : 3 }
    static func cellHeight(compact: Bool) -> CGFloat {
        // The day number, the chips, then a line for "N more".
        dayTop + CGFloat(compact ? 2 : 3) * (chipHeight + chipGap) + 18
    }
    var cellHeight: CGFloat { Self.cellHeight(compact: compact) }
    var weeks: Int { (grid.cells.count + 6) / 7 }

    static func height(_ grid: MonthGrid, compact: Bool) -> CGFloat {
        headerHeight + CGFloat((grid.cells.count + 6) / 7) * cellHeight(compact: compact)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Calendar")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func invalidate() {
        needsDisplay = true
        invalidateIntrinsicContentSize()
    }

    // MARK: - Geometry

    private var columnWidth: CGFloat { bounds.width / 7 }

    /// The cell index (into `grid.cells`, past its end for the last week's blanks) at a point.
    private func cellIndex(at p: NSPoint) -> Int? {
        guard p.y >= Self.headerHeight, p.x >= 0, p.x < bounds.width else { return nil }
        let row = Int((p.y - Self.headerHeight) / cellHeight)
        let col = min(6, Int(p.x / columnWidth))
        guard row < weeks else { return nil }
        return row * 7 + col
    }

    private func cellRect(_ i: Int) -> CGRect {
        let col = i % 7, row = i / 7
        let x0 = (CGFloat(col) * columnWidth).rounded(), x1 = (CGFloat(col + 1) * columnWidth).rounded()
        return CGRect(x: x0, y: Self.headerHeight + CGFloat(row) * cellHeight, width: x1 - x0, height: cellHeight)
    }

    private func iso(_ i: Int) -> String? { i < grid.cells.count ? grid.cells[i] : nil }

    /// What a day shows: the chips (rows) and how many more there are.
    private func layoutDay(_ rows: [CollectionRow]) -> (chips: ArraySlice<CollectionRow>, more: Int) {
        if rows.count <= chipsPerDay { return (rows[...], 0) }
        return (rows.prefix(chipsPerDay), rows.count - chipsPerDay)
    }

    private func chipRect(_ cell: CGRect, _ n: Int) -> CGRect {
        CGRect(x: cell.minX + 4, y: cell.minY + Self.dayTop + CGFloat(n) * (Self.chipHeight + Self.chipGap),
               width: cell.width - 8, height: Self.chipHeight)
    }

    private func moreRect(_ cell: CGRect) -> CGRect {
        CGRect(x: cell.minX + 4, y: cell.minY + Self.dayTop + CGFloat(chipsPerDay) * (Self.chipHeight + Self.chipGap),
               width: cell.width - 8, height: 16)
    }

    private func plusRect(_ cell: CGRect) -> CGRect {
        CGRect(x: cell.maxX - 24, y: cell.minY + 2, width: 22, height: 20)
    }

    enum Hit: Equatable { case chip(String), more(String), plus(String), day(String), none }

    func hit(at p: NSPoint) -> Hit {
        guard let i = cellIndex(at: p), let iso = iso(i) else { return .none }
        let cell = cellRect(i)
        if hovered == i, plusRect(cell).contains(p) { return .plus(iso) }
        let (chips, more) = layoutDay(byDay[iso] ?? [])
        for (n, row) in chips.enumerated() where chipRect(cell, n).contains(p) { return .chip(row.id) }
        if more > 0, moreRect(cell).insetBy(dx: 0, dy: -1).contains(p) { return .more(iso) }
        return .day(iso)
    }

    // MARK: - Drawing

    private static let weekdayFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    private static let dayFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    private static let todayFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    private static let chipFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    private static let truncating: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let line = NSColor.separatorColor
        let scale = window?.backingScaleFactor ?? 2
        let hair = 1 / scale

        // Weekday header.
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        let symbols = calendar.shortWeekdaySymbols
        for col in 0..<7 {
            let name = symbols[(col + firstWeekday - 1) % 7]
            let s = NSAttributedString(string: name, attributes: [.font: Self.weekdayFont, .foregroundColor: NSColor.secondaryLabelColor])
            let r = cellRect(col)
            s.draw(at: CGPoint(x: r.minX + 6, y: (Self.headerHeight - s.size().height) / 2))
        }
        line.setFill()
        CGRect(x: 0, y: Self.headerHeight - hair, width: w, height: hair).fill()

        let total = weeks * 7
        for i in 0..<total {
            let cell = cellRect(i)
            guard cell.intersects(dirtyRect) else { continue }
            // Hairlines between days.
            line.setFill()
            if i % 7 != 0 { CGRect(x: cell.minX, y: cell.minY, width: hair, height: cell.height).fill() }
            if i / 7 < weeks - 1 { CGRect(x: cell.minX, y: cell.maxY - hair, width: cell.width, height: hair).fill() }
            guard let iso = iso(i) else {
                NSColor.quaternarySystemFill.withAlphaComponent(0.35).setFill()
                cell.insetBy(dx: i % 7 == 0 ? 0 : hair, dy: 0).insetBy(dx: 0, dy: hair).fill()
                continue
            }
            drawDay(iso, in: cell, hovered: hovered == i)
        }
    }

    private func drawDay(_ iso: String, in cell: CGRect, hovered: Bool) {
        let day = String(Int(iso.suffix(2)) ?? 0)
        let isToday = iso == today
        let s = NSAttributedString(string: day, attributes: [
            .font: isToday ? Self.todayFont : Self.dayFont,
            .foregroundColor: isToday ? NSColor.white : NSColor.labelColor,
        ])
        let size = s.size()
        let numberCenter = CGPoint(x: cell.minX + 6 + max(size.width, 10) / 2 + 2, y: cell.minY + 12)
        if isToday {
            NSColor.controlAccentColor.setFill()
            let d = max(20, size.width + 10)
            NSBezierPath(ovalIn: CGRect(x: numberCenter.x - d / 2, y: numberCenter.y - 10, width: d, height: 20)).fill()
        }
        s.draw(at: CGPoint(x: numberCenter.x - size.width / 2, y: numberCenter.y - size.height / 2))

        let (chips, more) = layoutDay(byDay[iso] ?? [])
        for (n, row) in chips.enumerated() { drawChip(row, in: chipRect(cell, n)) }
        if more > 0 {
            let m = NSAttributedString(string: "\(more) more", attributes: [.font: Self.chipFont, .foregroundColor: NSColor.secondaryLabelColor])
            m.draw(with: moreRect(cell).insetBy(dx: 6, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if hovered {
            let p = plusRect(cell)
            if let image = NSImage(systemSymbolName: "plus", accessibilityDescription: "New Page")?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) {
                let tinted = image.tinted(.secondaryLabelColor)
                let r = CGRect(x: p.midX - tinted.size.width / 2, y: p.midY - tinted.size.height / 2, width: tinted.size.width, height: tinted.size.height)
                tinted.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
    }

    private func drawChip(_ row: CollectionRow, in r: CGRect) {
        let tint = row.iconColor.flatMap(NSColor.bitIcon)
        (tint?.withAlphaComponent(0.2) ?? NSColor.quaternarySystemFill).setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        if let tint {
            tint.setFill()
            NSBezierPath(roundedRect: CGRect(x: r.minX, y: r.minY, width: 3, height: r.height), xRadius: 1.5, yRadius: 1.5).fill()
        }
        let title = NSAttributedString(string: row.displayTitle, attributes: [
            .font: Self.chipFont,
            .foregroundColor: row.title.isEmpty ? NSColor.tertiaryLabelColor : NSColor.labelColor,
            .paragraphStyle: Self.truncating,
        ])
        let textHeight = ceil(Self.chipFont.ascender - Self.chipFont.descender)
        title.draw(with: CGRect(x: r.minX + 6, y: r.minY + (r.height - textHeight) / 2, width: r.width - 10, height: textHeight),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    // MARK: - Mouse

    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        hovered = cellIndex(at: p).flatMap { iso($0) != nil ? $0 : nil }
    }

    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch hit(at: p) {
        case .chip(let id): onOpen?(id)
        case .plus(let iso): onNew?(iso)
        case .more(let iso): showMore(iso, at: p)
        case .day(let iso): if event.clickCount == 2 { onNew?(iso) }
        case .none: break
        }
    }

    /// Every row of a day, in a stock menu under "N more".
    private func showMore(_ iso: String, at p: NSPoint) {
        guard let i = grid.cells.firstIndex(of: iso) else { return }
        let menu = NSMenu()
        for row in byDay[iso] ?? [] {
            let id = row.id
            let item = MenuClosure.item(row.displayTitle) { [weak self] in self?.onOpen?(id) }
            item.image = NSImage(systemSymbolName: row.icon ?? "doc.text", accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(MenuClosure.item("New Page") { [weak self] in self?.onNew?(iso) })
        let r = moreRect(cellRect(i))
        menu.popUp(positioning: nil, at: CGPoint(x: r.minX, y: r.maxY + 2), in: self)
    }

    func cursor(at point: NSPoint) -> NSCursor? { .arrow }
}

extension NSImage {
    /// A template symbol drawn in one color (for views that draw it themselves).
    func tinted(_ color: NSColor) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            self.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}
#endif
