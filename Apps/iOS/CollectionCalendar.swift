import UIKit
import BitKit

/// A collection's calendar view on iPhone (2-3, M5-7), in the manner of
/// Calendar's month view (your notes: better alignment and design; scroll
/// sideways between months):
///
/// - One column model for everything: seven equal columns inside the system
///   margins, pixel-rounded once. The weekday letters center on their
///   columns; the month title starts on the first column's leading edge; the
///   chevrons (and Today, off the current month) end on the last column's.
/// - The months scroll sideways, a page each (the previous, this and the next
///   month are laid out; after a page turn they're re-centered).
/// - As many weeks as the month spans (five or six; the neighbouring months'
///   days dimmed): the cell's height follows them (D-28). Hairlines between
///   week rows only. Today is a filled accent circle, the chosen day a ring.
/// - A day's rows are dots under the number in the accent, up to three
///   (more show three), as Calendar marks a day with events.
final class CalendarMonthCell: UICollectionViewCell, UIScrollViewDelegate {
    static let id = "calendar"
    var onPick: ((String) -> Void)?
    /// The month moved by this many (a page turn or a chevron).
    var onMonth: ((Int) -> Void)?
    var onToday: (() -> Void)?

    private let title = UILabel()
    private let previousButton = UIButton(type: .system)
    private let nextButton = UIButton(type: .system)
    private let today = UIButton(type: .system)
    private var weekdays: [UILabel] = []
    private let pager = UIScrollView()
    /// The previous, this and the next month.
    private let pages = [CalendarMonthPage(), CalendarMonthPage(), CalendarMonthPage()]
    private let dayTitle = UILabel()
    private var month: MonthGrid?
    private var byDay: [String: [CollectionRow]] = [:]
    private var chosen = ""

