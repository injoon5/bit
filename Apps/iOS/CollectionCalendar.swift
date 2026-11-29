import UIKit
import BitKit

/// A collection's calendar view on iPhone (2-3, M5-7), in the manner of
/// Calendar's month view (your note: better alignment and design):
///
/// - One column model for everything: seven equal columns inside the system
///   margins, pixel-rounded once. The weekday letters center on their
///   columns; the month title starts on the first column's leading edge; the
///   chevrons (and Today, off the current month) end on the last column's.
/// - Always six full weeks (the neighbouring months' days in the tertiary
///   color), so the grid never changes height between months.
/// - Hairlines between week rows only. The day number sits at the same spot
///   in every cell; today is a filled accent circle, the chosen day a quiet fill.
/// - A day's rows are compact chips under the number (the row's icon color,
///   else the accent), two at most, then "+N".
/// - Swipe or the chevrons for another month (a crossfade, nothing moves).
final class CalendarMonthCell: UICollectionViewCell {
    static let id = "calendar"
    var onPick: ((String) -> Void)?
    var onMonth: ((Int) -> Void)?
    var onToday: (() -> Void)?

    private let title = UILabel()
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let today = UIButton(type: .system)
    private var weekdays: [UILabel] = []
    private let grid = UIView()
    private var days: [CalendarDayView] = []
    private var rules: [UIView] = []
    private let dayTitle = UILabel()

    static let headerHeight: CGFloat = 44
    static let weekdayHeight: CGFloat = 22
    static let rowHeight: CGFloat = 74
    static let dayTitleHeight: CGFloat = 40
    static var height: CGFloat { headerHeight + weekdayHeight + 6 * rowHeight + dayTitleHeight }

    override init(frame: CGRect) {
        super.init(frame: frame)
        preservesSuperviewLayoutMargins = true
        contentView.preservesSuperviewLayoutMargins = true
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.accessibilityTraits = .header
        for (b, name, label, delta) in [(previousButton, "chevron.left", "Previous month", -1), (nextButton, "chevron.right", "Next month", 1)] {
            var c = UIButton.Configuration.plain()
            c.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
            c.contentInsets = .zero
            b.configuration = c
            b.accessibilityLabel = label
            b.addAction(UIAction { [weak self] _ in self?.onMonth?(delta) }, for: .primaryActionTriggered)
        }
        nextButton.contentHorizontalAlignment = .trailing
        var t = UIButton.Configuration.plain()
        t.title = "Today"
        t.contentInsets = .zero
        t.titleTextAttributesTransformer = .init { a in
            var a = a
            a.font = .systemFont(ofSize: 17)
            return a
        }
        today.configuration = t
        today.addAction(UIAction { [weak self] _ in self?.onToday?() }, for: .primaryActionTriggered)
        for v in [title, previousButton, nextButton, today, grid, dayTitle] as [UIView] { contentView.addSubview(v) }
        for _ in 0..<7 {
            let l = UILabel()
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.textColor = .secondaryLabel
            l.textAlignment = .center
            l.isAccessibilityElement = false
            weekdays.append(l)
            contentView.addSubview(l)
        }
        for _ in 0..<5 {
            let r = UIView()
            r.backgroundColor = .separator
            rules.append(r)
            grid.addSubview(r)
        }
        for _ in 0..<42 {
            let d = CalendarDayView()
            d.addAction(UIAction { [weak self, unowned d] _ in
                guard let iso = d.iso else { return }
                UISelectionFeedbackGenerator().selectionChanged()
                self?.onPick?(iso)
            }, for: .touchUpInside)
            days.append(d)
            grid.addSubview(d)
        }
        dayTitle.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        dayTitle.textColor = .secondaryLabel
        for (direction, delta) in [(UISwipeGestureRecognizer.Direction.left, 1), (.right, -1)] {
            let swipe = UISwipeGestureRecognizer(target: self, action: delta > 0 ? #selector(nextMonth) : #selector(previousMonth))
            swipe.direction = direction
            grid.addGestureRecognizer(swipe)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func nextMonth() { onMonth?(1) }
    @objc private func previousMonth() { onMonth?(-1) }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority h: UILayoutPriority,
                                          verticalFittingPriority v: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: Self.height)
    }

    override func preferredLayoutAttributesFitting(_ attrs: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let a = super.preferredLayoutAttributesFitting(attrs)
        a.size.height = Self.height
        return a
    }

    /// `animated`: a month change crossfades the grid.
    func configure(month: MonthGrid, byDay: [String: [CollectionRow]], selected: String, firstWeekday: Int, animated: Bool = false) {
        let firstISO = String(format: "%04d-%02d-01", month.year, month.month)
        let first = DailyNotes.date(fromISO: firstISO) ?? Date()
        title.text = first.formatted(.dateTime.month(.wide).year())
        today.isHidden = firstISO.hasPrefix(String(DailyNotes.today().prefix(7)))
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        for (i, l) in weekdays.enumerated() { l.text = letters[(i + firstWeekday - 1) % 7] }
        // Six full weeks from the week holding the 1st.
        let lead = month.cells.prefix { $0 == nil }.count
        let start = DailyNotes.adding(days: -lead, to: firstISO)
        let todayISO = DailyNotes.today()
        let monthPrefix = String(firstISO.prefix(7))
        let update = {
            for (i, d) in self.days.enumerated() {
                let iso = DailyNotes.adding(days: i, to: start)
                d.configure(iso: iso, inMonth: iso.hasPrefix(monthPrefix), isToday: iso == todayISO,
                            isSelected: iso == selected, rows: byDay[iso] ?? [])
            }
        }
        if animated {
            UIView.transition(with: grid, duration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.22,
                              options: [.transitionCrossDissolve, .allowUserInteraction], animations: update)
        } else {
            update()
        }
        dayTitle.text = (DailyNotes.date(fromISO: selected)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? selected).uppercased()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        let scale = max(1, traitCollection.displayScale)
        let left = contentView.layoutMargins.left, right = b.width - contentView.layoutMargins.right
        let width = right - left
        // The one column model: edges pixel-rounded once, every piece uses them.
        let edges = (0...7).map { (CGFloat($0) * width / 7 * scale).rounded() / scale + left }
        func column(_ i: Int) -> (x: CGFloat, w: CGFloat) { (edges[i], edges[i + 1] - edges[i]) }

        let y0: CGFloat = 0
        let chevron: CGFloat = 44
        nextButton.frame = CGRect(x: right - chevron, y: y0, width: chevron, height: Self.headerHeight)
        previousButton.frame = CGRect(x: nextButton.frame.minX - chevron, y: y0, width: chevron, height: Self.headerHeight)
        let tw = ceil(today.intrinsicContentSize.width)
        today.frame = CGRect(x: previousButton.frame.minX - tw - 4, y: y0, width: tw, height: Self.headerHeight)
        title.frame = CGRect(x: left, y: y0, width: (today.isHidden ? previousButton.frame.minX : today.frame.minX) - left - 8, height: Self.headerHeight)
        var y = y0 + Self.headerHeight
        for (i, l) in weekdays.enumerated() {
            let c = column(i)
            l.frame = CGRect(x: c.x, y: y, width: c.w, height: Self.weekdayHeight)
        }
        y += Self.weekdayHeight
        grid.frame = CGRect(x: 0, y: y, width: b.width, height: 6 * Self.rowHeight)
        let hair = 1 / scale
        for (i, r) in rules.enumerated() {
            r.frame = CGRect(x: left, y: CGFloat(i + 1) * Self.rowHeight, width: width, height: hair)
        }
        for (i, d) in days.enumerated() {
            let c = column(i % 7)
            d.frame = CGRect(x: c.x, y: CGFloat(i / 7) * Self.rowHeight + hair, width: c.w, height: Self.rowHeight - hair)
        }
        y += 6 * Self.rowHeight
        dayTitle.frame = CGRect(x: left, y: y + 14, width: width, height: Self.dayTitleHeight - 14)
    }
}

/// One day of the month grid: the number centered at the top (a fixed
/// baseline), then up to two row chips and "+N".
final class CalendarDayView: UIControl {
    private(set) var iso: String?
    private let circle = UIView()
    private let number = UILabel()
    private let chips = [ChipLabel(), ChipLabel()]
    private let more = UILabel()
    static let circleSize: CGFloat = 30

