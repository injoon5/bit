import UIKit
import BitKit

/// Under the text: "Due today" (daily notes), "Linked from N pages" and
/// "Unlinked Mentions" (4-1), each with its own rows.
final class PageFooterView: UIView {
    var onOpenPage: ((String) -> Void)?
    var onLinkMention: ((Mention) -> Void)?
    private let stack = UIStackView()
    private(set) var isEmpty = true

    init() {
        super.init(frame: .zero)
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func update(backlinks: [Backlink], agenda: [TaskItem]?, mentions: [Mention] = []) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        isEmpty = backlinks.isEmpty && (agenda?.isEmpty ?? true) && mentions.isEmpty
        guard !isEmpty else { return }
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        stack.addArrangedSubview(line)
        if let agenda, !agenda.isEmpty {
            stack.addArrangedSubview(header("Due today", detail: "\(agenda.filter(\.checked).count) of \(agenda.count)"))
            for task in agenda { stack.addArrangedSubview(agendaRow(task)) }
        }
        if !backlinks.isEmpty {
            let pages = Set(backlinks.map(\.source.id)).count
            if stack.arrangedSubviews.count > 1 { stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!) }
            stack.addArrangedSubview(header(pages == 1 ? "Linked from 1 page" : "Linked from \(pages) pages", detail: nil))
            for link in backlinks.prefix(30) {
                let b = sourceButton(link.source, context: NSAttributedString(string: link.context, attributes: [.foregroundColor: UIColor.secondaryLabel]))
                stack.addArrangedSubview(b)
            }
        }
        if !mentions.isEmpty {
            if stack.arrangedSubviews.count > 1 { stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!) }
            stack.addArrangedSubview(header("Unlinked Mentions", detail: "\(mentions.count)"))
            for m in mentions.prefix(30) { stack.addArrangedSubview(mentionRow(m)) }
        }
    }

    /// A task due today: the editor's square box (your note: not a radio
    /// circle), its text, where it's from; a repeating one shows ↻. A dated
    /// collection row shows its page icon and opens on a tap.
    private func agendaRow(_ task: TaskItem) -> UIView {
        var config = UIButton.Configuration.plain()
        let overdue = (task.due ?? "9999") < DailyNotes.today() && !task.checked
        config.image = task.isRow ? UIImage(systemName: task.page.icon ?? "doc.text") : BitLook.taskBox(checked: task.checked)
        config.imagePadding = 10
        config.title = task.text
        let source = task.isRow ? task.collection ?? "" : task.page.displayTitle
        let sub = NSMutableAttributedString(string: source, attributes: [.foregroundColor: UIColor.secondaryLabel])
        if overdue, let due = task.due {
            sub.append(NSAttributedString(string: source.isEmpty ? "" : ", ", attributes: [.foregroundColor: UIColor.secondaryLabel]))
            let words = BitLook.dueWords(due)
            let inline = ["Today", "Tomorrow", "Yesterday"].contains(words) ? words.lowercased() : words
            sub.append(NSAttributedString(string: "due \(inline)", attributes: [.foregroundColor: UIColor.systemRed]))
        }
        sub.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .footnote), range: NSRange(location: 0, length: sub.length))
        config.attributedSubtitle = sub.length > 0 ? AttributedString(sub) : nil
        config.contentInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
        config.baseForegroundColor = task.checked ? .secondaryLabel : .label
        config.titleAlignment = .leading
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            if task.isRow { self?.onOpenPage?(task.page.id); return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { try? await App.store.toggleTask(task.page.id, line: task.line) }
        })
        if task.isRow { b.configuration?.imageColorTransformer = .init { _ in .secondaryLabel } }
        b.contentHorizontalAlignment = .leading
        b.accessibilityValue = task.isRow ? nil : task.checked ? "Done" : "Not done"
        guard task.repeats != nil else { return b }
        let symbol = UIImageView(image: UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)))
        symbol.tintColor = .tertiaryLabel
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.accessibilityLabel = "Repeats \(task.repeats ?? "")"
        let row = UIStackView(arrangedSubviews: [b, symbol])
        row.alignment = .center
        row.spacing = 8
        return row
    }

    private func sourceButton(_ source: PageSummary, context: NSAttributedString) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(systemName: source.symbol)
        config.imagePadding = 8
        config.title = source.displayTitle
        config.attributedSubtitle = AttributedString(context)
        config.subtitleLineBreakMode = .byTruncatingTail
        config.contentInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
        config.baseForegroundColor = .label
        config.titleTextAttributesTransformer = .init { a in
            var a = a
            a.font = .preferredFont(forTextStyle: .body).withWeight(.medium)
            return a
        }
        let id = source.id
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onOpenPage?(id) })
        let tint = source.tint ?? .secondaryLabel
        b.configuration?.imageColorTransformer = .init { _ in tint }
        b.contentHorizontalAlignment = .leading
        return b
    }

    /// An unlinked mention: the source and its line with the name in the
    /// primary color, then Link (writes `[[text|p:id]]`, M5-6).
    private func mentionRow(_ m: Mention) -> UIView {
        let context = NSMutableAttributedString(string: m.context, attributes: [
            .foregroundColor: UIColor.secondaryLabel, .font: UIFont.preferredFont(forTextStyle: .body)])
        let r = (m.context as NSString).range(of: m.text, options: .caseInsensitive)
        if r.location != NSNotFound {
            context.addAttributes([.foregroundColor: UIColor.label,
                                   .font: UIFont.preferredFont(forTextStyle: .body).withWeight(.semibold)], range: r)
        }
        let open = sourceButton(m.source, context: context)
        var lc = UIButton.Configuration.gray()
        lc.title = "Link"
        lc.cornerStyle = .capsule
        lc.buttonSize = .small
        let link = UIButton(configuration: lc, primaryAction: UIAction { [weak self] _ in self?.onLinkMention?(m) })
        link.accessibilityLabel = "Link “\(m.text)” in \(m.source.displayTitle)"
        link.setContentHuggingPriority(.required, for: .horizontal)
        link.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [open, link])
        row.alignment = .center
        row.spacing = 12
        return row
    }

    private func header(_ text: String, detail: String?) -> UIView {
        let label = UILabel()
        label.text = text.uppercased()
        label.font = .preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        label.textColor = .secondaryLabel
        guard let detail else { return label }
        let d = UILabel()
        d.text = detail
        d.font = .monospacedDigitSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
        d.textColor = .tertiaryLabel
        let row = UIStackView(arrangedSubviews: [label, d, UIView()])
        row.spacing = 8
        return row
    }
}
