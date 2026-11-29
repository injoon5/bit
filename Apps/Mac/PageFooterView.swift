import AppKit
import BitKit

/// Under the text: "Due today" (daily notes) and "Linked from N pages" (Q-G:
/// always open). Stock controls only: checkbox buttons and link-style buttons.
final class PageFooterView: NSView {
    var onOpenPage: ((String) -> Void)?
    var onLinkMention: ((Mention) -> Void)?
    private var mentions: [Mention] = []
    private let stack = NSStackView()
    private(set) var isEmpty = true

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func fittingHeight(width: CGFloat) -> CGFloat {
        frame.size.width = width
        layoutSubtreeIfNeeded()
        return stack.fittingSize.height + 8
    }

    func update(backlinks: [Backlink], agenda: [TaskItem]?, mentions: [Mention], isDaily: Bool) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        self.mentions = mentions
        isEmpty = backlinks.isEmpty && (agenda?.isEmpty ?? true) && mentions.isEmpty
        guard !isEmpty else { return }
        stack.addArrangedSubview(separator())
        if let agenda, !agenda.isEmpty {
            let done = agenda.filter(\.checked).count
            stack.addArrangedSubview(header("Due today", detail: "\(done) of \(agenda.count)"))
            for task in agenda {
                let overdue = (task.due ?? "9999") < DailyNotes.today() && !task.checked
                var views: [NSView]
                if task.isRow {
                    // A dated collection row: the same checkbox (it marks the row done), its title opens it.
                    let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleRow(_:)))
                    box.state = task.checked ? .on : .off
                    box.identifier = NSUserInterfaceItemIdentifier(task.page.id)
                    let b = linkButton(task.text, id: task.page.id, small: false)
                    b.font = .systemFont(ofSize: NSFont.systemFontSize)
                    b.attributedTitle = NSAttributedString(string: task.text, attributes: [.foregroundColor: NSColor.labelColor, .font: b.font!])
                    let pair = NSStackView(views: [box, b])
                    pair.spacing = 0
                    views = [pair]
                } else {
                    let box = NSButton(checkboxWithTitle: task.text, target: self, action: #selector(toggle(_:)))
                    box.state = task.checked ? .on : .off
                    box.identifier = NSUserInterfaceItemIdentifier("\(task.page.id)\n\(task.line)")
                    box.lineBreakMode = .byTruncatingTail
                    views = [box]
                }
                if let repeats = task.repeats {
                    let r = NSImageView(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: repeats)!)
                    r.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize, weight: .regular)
                    r.contentTintColor = .tertiaryLabelColor
                    r.toolTip = repeats.prefix(1).capitalized + repeats.dropFirst()
                    views.append(r)
                }
                views.append(linkButton(task.isRow ? (task.collection ?? "") : task.page.displayTitle, id: task.page.id, small: true))
                if overdue {
                    let due = NSTextField(labelWithString: "due \(DailyNotes.dueWords(task.due!, midSentence: true))")
                    due.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                    due.textColor = .systemRed
                    views.append(due)
                }
                let row = NSStackView(views: views)
                row.spacing = 8
                stack.addArrangedSubview(row)
            }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
        if !backlinks.isEmpty {
            let pages = Set(backlinks.map(\.source.id)).count
            stack.addArrangedSubview(header(pages == 1 ? "Linked from 1 page" : "Linked from \(pages) pages", detail: nil))
            for link in backlinks.prefix(30) {
                let title = linkButton(link.source.displayTitle, id: link.source.id, small: false)
                title.image = NSImage(systemSymbolName: link.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = link.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: link.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                let context = NSTextField(wrappingLabelWithString: link.context)
                context.textColor = .secondaryLabelColor
                context.font = .systemFont(ofSize: NSFont.systemFontSize)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let col = NSStackView(views: [title, context])
                col.orientation = .vertical
                col.alignment = .leading
                col.spacing = 2
                stack.addArrangedSubview(col)
                context.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(10, after: col)
            }
        }
        if !mentions.isEmpty {
            if let last = stack.arrangedSubviews.last, !(last is NSBox) { stack.setCustomSpacing(18, after: last) }
            stack.addArrangedSubview(header("Unlinked mentions", detail: "\(mentions.count)"))
            for (i, m) in mentions.prefix(20).enumerated() {
                let title = linkButton(m.source.displayTitle, id: m.source.id, small: false)
                title.image = NSImage(systemSymbolName: m.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = m.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: m.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                let link = NSButton(title: "Link", target: self, action: #selector(linkMention(_:)))
                link.bezelStyle = .push
                link.controlSize = .small
                link.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                link.tag = i
                let top = NSStackView(views: [title, link])
                top.spacing = 8
                let context = NSTextField(wrappingLabelWithString: "")
                context.attributedStringValue = Self.highlighted(m.context, m.text)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let col = NSStackView(views: [top, context])
                col.orientation = .vertical
                col.alignment = .leading
                col.spacing = 2
                stack.addArrangedSubview(col)
                context.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor).isActive = true
                stack.setCustomSpacing(10, after: col)
            }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
        box.translatesAutoresizingMaskIntoConstraints = false
        box.widthAnchor.constraint(equalToConstant: 2000).priority = .defaultLow
        return box
    }

    private func header(_ text: String, detail: String?) -> NSView {
        let label = NSTextField(labelWithString: text.uppercased())
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        guard let detail else { return label }
        let d = NSTextField(labelWithString: detail)
        d.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        d.textColor = .tertiaryLabelColor
        return NSStackView(views: [label, d])
    }

    private func linkButton(_ title: String, id: String, small: Bool) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(openPage(_:)))
        b.isBordered = false
        b.identifier = NSUserInterfaceItemIdentifier(id)
        b.font = small ? .systemFont(ofSize: NSFont.smallSystemFontSize) : .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        b.contentTintColor = small ? .tertiaryLabelColor : .labelColor
        if small { b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.tertiaryLabelColor, .font: b.font!]) }
        return b
    }

    @objc private func openPage(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpenPage?(id) }
    }

    /// The context line with the mention in the label color, the rest secondary.
    static func highlighted(_ context: String, _ text: String) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let out = NSMutableAttributedString(string: context, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: font])
        let r = (context as NSString).range(of: text, options: .caseInsensitive)
        if r.location != NSNotFound {
            out.addAttributes([.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)], range: r)
        }
        return out
    }

    @objc private func linkMention(_ sender: NSButton) {
        guard mentions.indices.contains(sender.tag) else { return }
        sender.isEnabled = false
        onLinkMention?(mentions[sender.tag])
    }

    @objc private func toggleRow(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        let done = sender.state == .on
        Task { try? await App.store.setRowDone(id, done) }
    }

    @objc private func toggle(_ sender: NSButton) {
        guard let parts = sender.identifier?.rawValue.split(separator: "\n"), parts.count == 2, let line = Int(parts[1]) else { return }
        let id = String(parts[0])
        Task { try? await App.store.toggleTask(id, line: line) }
    }
}