    override init(frame: CGRect) {
        super.init(frame: frame)
        circle.layer.cornerRadius = Self.circleSize / 2
        number.textAlignment = .center
        more.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        more.textColor = .secondaryLabel
        more.textAlignment = .center
        for v in [circle, number, more] + chips as [UIView] {
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(iso: String, inMonth: Bool, isToday: Bool, isSelected: Bool, rows: [CollectionRow]) {
        self.iso = iso
        number.text = "\(Int(iso.suffix(2)) ?? 0)"
        number.font = .monospacedDigitSystemFont(ofSize: 17, weight: isToday ? .semibold : .regular)
        number.textColor = isToday ? .white : inMonth ? .label : .tertiaryLabel
        circle.backgroundColor = isToday ? .tintColor : isSelected ? .secondarySystemFill : .clear
        let shown = min(2, rows.count)
        for (i, chip) in chips.enumerated() {
            guard i < shown else { chip.isHidden = true; continue }
            let r = rows[i]
            let tint = r.iconColor.flatMap(IconColor.init(rawValue:))?.platformColor ?? .tintColor
            chip.isHidden = false
            chip.text = r.displayTitle
            chip.textColor = tint
            chip.backgroundColor = tint.withAlphaComponent(0.15)
            chip.alpha = inMonth ? 1 : 0.5
        }
        more.isHidden = rows.count <= 2
        more.text = "+\(rows.count - 2)"
        let date = DailyNotes.date(fromISO: iso)?.formatted(date: .complete, time: .omitted) ?? iso
        accessibilityLabel = rows.isEmpty ? date : "\(date), \(rows.count == 1 ? "1 page" : "\(rows.count) pages")"
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let s = Self.circleSize
        circle.frame = CGRect(x: ((b.width - s) / 2).rounded(), y: 4, width: s, height: s)
        number.frame = circle.frame
        var y = circle.frame.maxY + 4
        for chip in chips where !chip.isHidden {
            chip.frame = CGRect(x: 2, y: y, width: b.width - 4, height: 15)
            y += 17
        }
        more.frame = CGRect(x: 2, y: y - 1, width: b.width - 4, height: 13)
    }
}

/// A row's chip: one line, 11 pt medium, a tinted fill with 4 pt corners.
final class ChipLabel: UILabel {
    override init(frame: CGRect) {
        super.init(frame: frame)
        font = .systemFont(ofSize: 11, weight: .medium)
        lineBreakMode = .byClipping
        layer.cornerRadius = 4
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 3, dy: 0)) }
}
