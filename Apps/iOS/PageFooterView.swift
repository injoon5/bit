import UIKit
import BitKit

/// Under the text: "Due today" (daily notes), "Linked from N pages" and
/// "Mentioned in N pages" (3.17: collapsed until tapped), each with its own rows.
final class PageFooterView: UIView {
    var onOpenPage: ((String) -> Void)?
    var onOpenTasks: (() -> Void)?
    var onLinkMention: ((Mention) -> Void)?
    var onToggleMentions: (() -> Void)?
    private let stack = FooterColumn()
    private(set) var isEmpty = true

    init() {
        super.init(frame: .zero)
        stack.spacing = 8
        stack.topInset = 20
        addSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The height for a width, laid out once per content and width (the
    /// editor lays the footer out on every content-size change).
    func fittingHeight(width: CGFloat) -> CGFloat {
        if let cached = fitted, abs(cached.width - width) < 0.5 { return cached.height }
        let height = stack.layOut(width: width)
        stack.frame = CGRect(x: 0, y: 0, width: width, height: height)
        fitted = (width, height)
        return height
    }
    private var fitted: (width: CGFloat, height: CGFloat)?

    func show(_ content: PageFooterModel.Content) {
        fitted = nil
        stack.removeArrangedSubviews()
        isEmpty = content.isEmpty
        guard !isEmpty else { return }
        let line = UIView()
        line.backgroundColor = .separator
        line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        stack.addArrangedSubview(line)
        if let agenda = content.agenda, !agenda.isEmpty {
            stack.addArrangedSubview(header(PageFooterModel.Content.agendaTitle, detail: content.agendaProgress))
            for task in content.agendaShown { stack.addArrangedSubview(agendaRow(task)) }
            if let more = content.agendaMore { stack.addArrangedSubview(moreRow(more)) }
        }
        if !content.backlinks.isEmpty {
            if stack.arrangedSubviews.count > 1 { stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!) }
            stack.addArrangedSubview(header(content.backlinksTitle, detail: nil))
            for link in content.backlinks.prefix(PageFooterModel.Content.backlinkRows) {
                let b = sourceButton(link.source, context: NSAttributedString(string: link.context, attributes: [.foregroundColor: UIColor.secondaryLabel]))
                stack.addArrangedSubview(b)
            }
        }
        if !content.mentions.isEmpty {
            if stack.arrangedSubviews.count > 1 { stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!) }
            stack.addArrangedSubview(mentionsHeader(content.mentionsTitle, expanded: content.mentionsExpanded))
            guard content.mentionsExpanded else { return }
            for m in content.mentions.prefix(PageFooterModel.Content.mentionRows) { stack.addArrangedSubview(mentionRow(m)) }
        }
    }

