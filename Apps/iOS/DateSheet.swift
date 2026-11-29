import UIKit
import BitKit

/// A day from the stock inline date picker, in a fitting sheet; weeks start
/// as Settings say.
/// - A value (a date property or cell): Clear and Done.
/// - Go to Date (M5-8): tapping a day takes it; Today and Close, and bounds
///   when a gap marker asks for its own days.
final class DateSheet: UIViewController, FittingSheet {
    private enum Kind {
        case value(done: (String?) -> Void)
        case goTo(onPick: (String) -> Void)
    }

    private let kind: Kind
    private let picker = UIDatePicker()
    private(set) var fittingHeight: CGFloat = 470
    /// A value sheet's leading button: Clear (a property) or Cancel (Reschedule).
    var clearsValue = true

    init(iso: String?, done: @escaping (String?) -> Void) {
        kind = .value(done: done)
        super.init(nibName: nil, bundle: nil)
        title = "Date"
        setUpPicker(iso)
    }

    init(goTo iso: String, minimum: Date?, maximum: Date?, onPick: @escaping (String) -> Void) {
        kind = .goTo(onPick: onPick)
        super.init(nibName: nil, bundle: nil)
        title = "Go to Date"
        setUpPicker(iso)
        picker.minimumDate = minimum
        picker.maximumDate = maximum
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func setUpPicker(_ iso: String?) {
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        picker.calendar = JournalSettings.calendar
        picker.date = iso.flatMap { DailyNotes.date(fromISO: $0) } ?? Date()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            picker.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
        switch kind {
        case .value(let done):
            if clearsValue {
                navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Clear", primaryAction: UIAction { [weak self] _ in
                    done(nil)
                    self?.dismiss(animated: true)
                })
            } else {
                navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
                    self?.dismiss(animated: true)
                })
            }
            let ok = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                done(DailyNotes.isoDate(self.picker.date))
                self.dismiss(animated: true)
            })
            ok.style = .prominent
            navigationItem.rightBarButtonItem = ok
        case .goTo(let onPick):
            let pick: (UIViewController?, String) -> Void = { sheet, iso in sheet?.dismiss(animated: true) { onPick(iso) } }
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
                self?.dismiss(animated: true)
            })
            if picker.maximumDate.map({ $0 >= Calendar.current.startOfDay(for: Date()) }) ?? true {
                navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Today", primaryAction: UIAction { [weak self] _ in
                    pick(self, DailyNotes.today())
                })
            }
            picker.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                pick(self, DailyNotes.isoDate(self.picker.date))
            }, for: .valueChanged)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let pad: CGFloat = if case .value = kind { 16 } else { 8 }
        let h = picker.frame.maxY + pad
        if picker.frame.height > 0, abs(h - fittingHeight) > 1 { fittingHeight = h; refit() }
    }
}
