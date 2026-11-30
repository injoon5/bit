import UIKit
import BitKit

/// ⋯ ▸ Revert To ▸ a version (M7-6): what restoring it would change, before
/// it happens. A read-only paragraph diff from the current text to the
/// version (lines Restore takes out struck through in red, lines it brings
/// back in green, long unchanged runs folded into a "12 unchanged lines" row
/// that a tap opens), with Cancel and Restore. Restore goes through the
/// existing path (M2-9: the current text is kept as "Before reverting").
final class RevisionSheet: UIViewController, UITextViewDelegate {

    /// One line of the diff as shown.
    enum Line: Equatable {
        case same(String), removed(String), added(String)
    }

    private let revision: Revision
    private let lines: [Line]
    private let restore: () -> Void
    private let textView = UITextView()
    /// Folded runs a tap has opened (by the index of their first line).
    private var opened: Set<Int> = []
    /// Unchanged lines kept on each side of a change; longer runs fold.
    private static let context = 2

    init(revision: Revision, lines: [Line], restore: @escaping () -> Void) {
        self.revision = revision
        self.lines = lines
        self.restore = restore
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The sheet in its navigation controller: medium and large, a grabber.
    static func present(_ revision: Revision, lines: [Line], from host: UIViewController, restore: @escaping () -> Void) {
        let nav = UINavigationController(rootViewController: RevisionSheet(revision: revision, lines: lines, restore: restore))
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

    private var hasChanges: Bool { lines.contains { if case .same = $0 { false } else { true } } }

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
        textView.attributedText = Self.attributed(lines, opened: opened)
    }

    /// The diff as text: one paragraph per line, folded runs as a tappable row.
    static func attributed(_ lines: [Line], opened: Set<Int>) -> NSAttributedString {
        let body = UIFont.preferredFont(forTextStyle: .body)
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = 6
        let plain: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: UIColor.label, .paragraphStyle: para]
        let out = NSMutableAttributedString()
        func append(_ s: String, _ attrs: [NSAttributedString.Key: Any]) {
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: plain)) }
            out.append(NSAttributedString(string: s.isEmpty ? " " : s, attributes: attrs))
        }
        for run in runs(lines) {
            switch run {
            case .lines(let start, let count):
                for line in lines[start..<(start + count)] {
                    switch line {
                    case .same(let s): append(s, plain)
                    case .removed(let s):
                        append(s, plain.merging([.foregroundColor: UIColor.systemRed,
                                                 .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                                 .strikethroughColor: UIColor.systemRed]) { $1 })
                    case .added(let s): append(s, plain.merging([.foregroundColor: UIColor.systemGreen]) { $1 })
                    }
                }
            case .folded(let start, let count):
                if opened.contains(start) {
                    for case .same(let s) in lines[start..<(start + count)] { append(s, plain) }
                } else {
                    append(count == 1 ? "1 unchanged line" : "\(count.formatted()) unchanged lines",
                           [.font: UIFont.preferredFont(forTextStyle: .subheadline), .foregroundColor: UIColor.secondaryLabel,
                            .paragraphStyle: para, .link: URL(string: "bit-fold:\(start)")!])
                }
            }
        }
        return out
    }

    private enum Run { case lines(Int, Int), folded(Int, Int) }

    /// Unchanged runs longer than the context on both sides fold, keeping
    /// `context` lines next to each change (none at the start or end).
    private static func runs(_ lines: [Line]) -> [Run] {
        var out: [Run] = []
        var i = 0
        while i < lines.count {
            guard case .same = lines[i] else {
                var j = i
                while j < lines.count, lines[j] != .same(lines[j].text) { j += 1 }
                out.append(.lines(i, j - i))
                i = j
                continue
            }
            var j = i
            while j < lines.count, lines[j] == .same(lines[j].text) { j += 1 }
            let before = i == 0 ? 0 : context            // context after the change above
            let after = j == lines.count ? 0 : context   // context before the change below
            if j - i > before + after + 1 {
                if before > 0 { out.append(.lines(i, before)) }
                out.append(.folded(i + before, j - i - before - after))
                if after > 0 { out.append(.lines(j - after, after)) }
            } else {
                out.append(.lines(i, j - i))
            }
            i = j
        }
        return out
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

private extension RevisionSheet.Line {
    var text: String {
        switch self { case .same(let s), .removed(let s), .added(let s): s }
    }
}