    /// A task due today: the editor's square box (your note: not a radio
    /// circle), its text, where it's from; a repeating one shows ↻. A dated
    /// collection row shows its page icon and opens on a tap.
    private func agendaRow(_ task: TaskItem) -> UIView {
        var config = UIButton.Configuration.plain()
        config.image = task.isRow ? UIImage(systemName: task.page.symbol) : BitLook.taskBox(checked: task.checked)
        config.imagePadding = 10
        config.title = task.text
        // A daily note's task with a date says Journal (its long title and the
        // date read twice: "Monday, November 16, due Nov 16"), as in Tasks.
        let source = task.isRow ? task.collection ?? ""
            : task.page.kind == .daily && task.due != nil ? (task.page.dailyDate == task.due ? "" : Place.journal.title ?? "Journal")
            : task.page.displayTitle
        let sub = NSMutableAttributedString(string: source, attributes: [.foregroundColor: UIColor.secondaryLabel])
        if let note = PageFooterModel.Content.overdueNote(task) {
            sub.append(NSAttributedString(string: source.isEmpty ? "" : ", ", attributes: [.foregroundColor: UIColor.secondaryLabel]))
            sub.append(NSAttributedString(string: note, attributes: [.foregroundColor: UIColor.systemRed]))
        }
        sub.addAttribute(.font, value: UIFont.preferredFont(forTextStyle: .footnote), range: NSRange(location: 0, length: sub.length))
        config.attributedSubtitle = sub.length > 0 ? AttributedString(sub) : nil
        config.contentInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
        config.baseForegroundColor = task.checked ? .secondaryLabel : .label
        config.titleAlignment = .leading
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            if task.isRow { self?.onOpenPage?(task.page.id); return }
            Haptics.tick()
            Task { try? await App.store.toggle(task) }
        })
        if task.isRow { b.configuration?.imageColorTransformer = .init { _ in .secondaryLabel } }
        b.contentHorizontalAlignment = .leading
        b.accessibilityValue = task.isRow ? nil : task.checked ? "Done" : "Not done"
        guard let symbol = UIImageView.repeatSymbol(for: task) else { return b }
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [b, symbol])
        row.alignment = .center
        row.spacing = 8
        return row
    }

    /// "N more in Tasks" past the agenda's cap: a quiet row that opens Tasks.
    private func moreRow(_ title: String) -> UIButton {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.contentInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
        config.baseForegroundColor = .secondaryLabel
        config.titleAlignment = .leading
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onOpenTasks?() })
        b.contentHorizontalAlignment = .leading
        return b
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
    /// primary color, then Link (writes `[[text|p:id]]`).
    private func mentionRow(_ m: Mention) -> UIView {
        let context = NSMutableAttributedString(string: m.context, attributes: [
            .foregroundColor: UIColor.secondaryLabel, .font: UIFont.preferredFont(forTextStyle: .body)])
        context.addAttributes([.foregroundColor: UIColor.label,
                               .font: UIFont.preferredFont(forTextStyle: .body).withWeight(.semibold)], range: NSRange(m.contextRange))
        let open = sourceButton(m.source, context: context)
        // A quiet glyph at the row's end, not a push button that outweighs the mention (D-29).
        var lc = UIButton.Configuration.plain()
        lc.image = UIImage(systemName: "link.badge.plus", withConfiguration: UIImage.SymbolConfiguration(textStyle: .body))
        lc.baseForegroundColor = .secondaryLabel
        lc.contentInsets = .zero
        let link = UIButton(configuration: lc, primaryAction: UIAction { [weak self] _ in
            Haptics.tick()
            self?.onLinkMention?(m)
        })
        link.contentHorizontalAlignment = .trailing
        link.accessibilityLabel = "Link “\(m.text)” in \(m.source.displayTitle)"
        link.widthAnchor.constraint(equalToConstant: 44).isActive = true
        link.heightAnchor.constraint(equalToConstant: 44).isActive = true
        link.setContentHuggingPriority(.required, for: .horizontal)
        link.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [open, link])
        row.alignment = .center
        row.spacing = 4
        return row
    }

    /// "Mentioned in 3 pages" in the header's look with a chevron after it; a tap opens or
    /// closes the list.
    private func mentionsHeader(_ text: String, expanded: Bool) -> UIButton {
        var config = UIButton.Configuration.plain()
        let font = UIFont.preferredFont(forTextStyle: .footnote).withWeight(.semibold)
        config.attributedTitle = AttributedString(text.uppercased(), attributes: AttributeContainer([.font: font]))
        config.image = UIImage(systemName: expanded ? "chevron.down" : "chevron.right",
                               withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
        config.imagePlacement = .trailing
        config.imagePadding = 4
        config.baseForegroundColor = .secondaryLabel
        config.contentInsets = .init(top: 6, leading: 0, bottom: 6, trailing: 0)
        let b = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onToggleMentions?() })
        b.contentHorizontalAlignment = .leading
        return b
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

/// The footer's rows, top to bottom, each the full width, laid out by frame
/// and measured alone (a vertical `UIStackView`'s API). One Auto Layout
/// fitting pass over a daily note's agenda, hundreds of rows, cost a quarter
/// of a second (perf audit).
final class FooterColumn: UIView {
    var spacing: CGFloat = 0
    var topInset: CGFloat = 0
    private(set) var arrangedSubviews: [UIView] = []
    private var spacingAfter: [ObjectIdentifier: CGFloat] = [:]

    func addArrangedSubview(_ view: UIView) {
        arrangedSubviews.append(view)
        addSubview(view)
    }

    func setCustomSpacing(_ spacing: CGFloat, after view: UIView) {
        spacingAfter[ObjectIdentifier(view)] = spacing
    }

    func removeArrangedSubviews() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        arrangedSubviews = []
        spacingAfter = [:]
    }

    /// Places the rows for `width`; returns the height they take.
    func layOut(width: CGFloat) -> CGFloat {
        var y = topInset
        for (i, view) in arrangedSubviews.enumerated() {
            if i > 0 { y += spacingAfter[ObjectIdentifier(arrangedSubviews[i - 1])] ?? spacing }
            let height = Self.height(of: view, width: width)
            view.frame = CGRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        return y
    }

    /// A configuration button's Auto Layout fitting height leaves out a
    /// subtitle under a wrapped title (the next row drew over it), so a
    /// button, alone or before a row's trailing glyph, is measured by
    /// `sizeThatFits` at the width it gets.
    private static func height(of view: UIView, width: CGFloat) -> CGFloat {
        if view is UIButton { return view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height }
        if let row = view as? UIStackView, row.axis == .horizontal, let button = row.arrangedSubviews.first as? UIButton {
            let rest = row.arrangedSubviews.dropFirst()
            let sizes = rest.map { $0.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize) }
            let trailing = sizes.reduce(0) { $0 + $1.width + row.spacing }
            let heights = sizes.map(\.height) + [height(of: button, width: width - trailing)]
            return heights.max() ?? 0
        }
        return view.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required,
                                            verticalFittingPriority: .fittingSizeLevel).height
    }
}