    static let headerHeight: CGFloat = 44
    static let weekdayHeight: CGFloat = 22
    static let rowHeight: CGFloat = 52
    static let dayTitleHeight: CGFloat = 40
    /// The weeks the shown month spans (five or six; four for a February that starts the week).
    private var weeks = 6
    static func height(weeks: Int) -> CGFloat { headerHeight + weekdayHeight + CGFloat(weeks) * rowHeight + dayTitleHeight }
    var height: CGFloat { Self.height(weeks: weeks) }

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
            b.addAction(UIAction { [weak self] _ in self?.turn(delta) }, for: .primaryActionTriggered)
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
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.alwaysBounceVertical = false
        pager.scrollsToTop = false
        pager.delegate = self
        for p in pages {
            p.onPick = { [weak self] iso in
                UISelectionFeedbackGenerator().selectionChanged()
                self?.onPick?(iso)
            }
            pager.addSubview(p)
        }
        for v in [title, previousButton, nextButton, today, pager, dayTitle] as [UIView] { contentView.addSubview(v) }
        for _ in 0..<7 {
            let l = UILabel()
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.textColor = .secondaryLabel
            l.textAlignment = .center
            l.isAccessibilityElement = false
            weekdays.append(l)
            contentView.addSubview(l)
        }
        dayTitle.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        dayTitle.textColor = .secondaryLabel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority h: UILayoutPriority,
                                          verticalFittingPriority v: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: height)
    }

    override func preferredLayoutAttributesFitting(_ attrs: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let a = super.preferredLayoutAttributesFitting(attrs)
        a.size.height = height
        return a
    }

    func configure(month: MonthGrid, byDay: [String: [CollectionRow]], selected: String) {
        self.month = month
        self.byDay = byDay
        self.chosen = selected
        let weeks = month.weekCount
        if weeks != self.weeks {
            self.weeks = weeks
            // The list resizes the cell (self-sizing invalidation): the day's rows move up or down with it.
            invalidateIntrinsicContentSize()
        }
        for (l, letter) in zip(weekdays, month.weekdays(Calendar.current.veryShortStandaloneWeekdaySymbols)) { l.text = letter }
        updateTitle(month)
        for (i, p) in pages.enumerated() {
            p.configure(month: month.adding(months: i - 1), byDay: byDay, selected: selected)
        }
        dayTitle.text = DailyNotes.title(for: selected).uppercased()
        recenter()
        setNeedsLayout()
    }

    private func updateTitle(_ month: MonthGrid) {
        title.text = month.title
        today.isHidden = month.contains(DailyNotes.today())
        setNeedsLayout()
    }

    private func recenter() {
        guard pager.bounds.width > 0 else { return }
        pager.contentOffset.x = pager.bounds.width
    }

    /// A chevron: scroll a page, as a swipe would.
    private func turn(_ delta: Int) {
        guard pager.bounds.width > 0, !pager.isDragging else { return }
        pager.setContentOffset(CGPoint(x: pager.bounds.width * CGFloat(1 + delta), y: 0), animated: !UIAccessibility.isReduceMotionEnabled)
        if UIAccessibility.isReduceMotionEnabled { settle() }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The title follows the page more than half in view.
        guard let month, pager.bounds.width > 0 else { return }
        let page = Int((pager.contentOffset.x / pager.bounds.width).rounded())
        updateTitle(month.adding(months: page - 1))
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    /// After a page turn: the owner moves the month (and calls `configure`, which re-centers).
    private func settle() {
        guard pager.bounds.width > 0 else { return }
        let page = Int((pager.contentOffset.x / pager.bounds.width).rounded())
        if page != 1 { onMonth?(page - 1) } else { recenter() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        let scale = max(1, traitCollection.displayScale)
        let left = contentView.layoutMargins.left, right = b.width - contentView.layoutMargins.right
        let edges = CalendarMonthPage.columnEdges(left: left, right: right, scale: scale)

        let chevron: CGFloat = 44
        nextButton.frame = CGRect(x: right - chevron, y: 0, width: chevron, height: Self.headerHeight)
        previousButton.frame = CGRect(x: nextButton.frame.minX - chevron, y: 0, width: chevron, height: Self.headerHeight)
        let tw = ceil(today.intrinsicContentSize.width)
        today.frame = CGRect(x: previousButton.frame.minX - tw - 4, y: 0, width: tw, height: Self.headerHeight)
        title.frame = CGRect(x: left, y: 0, width: (today.isHidden ? previousButton.frame.minX : today.frame.minX) - left - 8, height: Self.headerHeight)
        var y = Self.headerHeight
        for (i, l) in weekdays.enumerated() {
            l.frame = CGRect(x: edges[i], y: y, width: edges[i + 1] - edges[i], height: Self.weekdayHeight)
        }
        y += Self.weekdayHeight
        let gridHeight = CGFloat(weeks) * Self.rowHeight
        let oldWidth = pager.bounds.width
        pager.frame = CGRect(x: 0, y: y, width: b.width, height: gridHeight)
        pager.contentSize = CGSize(width: b.width * 3, height: gridHeight)
        for (i, p) in pages.enumerated() {
            p.margins = (left, b.width - right)
            // A neighbouring month with more weeks shows its last one once it is the month shown.
            p.frame = CGRect(x: b.width * CGFloat(i), y: 0, width: b.width, height: CGFloat(p.weeks) * Self.rowHeight)
        }
        if oldWidth != b.width || (!pager.isDragging && !pager.isDecelerating && pager.contentOffset.x == 0) { recenter() }
        y += gridHeight
        dayTitle.frame = CGRect(x: left, y: y + 14, width: right - left, height: Self.dayTitleHeight - 14)
    }
}

/// One month's weeks, on the cell's column model.
final class CalendarMonthPage: UIView {
    var onPick: ((String) -> Void)?
    var margins: (left: CGFloat, right: CGFloat) = (16, 16) { didSet { setNeedsLayout() } }
    private var days: [CalendarDayView] = []
    private var rules: [UIView] = []
    private(set) var weeks = 6

    /// The eight column edges between `left` and `right` (`MonthGrid.columnEdge`).
    static func columnEdges(left: CGFloat, right: CGFloat, scale: CGFloat) -> [CGFloat] {
        (0...7).map { MonthGrid.columnEdge($0, width: right - left, scale: scale) + left }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in 0..<5 {
            let r = UIView()
            r.backgroundColor = .separator
            rules.append(r)
            addSubview(r)
        }
        for _ in 0..<42 {
            let d = CalendarDayView()
            d.addAction(UIAction { [weak self, unowned d] _ in
                guard let iso = d.iso else { return }
                self?.onPick?(iso)
            }, for: .touchUpInside)
            days.append(d)
            addSubview(d)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(month: MonthGrid, byDay: [String: [CollectionRow]], selected: String) {
        let todayISO = DailyNotes.today()
        weeks = month.weekCount
        for (i, (d, day)) in zip(days, month.days).enumerated() {
            d.isHidden = i >= weeks * 7
            guard !d.isHidden else { continue }
            d.configure(iso: day.iso, inMonth: day.inMonth, isToday: day.iso == todayISO, isSelected: day.iso == selected, rows: byDay[day.iso] ?? [])
        }
        for (i, r) in rules.enumerated() { r.isHidden = i >= weeks - 1 }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = max(1, traitCollection.displayScale)
        let left = margins.left, right = bounds.width - margins.right
        let edges = Self.columnEdges(left: left, right: right, scale: scale)
        let row = CalendarMonthCell.rowHeight
        let hair = 1 / scale
        for (i, r) in rules.enumerated() {
            r.frame = CGRect(x: left, y: CGFloat(i + 1) * row, width: right - left, height: hair)
        }
        for (i, d) in days.enumerated() {
            let c = i % 7
            d.frame = CGRect(x: edges[c], y: CGFloat(i / 7) * row + hair, width: edges[c + 1] - edges[c], height: row - hair)
        }
    }
}

/// One day of the month grid: the number in a 34 pt circle (today filled
/// with the accent, the chosen day ringed), then a dot in the accent for each
/// of the day's pages, three at most.
///
/// A button, not a bare `UIControl`: UIKit gives a single tap on a button to
/// the button, ahead of the tap recognizers around it, and a button sends
/// `.primaryActionTriggered` for it; a bare control is sure of neither.
final class CalendarDayView: UIButton {
    private(set) var iso: String?
    private let circle = UIView()
    private let number = UILabel()
    private let dots = [UIView(), UIView(), UIView()]
    static let circleSize: CGFloat = 34
    static let dotSize: CGFloat = 5
    static let dotGap: CGFloat = 3

    override init(frame: CGRect) {
        super.init(frame: frame)
        circle.layer.cornerRadius = Self.circleSize / 2
        number.textAlignment = .center
        for d in dots {
            d.layer.cornerRadius = Self.dotSize / 2
            d.backgroundColor = .tintColor
        }
        for v in [circle, number] + dots as [UIView] {
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        isAccessibilityElement = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CalendarDayView, _: UITraitCollection) in view.updateRing() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private var isToday = false
    private var isChosen = false

    func configure(iso: String, inMonth: Bool, isToday: Bool, isSelected: Bool, rows: [CollectionRow]) {
        self.iso = iso
        self.isToday = isToday
        isChosen = isSelected
        number.text = "\(Int(iso.suffix(2)) ?? 0)"
        number.font = .monospacedDigitSystemFont(ofSize: 17, weight: isToday || isSelected ? .semibold : .regular)
        number.textColor = isToday ? .white : isSelected ? .tintColor : inMonth ? .label : .tertiaryLabel
        circle.backgroundColor = isToday ? .tintColor : .clear
        updateRing()
        let shown = min(dots.count, rows.count)
        for (i, d) in dots.enumerated() {
            d.isHidden = i >= shown
            d.alpha = inMonth ? 1 : 0.4
        }
        let date = DailyNotes.date(fromISO: iso)?.formatted(date: .complete, time: .omitted) ?? iso
        accessibilityLabel = rows.isEmpty ? date : "\(date), \(rows.count == 1 ? "1 page" : "\(rows.count) pages")"
        accessibilityTraits = isSelected ? [.button, .selected] : .button
        setNeedsLayout()
    }

    /// The chosen day's ring (a layer color, so resolved for light or dark).
    private func updateRing() {
        let ringed = isChosen && !isToday
        circle.layer.borderWidth = ringed ? 1.5 : 0
        circle.layer.borderColor = ringed ? tintColor.resolvedColor(with: traitCollection).cgColor : nil
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        updateRing()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        let s = Self.circleSize
        circle.frame = CGRect(x: ((b.width - s) / 2).rounded(), y: 3, width: s, height: s)
        number.frame = circle.frame
        let shown = dots.filter { !$0.isHidden }
        let total = CGFloat(shown.count) * Self.dotSize + CGFloat(max(0, shown.count - 1)) * Self.dotGap
        var x = ((b.width - total) / 2).rounded()
        for d in shown {
            d.frame = CGRect(x: x, y: circle.frame.maxY + 4, width: Self.dotSize, height: Self.dotSize)
            x += Self.dotSize + Self.dotGap
        }
    }
}

extension MonthGrid {
    /// The weeks this month spans in its grid (its last day's row, plus one).
    var weekCount: Int { (days.lastIndex(where: \.inMonth) ?? 41) / 7 + 1 }
}
