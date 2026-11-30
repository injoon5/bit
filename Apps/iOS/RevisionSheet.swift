import UIKit
import BitKit

/// ⋯ ▸ Revert To ▸ a version (M7-6): what restoring it would change, before
/// it happens, as a unified diff in GitHub's look (owner feedback, M8):
/// `UnifiedDiff` rows in a stock table, line numbers for now and for the
/// version, lines Restore takes out tinted red, lines it brings back green,
/// the changed words marked; unchanged stretches folded into rows a tap
/// opens. Cancel and Restore; Restore goes through the existing path (M2-9:
/// the current text is kept as "Before reverting"). Now → version (M7-14).
final class RevisionSheet: UITableViewController {

    private let revision: Revision
    private let restore: () -> Void
    private let model: DiffRowModel

    init(revision: Revision, current: String, restore: @escaping () -> Void) {
        self.revision = revision
        self.restore = restore
        model = DiffRowModel(UnifiedDiff.make(from: current, to: revision.body), fontSize: 13)
        super.init(style: .plain)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The sheet in its navigation controller: medium and large, a grabber.
    static func present(_ revision: Revision, current: String, from host: UIViewController, restore: @escaping () -> Void) {
        let nav = UINavigationController(rootViewController: RevisionSheet(revision: revision, current: current, restore: restore))
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let diff = model.diff
        navigationItem.title = RevisionLabels.title(revision)
        var subtitle = AttributedString(RevisionLabels.detail(revision) + "  ")
        var plus = AttributedString("+\(diff.added)")
        plus.foregroundColor = .systemGreen
        var minus = AttributedString("  \u{2212}\(diff.removed)")
        minus.foregroundColor = .systemRed
        subtitle += plus + minus
        navigationItem.attributedSubtitle = subtitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let restoreItem = UIBarButtonItem(title: "Restore", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            let restore = self.restore
            self.dismiss(animated: true, completion: restore)
        })
        restoreItem.style = .prominent
        navigationItem.rightBarButtonItem = restoreItem

        tableView.separatorStyle = .none
        tableView.allowsSelection = true
        tableView.backgroundColor = .systemBackground
        tableView.contentInset.top = 4
        tableView.register(LineCell.self, forCellReuseIdentifier: LineCell.id)
        tableView.register(GapCell.self, forCellReuseIdentifier: GapCell.id)

        guard diff.hasChanges else {
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "equal.circle")
            empty.text = "No Changes"
            empty.secondaryText = "This version is the same as the current text."
            contentUnavailableConfiguration = empty
            return
        }
    }

    /// Row heights follow the width (lines wrap in the text column).
    private var laidOutWidth: CGFloat = 0
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = tableView.bounds.width
        guard w > 0, w != laidOutWidth else { return }
        let first = laidOutWidth == 0
        laidOutWidth = w
        if !first { tableView.reloadData() }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { model.rows.count }

    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        switch model.rows[indexPath.row] {
        case .line(let layout): layout.height(width: max(200, tableView.bounds.width), metrics: model.metrics)
        case .gap: 44
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch model.rows[indexPath.row] {
        case .line(let layout):
            let cell = tableView.dequeueReusableCell(withIdentifier: LineCell.id, for: indexPath) as! LineCell
            cell.show(layout, metrics: model.metrics)
            return cell
        case .gap(let gap):
            let cell = tableView.dequeueReusableCell(withIdentifier: GapCell.id, for: indexPath) as! GapCell
            cell.show(gap.count, gutter: 2 * model.metrics.gutter, textX: model.metrics.textX)
            return cell
        }
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        if case .gap = model.rows[indexPath.row] { return indexPath }
        return nil
    }

    /// A tap on a gap opens it in place (only its rows are added).
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let row = indexPath.row
        let count = model.open(row)
        guard count > 0 else { return }
        tableView.performBatchUpdates {
            tableView.deleteRows(at: [indexPath], with: .fade)
            tableView.insertRows(at: (row..<(row + count)).map { IndexPath(row: $0, section: 0) }, with: .fade)
        }
    }

    /// A line of the diff, drawn by `DiffLineLayout`.
    final class LineCell: UITableViewCell {
        static let id = "diff-line"
        private let canvas = Canvas()

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            backgroundColor = .clear
            canvas.frame = contentView.bounds
            canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(canvas)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ layout: DiffLineLayout, metrics: DiffMetrics) {
            canvas.layout = layout
            canvas.metrics = metrics
            canvas.setNeedsDisplay()
        }

        final class Canvas: UIView {
            var layout: DiffLineLayout?
            var metrics: DiffMetrics?

            override init(frame: CGRect) {
                super.init(frame: frame)
                isOpaque = false
                backgroundColor = .clear
                contentMode = .redraw
                registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (v: Canvas, _: UITraitCollection) in v.setNeedsDisplay() }
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError("not used") }

            override func draw(_ rect: CGRect) {
                guard let layout, let metrics, let ctx = UIGraphicsGetCurrentContext() else { return }
                layout.draw(in: ctx, bounds: bounds, metrics: metrics, colors: .current(self))
            }
        }
    }

    /// A folded stretch: a quiet band with an expand symbol over the gutters
    /// and "12 unchanged lines" in the text column.
    final class GapCell: UITableViewCell {
        static let id = "diff-gap"
        private let symbol = UIImageView(image: UIImage(systemName: "arrow.up.and.down",
                                                        withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .medium)))
        private let label = UILabel()
        private var symbolCenter: NSLayoutConstraint!
        private var labelLeading: NSLayoutConstraint!

        override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
            super.init(style: style, reuseIdentifier: reuseIdentifier)
            backgroundColor = .systemBlue.withAlphaComponent(0.08)
            selectedBackgroundView = UIView()
            selectedBackgroundView?.backgroundColor = .systemBlue.withAlphaComponent(0.16)
            symbol.tintColor = .secondaryLabel
            label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel
            for v in [symbol, label] {
                v.translatesAutoresizingMaskIntoConstraints = false
                contentView.addSubview(v)
            }
            symbolCenter = symbol.centerXAnchor.constraint(equalTo: contentView.leadingAnchor)
            labelLeading = label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
            NSLayoutConstraint.activate([
                symbolCenter, labelLeading,
                symbol.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                label.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ count: Int, gutter: CGFloat, textX: CGFloat) {
            label.text = DiffRowModel.gapTitle(count)
            symbolCenter.constant = gutter / 2
            labelLeading.constant = textX
        }
    }
}
