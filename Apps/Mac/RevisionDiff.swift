import AppKit
import BitKit

/// Revert To ▸ <version> (M7-6): a sheet with what reverting would change,
/// paragraph by paragraph (`ParagraphDiff`, the merge's own line diff):
/// lines that would go struck through in red, lines that would come back in
/// green, long unchanged runs folded. Cancel, or Revert through the
/// existing path (M2-9: the text it replaces is kept as "Before reverting").
final class RevisionDiffController: NSViewController {
    private let revision: Revision
    private let current: String
    private let onRevert: () -> Void

    static let size = NSSize(width: 620, height: 460)

    init(revision: Revision, current: String, onRevert: @escaping () -> Void) {
        self.revision = revision
        self.current = current
        self.onRevert = onRevert
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView(frame: NSRect(origin: .zero, size: Self.size))

        let title = NSTextField(labelWithString: "Revert to the version from \(RevisionLabels.title(revision))?")
        title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        title.lineBreakMode = .byTruncatingTail
        let runs = ParagraphDiff.runs(from: current, to: revision.body)
        let removed = runs.filter { $0.kind == .removed }.reduce(0) { $0 + $1.lines.count }
        let added = runs.filter { $0.kind == .added }.reduce(0) { $0 + $1.lines.count }
        let detail = NSTextField(wrappingLabelWithString: Self.summary(removed: removed, added: added, why: RevisionLabels.detail(revision)))
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor

        // The diff: a read-only stock text view (TextKit 2), one paragraph per line.
        let text = NSTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 10, height: 10)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textStorage?.setAttributedString(Self.attributed(ParagraphDiff.folded(runs)))
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderColor = .separatorColor
        box.borderWidth = 1
        box.fillColor = .textBackgroundColor
        box.contentView = scroll

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let revert = NSButton(title: "Revert", target: self, action: #selector(revert(_:)))
        revert.keyEquivalent = "\r"
        revert.isEnabled = !(removed == 0 && added == 0)

        for v in [title, detail, box, cancel, revert] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            title.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(lessThanOrEqualTo: root.trailingAnchor, constant: -20),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            box.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            box.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            box.bottomAnchor.constraint(equalTo: revert.topAnchor, constant: -16),
            revert.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            revert.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -20),
            cancel.trailingAnchor.constraint(equalTo: revert.leadingAnchor, constant: -12),
            cancel.centerYAnchor.constraint(equalTo: revert.centerYAnchor),
            revert.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            cancel.widthAnchor.constraint(equalTo: revert.widthAnchor),
        ])
        view = root
        preferredContentSize = Self.size
    }

    static func summary(removed: Int, added: Int, why: String) -> String {
        func lines(_ n: Int) -> String { n == 1 ? "1 line" : "\(n) lines" }
        let change: String
        switch (removed, added) {
        case (0, 0): change = "This version is the same as the page now."
        case (_, 0): change = "Reverting takes out \(lines(removed)) (red)."
        case (0, _): change = "Reverting brings back \(lines(added)) (green)."
        default: change = "Reverting takes out \(lines(removed)) (red) and brings back \(lines(added)) (green)."
        }
        return "\(why). \(change) The page as it is now is kept as a version."
    }

    /// The diff's rows as text: unchanged lines secondary, removed ones red and
    /// struck through, added ones green, folds as a quiet centered line.
    static func attributed(_ items: [ParagraphDiff.Item]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 3
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        centered.paragraphSpacing = 3
        centered.paragraphSpacingBefore = 2
        func line(_ raw: String, _ attributes: [NSAttributedString.Key: Any]) {
            let s = readable(raw)
            if out.length > 0 { out.append(NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph])) }
            out.append(NSAttributedString(string: s.isEmpty ? " " : s, attributes: attributes))
        }
        for item in items {
            switch item {
            case .folded(let count):
                line(count == 1 ? "1 unchanged line" : "\(count) unchanged lines",
                     [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: centered])
            case .lines(let run):
                for s in run.lines {
                    switch run.kind {
                    case .same:
                        line(s, [.font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: paragraph])
                    case .removed:
                        line(s, [.font: font, .foregroundColor: NSColor.systemRed, .paragraphStyle: paragraph,
                                 .strikethroughStyle: NSUnderlineStyle.single.rawValue, .strikethroughColor: NSColor.systemRed,
                                 .backgroundColor: NSColor.systemRed.withAlphaComponent(0.08)])
                    case .added:
                        line(s, [.font: font, .foregroundColor: NSColor.systemGreen, .paragraphStyle: paragraph,
                                 .backgroundColor: NSColor.systemGreen.withAlphaComponent(0.08)])
                    }
                }
            }
        }
        return out
    }

    /// A line as you'd read it: the markdown stays (text is text), but a link's
    /// `|p:id` and an attachment's `(blob:…)` hash are left out.
    static func readable(_ line: String) -> String {
        line.replacing(/\|p:[A-Za-z0-9_:.-]+(#[^\]\n]*)?\]\]/, with: "]]").replacing(/\]\(blob:[0-9a-f]{64}\)/, with: "]")
    }

    @objc private func cancel(_ sender: Any?) {
        dismiss(sender)
    }

    @objc private func revert(_ sender: Any?) {
        dismiss(sender)
        onRevert()
    }
}
