#if os(macOS)
import AppKit
import BitKit

/// A collection's calendar view on the Mac (2-3, M5-7), drawn like
/// Calendar.app's month view: one view draws the whole grid (not a view per
/// day), so a month with 500 rows draws as fast as an empty one.
///
/// - Seven equal columns from the width, edges on whole pixels; hairlines
///   between columns and weeks; six full weeks, the days of the months
///   around in tertiary color, so the grid never changes height.
/// - Weekday names and day numbers right-aligned on the same edge of their
///   column; the day number sits top-trailing at one baseline; today is
///   a filled accent circle.
/// - Chips: one line, 11 pt medium, tinted by the row's icon color (else the
///   accent), 2 pt in from the cell; as many as fit, then "+N more".
///
/// A chip opens its row; "+N more" lists the day in a menu; double-clicking
/// a day's empty space adds a row dated that day.
final class CalendarGridView: NSView, CursorProviding {

    var grid = MonthGrid(year: 2026, month: 1, firstWeekday: 2) { didSet { if grid != oldValue { rebuildDays() } } }
    var firstWeekday = 2 { didSet { if firstWeekday != oldValue { rebuildDays() } } }
    var byDay: [String: [CollectionRow]] = [:] { didSet { needsDisplay = true } }
    var today = DailyNotes.today() { didSet { if today != oldValue { needsDisplay = true } } }
    /// `bit-view` blocks: shorter days, two chips.
    var compact = false { didSet { if compact != oldValue { needsDisplay = true } } }
    var onOpen: ((String) -> Void)?
    var onNew: ((String) -> Void)?

