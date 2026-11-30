import UIKit
import BitKit

/// ⋯ ▸ Revert To ▸ a version (M7-6): what restoring it would change, before
/// it happens. A read-only paragraph diff from the current text to the
/// version (lines Restore takes out struck through in red, lines it brings
/// back in green, long unchanged runs folded into a "12 unchanged lines" row
/// that a tap opens), with Cancel and Restore. Restore goes through the
/// existing path (M2-9: the current text is kept as "Before reverting").
final class RevisionSheet: UIViewController, UITextViewDelegate {

    private let revision: Revision
    /// From the current text to the version: what Restore changes.
    private let runs: [ParagraphDiff.Run]
    private let restore: () -> Void
    private let textView = UITextView()
    /// Folded runs a tap has opened (by their index in `runs`).
    private var opened: Set<Int> = []

    init(revision: Revision, current: String, restore: @escaping () -> Void) {
        self.revision = revision
        self.runs = ParagraphDiff.runs(from: current, to: revision.body)
        self.restore = restore
        super.init(nibName: nil, bundle: nil)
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
        view.backgroundColor = .systemBackground
        navigationItem.title = RevisionLabels.title(revision)
        navigationItem.subtitle = RevisionLabels.detail(revision)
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

        textView.isEditable = false
        textView.isSelectable = true
        textView.delegate = self
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 16, bottom: 24, right: 16)
        textView.textContainer.lineFragmentPadding = 0
        textView.alwaysBounceVertical = true
        textView.linkTextAttributes = [:]
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        render()
    }

    private var hasChanges: Bool { runs.contains { $0.kind != .same } }

    private func render() {
        guard hasChanges else {
            textView.isHidden = true
            var empty = UIContentUnavailableConfiguration.empty()
            empty.image = UIImage(systemName: "equal.circle")
            empty.text = "No Changes"
            empty.secondaryText = "This version is the same as the current text."
            contentUnavailableConfiguration = empty
            return
        }
        textView.attributedText = Self.attributed(runs, opened: opened)
    }

    /// The diff as text, one paragraph per line: removed lines struck through
    /// in red, added ones green, folds (the model's `ParagraphDiff.folded`) as
    /// a quiet row a tap opens.
    static func attributed(_ runs: [ParagraphDiff.Run], opened: Set<Int>) -> NSAttributedString {
        let body = UIFont.preferredFont(forTextStyle: .body)
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = 6
        let plain: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: UIColor.label, .paragraphStyle: para]
        let removed = plain.merging([.foregroundColor: UIColor.systemRed, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                     .strikethroughColor: UIColor.systemRed]) { $1 }
        let added = plain.merging([.foregroundColor: UIColor.systemGreen]) { $1 }
        let out = NSMutableAttributedString()
        func append(_ s: String, _ attrs: [NSAttributedString.Key: Any]) {
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: plain)) }
            out.append(NSAttributedString(string: s.isEmpty ? " " : s, attributes: attrs))
        }
        func appendRun(_ run: ParagraphDiff.Run) {
            let attrs = switch run.kind { case .same: plain; case .removed: removed; case .added: added }
            for line in run.lines { append(readable(line), attrs) }
        }
        // The model's folds, walked with the runs they come from (a folded run
        // gives its head lines, the fold, then its tail lines).
        let items = ParagraphDiff.folded(runs)
        var k = 0
        for (n, run) in runs.enumerated() {
            guard k < items.count else { break }
            if case .lines(let r) = items[k], r == run { appendRun(run); k += 1; continue }
            let parts = (n == 0 ? 0 : 1) + 1 + (n == runs.count - 1 ? 0 : 1)
            if opened.contains(n) {
                appendRun(run)
            } else {
                for item in items[k..<min(items.count, k + parts)] {
                    switch item {
                    case .lines(let r): appendRun(r)
                    case .folded(let count):
                        append(count == 1 ? "1 unchanged line" : "\(count.formatted()) unchanged lines",
                               [.font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.secondaryLabel,
                                .paragraphStyle: para, .link: URL(string: "bit-fold:\(n)")!])
                    }
                }
            }
            k += parts
        }
        return out
    }

    /// The line as written, less what only the app reads: a link's `|p:<id>`
    /// and an image's `(blob:<sha>)` (`[[Title]]`, `![name]` stay).
    static func readable(_ line: String) -> String {
        guard line.contains("|p:") || line.contains("](blob:") else { return line }
        return line
            .replacingOccurrences(of: #"\|p:[^\]|]+\]\]"#, with: "]]", options: .regularExpression)
            .replacingOccurrences(of: #"\]\(blob:[^)]*\)"#, with: "]", options: .regularExpression)
    }

    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .link(let url) = textItem.content, url.scheme == "bit-fold", let start = Int(url.absoluteString.dropFirst(9)) else {
            return defaultAction
        }
        return UIAction { [weak self] _ in
            guard let self else { return }
            self.opened.insert(start)
            let offset = self.textView.contentOffset
            self.render()
            self.textView.setContentOffset(offset, animated: false)
        }
    }

    func textView(_ textView: UITextView, menuConfigurationFor textItem: UITextItem, defaultMenu: UIMenu) -> UITextItem.MenuConfiguration? {
        if case .link(let url) = textItem.content, url.scheme == "bit-fold" { return nil }
        return UITextItem.MenuConfiguration(menu: defaultMenu)
    }
}
