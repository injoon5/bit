import UIKit
import BitKit

/// A collection's calendar view on iPhone (2-3, M5-7): a month grid in the
/// Journal grid's style (week start from Settings ▸ Journal), each day with
/// up to two of its rows as small tinted labels and a count past that; the
/// chosen day's long name sits under the grid (its rows follow as list rows).
/// Swipe or the chevrons for another month.
final class CalendarMonthCell: UICollectionViewCell {
    static let id = "calendar"
    var onPick: ((String) -> Void)?
    var onMonth: ((Int) -> Void)?

    private let title = UILabel()
    private let symbols = UIStackView()
    private let grid = UIStackView()
    private let dayTitle = UILabel()
    private static let rowHeight: CGFloat = 64

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.accessibilityTraits = .header
        func chevron(_ name: String, _ label: String, _ delta: Int) -> UIButton {
            var config = UIButton.Configuration.plain()
            config.image = UIImage(systemName: name)
            config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .semibold)
            let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onMonth?(delta) })
            b.accessibilityLabel = label
            b.widthAnchor.constraint(equalToConstant: 44).isActive = true
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            return b
        }
        let header = UIStackView(arrangedSubviews: [title, UIView(), chevron("chevron.left", "Previous month", -1),
                                                    chevron("chevron.right", "Next month", 1)])
        header.alignment = .center
        symbols.distribution = .fillEqually
        grid.axis = .vertical
        grid.distribution = .fillEqually
        dayTitle.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        dayTitle.textColor = .secondaryLabel
        let stack = UIStackView(arrangedSubviews: [header, symbols, grid, dayTitle])
        stack.axis = .vertical
        stack.spacing = 6
        stack.setCustomSpacing(14, after: grid)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        // The system margins (the cell isn't a list cell, so it doesn't get them itself).
        preservesSuperviewLayoutMargins = true
        contentView.preservesSuperviewLayoutMargins = true
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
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

    func configure(month: MonthGrid, byDay: [String: [CollectionRow]], selected: String, firstWeekday: Int) {
        var calendar = Calendar.current
        calendar.firstWeekday = firstWeekday
        let first = DailyNotes.date(fromISO: String(format: "%04d-%02d-01", month.year, month.month)) ?? Date()
        title.text = first.formatted(.dateTime.month(.wide).year())
        symbols.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let short = calendar.shortStandaloneWeekdaySymbols
        for i in 0..<7 {
            let l = UILabel()
            l.text = short[(i + firstWeekday - 1) % 7].uppercased()
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.textColor = .tertiaryLabel
            l.textAlignment = .center
            l.isAccessibilityElement = false
            symbols.addArrangedSubview(l)
        }
        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let today = DailyNotes.today()
        let cells = month.cells + Array(repeating: nil, count: (7 - month.cells.count % 7) % 7)
        for w in 0..<(cells.count / 7) {
            let row = UIStackView()
            row.distribution = .fillEqually
            row.spacing = 2
            row.heightAnchor.constraint(equalToConstant: Self.rowHeight).isActive = true
            for d in 0..<7 {
                guard let iso = cells[w * 7 + d] else { row.addArrangedSubview(UIView()); continue }
                row.addArrangedSubview(dayView(iso, rows: byDay[iso] ?? [], isToday: iso == today, isSelected: iso == selected))
            }
            grid.addArrangedSubview(row)
        }
        dayTitle.text = (DailyNotes.date(fromISO: selected)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? selected).uppercased()
    }

    private func dayView(_ iso: String, rows: [CollectionRow], isToday: Bool, isSelected: Bool) -> UIView {
        let day = Int(iso.suffix(2)) ?? 0
        let cell = UIControl()
        cell.addAction(UIAction { [weak self] _ in
            UISelectionFeedbackGenerator().selectionChanged()
            self?.onPick?(iso)
        }, for: .touchUpInside)
        let number = UILabel()
        number.text = "\(day)"
        number.textAlignment = .center
        number.font = .systemFont(ofSize: 17, weight: isToday || isSelected ? .semibold : .regular)
        number.textColor = isSelected ? .white : isToday ? .tintColor : .label
        number.layer.cornerRadius = 14
        number.layer.masksToBounds = true
        number.backgroundColor = isSelected ? (isToday ? .tintColor : .label) : isToday ? .tintColor.withAlphaComponent(0.15) : .clear
        number.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(number)
        var constraints = [
            number.topAnchor.constraint(equalTo: cell.topAnchor, constant: 2),
            number.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
            number.widthAnchor.constraint(equalToConstant: 28),
            number.heightAnchor.constraint(equalToConstant: 28),
        ]
        var last: UIView = number
        let shown = rows.count > 2 ? 1 : rows.count
        for r in rows.prefix(shown) {
            let pill = PaddedLabel()
            pill.text = r.displayTitle
            pill.font = .systemFont(ofSize: 10, weight: .medium)
            pill.textColor = .tintColor
            pill.backgroundColor = .tintColor.withAlphaComponent(0.12)
            pill.layer.cornerRadius = 3
            pill.layer.masksToBounds = true
            pill.lineBreakMode = .byClipping
            pill.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(pill)
            constraints += [
                pill.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 2),
                pill.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                pill.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                pill.heightAnchor.constraint(equalToConstant: 14),
            ]
            last = pill
        }
        if rows.count > 2 {
            let more = UILabel()
            more.text = "+\(rows.count - 1)"
            more.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            more.textColor = .secondaryLabel
            more.textAlignment = .center
            more.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(more)
            constraints += [
                more.topAnchor.constraint(equalTo: last.bottomAnchor, constant: 2),
                more.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                more.heightAnchor.constraint(equalToConstant: 14),
            ]
        }
        for v in cell.subviews { v.isUserInteractionEnabled = false }
        NSLayoutConstraint.activate(constraints)
        let date = DailyNotes.date(fromISO: iso)?.formatted(date: .complete, time: .omitted) ?? iso
        cell.isAccessibilityElement = true
        cell.accessibilityTraits = isSelected ? [.button, .selected] : .button
        cell.accessibilityLabel = rows.isEmpty ? date : "\(date), \(rows.count == 1 ? "1 page" : "\(rows.count) pages")"
        return cell
    }
}

/// A label with a little room left and right (the day's row titles).
final class PaddedLabel: UILabel {
    override func drawText(in rect: CGRect) { super.drawText(in: rect.insetBy(dx: 3, dy: 0)) }
}