    /// The 42 days shown (six weeks), and whether each is in the month.
    private(set) var days: [(iso: String, inMonth: Bool)] = []
    private var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true } } }

    static let weeks = 6
    static let headerHeight: CGFloat = 22
    static let chipHeight: CGFloat = 16
    static let chipGap: CGFloat = 2
    static let dayTop: CGFloat = 24
    static let inset: CGFloat = 2
    /// Day numbers and weekday names end this far from their column's trailing edge.
    static let trailing: CGFloat = 7

    var chipsPerDay: Int { compact ? 2 : 3 }
    static func cellHeight(compact: Bool) -> CGFloat {
        // The day number, the chips, then a line for "+N more".
        dayTop + CGFloat(compact ? 2 : 3) * (chipHeight + chipGap) + 16
    }
    var cellHeight: CGFloat { Self.cellHeight(compact: compact) }

    static func height(compact: Bool) -> CGFloat { headerHeight + CGFloat(weeks) * cellHeight(compact: compact) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Calendar")
        rebuildDays()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Six weeks: the month's days with the days around it.
    private func rebuildDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = firstWeekday
        let lead = grid.cells.prefix { $0 == nil }.count
        let first = calendar.date(from: DateComponents(year: grid.year, month: grid.month, day: 1, hour: 12)) ?? Date()
        days = (0..<(Self.weeks * 7)).map { i in
            let d = calendar.date(byAdding: .day, value: i - lead, to: first) ?? first
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            let iso = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            return (iso, c.month == grid.month && c.year == grid.year)
        }
        needsDisplay = true
    }

    // MARK: - Geometry (whole pixels)

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// A column's leading edge, on a whole pixel.
    private func columnX(_ i: Int) -> CGFloat {
        ((CGFloat(i) * bounds.width / 7) * scale).rounded() / scale
    }

    private func cellIndex(at p: NSPoint) -> Int? {
        guard p.y >= Self.headerHeight, p.x >= 0, p.x < bounds.width else { return nil }
        let row = Int((p.y - Self.headerHeight) / cellHeight)
        guard row < Self.weeks else { return nil }
        var col = 6
        for c in 1...6 where p.x < columnX(c) { col = c - 1; break }
        return row * 7 + col
    }

    func cellRect(_ i: Int) -> CGRect {
        let col = i % 7, row = i / 7
        let x0 = columnX(col), x1 = columnX(col + 1)
        return CGRect(x: x0, y: Self.headerHeight + CGFloat(row) * cellHeight, width: x1 - x0, height: cellHeight)
    }

    func index(of iso: String) -> Int? { days.firstIndex { $0.iso == iso } }

    /// What a day shows: the chips (rows) and how many more there are.
    private func layoutDay(_ rows: [CollectionRow]) -> (chips: ArraySlice<CollectionRow>, more: Int) {
        if rows.count <= chipsPerDay { return (rows[...], 0) }
        return (rows.prefix(chipsPerDay), rows.count - chipsPerDay)
    }

    func chipRect(_ cell: CGRect, _ n: Int) -> CGRect {
        CGRect(x: cell.minX + Self.inset + 1, y: cell.minY + Self.dayTop + CGFloat(n) * (Self.chipHeight + Self.chipGap),
               width: cell.width - 2 * Self.inset - 1, height: Self.chipHeight)
    }

    private func moreRect(_ cell: CGRect) -> CGRect {
        CGRect(x: cell.minX + Self.inset + 1, y: cell.minY + Self.dayTop + CGFloat(chipsPerDay) * (Self.chipHeight + Self.chipGap),
               width: cell.width - 2 * Self.inset - 1, height: 14)
    }

    enum Hit: Equatable { case chip(String), more(String), day(String), none }

    func hit(at p: NSPoint) -> Hit {
        guard let i = cellIndex(at: p), i < days.count else { return .none }
        let iso = days[i].iso
        let cell = cellRect(i)
        let (chips, more) = layoutDay(byDay[iso] ?? [])
        for (n, row) in chips.enumerated() where chipRect(cell, n).contains(p) { return .chip(row.id) }
        if more > 0, moreRect(cell).contains(p) { return .more(iso) }
        return .day(iso)
    }

    // MARK: - Drawing

    private static let weekdayFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    private static let dayFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    private static let todayFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private static let chipFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    private static let moreFont = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    private static let truncating: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return p
    }()

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let hair = 1 / scale

        // Weekday names, right-aligned on the day numbers' edge.
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        let symbols = calendar.shortWeekdaySymbols
        for col in 0..<7 {
            let name = symbols[(col + firstWeekday - 1) % 7]
            let s = NSAttributedString(string: name, attributes: [.font: Self.weekdayFont, .foregroundColor: NSColor.secondaryLabelColor])
            let size = s.size()
            s.draw(at: CGPoint(x: columnX(col + 1) - Self.trailing - size.width, y: (Self.headerHeight - size.height) / 2 - 1))
        }

        // Hovered day: a quiet fill under everything.
        if let h = hovered {
            NSColor.quaternarySystemFill.setFill()
            cellRect(h).insetBy(dx: 0, dy: 0).fill()
        }

        // Hairlines: under the weekday names, between weeks, between columns.
        NSColor.separatorColor.setFill()
        CGRect(x: 0, y: Self.headerHeight - hair, width: w, height: hair).fill()
        for r in 1..<Self.weeks {
            CGRect(x: 0, y: Self.headerHeight + CGFloat(r) * cellHeight - hair, width: w, height: hair).fill()
        }
        let gridBottom = Self.headerHeight + CGFloat(Self.weeks) * cellHeight
        for c in 1..<7 {
            CGRect(x: columnX(c), y: Self.headerHeight, width: hair, height: gridBottom - Self.headerHeight).fill()
        }

        for (i, day) in days.enumerated() {
            let cell = cellRect(i)
            guard cell.intersects(dirtyRect) else { continue }
            drawDay(day.iso, inMonth: day.inMonth, in: cell)
        }
    }

    private func drawDay(_ iso: String, inMonth: Bool, in cell: CGRect) {
        let number = String(Int(iso.suffix(2)) ?? 0)
        let isToday = iso == today
        let s = NSAttributedString(string: number, attributes: [
            .font: isToday ? Self.todayFont : Self.dayFont,
            .foregroundColor: isToday ? NSColor.white : inMonth ? NSColor.labelColor : NSColor.tertiaryLabelColor,
        ])
        let size = s.size()
        // Top-trailing, one baseline for every day.
        let right = cell.maxX - Self.trailing
        let midY = cell.minY + 12
        if isToday {
            NSColor.controlAccentColor.setFill()
            let d: CGFloat = 20
            let cx = right - size.width / 2
            NSBezierPath(ovalIn: CGRect(x: cx - d / 2, y: midY - d / 2, width: d, height: d)).fill()
        }
        s.draw(at: CGPoint(x: right - size.width, y: midY - size.height / 2))

        let (chips, more) = layoutDay(byDay[iso] ?? [])
        for (n, row) in chips.enumerated() { drawChip(row, in: chipRect(cell, n), dimmed: !inMonth) }
        if more > 0 {
            let m = NSAttributedString(string: "+\(more) more", attributes: [.font: Self.moreFont, .foregroundColor: NSColor.secondaryLabelColor])
            m.draw(with: moreRect(cell).insetBy(dx: 5, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawChip(_ row: CollectionRow, in r: CGRect, dimmed: Bool) {
        let tint = row.iconColor.flatMap(NSColor.bitIcon) ?? .controlAccentColor
        tint.withAlphaComponent(dimmed ? 0.08 : 0.15).setFill()
        NSBezierPath(roundedRect: r, xRadius: 3.5, yRadius: 3.5).fill()
        let color: NSColor = dimmed || row.title.isEmpty ? .secondaryLabelColor : .labelColor
        let title = NSAttributedString(string: row.displayTitle, attributes: [
            .font: Self.chipFont, .foregroundColor: color, .paragraphStyle: Self.truncating,
        ])
        let textHeight = ceil(Self.chipFont.ascender - Self.chipFont.descender + Self.chipFont.leading)
        title.draw(with: CGRect(x: r.minX + 5, y: r.minY + ((r.height - textHeight) / 2).rounded(), width: r.width - 8, height: textHeight),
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

    override func mouseMoved(with event: NSEvent) { hovered = cellIndex(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hovered = nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        switch hit(at: p) {
        case .chip(let id): onOpen?(id)
        case .more(let iso): showMore(iso)
        case .day(let iso): if event.clickCount == 2 { onNew?(iso) }
        case .none: break
        }
    }

    /// Every row of a day, in a stock menu under "+N more".
    private func showMore(_ iso: String) {
        guard let i = index(of: iso) else { return }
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
#endif
