import AppKit
import BitKit

/// Under the text: "Due today" (daily notes), "Linked from N pages" (Q-G:
/// always open) and "Mentioned in N pages" (3.17: a collapsed row that opens to the
/// unlinked mentions), as `PageFooterModel` has them. Stock controls only: checkbox,
/// disclosure and link-style buttons.
final class PageFooterView: NSView {
    var onOpenPage: ((String) -> Void)?
    var onOpenTasks: (() -> Void)?
    var onLinkMention: ((Mention) -> Void)?
    var onToggleMentions: (() -> Void)?
    private var agenda: [TaskItem] = []
    private var mentions: [Mention] = []
    private let stack = FooterColumn()
    private(set) var isEmpty = true

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 0, bottom: 0, right: 0)
        addSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// The height for a width, laid out once per content and width (the
    /// document lays out on every text-height change while a page opens).
    func fittingHeight(width: CGFloat) -> CGFloat {
        if let cached = fitted, abs(cached.width - width) < 0.5 { return cached.height }
        let height = stack.layOut(width: width)
        stack.frame = NSRect(x: 0, y: 0, width: width, height: height)
        fitted = (width, height + 8)
        return height + 8
    }
    private var fitted: (width: CGFloat, height: CGFloat)?

    func show(_ content: PageFooterModel.Content) {
        fitted = nil
        stack.removeArrangedSubviews()
        agenda = content.agenda ?? []
        mentions = content.mentions
        isEmpty = content.isEmpty
        guard !isEmpty else { return }
        stack.addArrangedSubview(separator())
        if !agenda.isEmpty {
            stack.addArrangedSubview(header(PageFooterModel.Content.agendaTitle, detail: content.agendaProgress))
            for (i, task) in content.agendaShown.enumerated() {
                var views: [NSView]
                if task.isRow {
                    // A dated collection row: the same checkbox (it marks the row done), its title opens it.
                    let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggle(_:)))
                    box.state = task.checked ? .on : .off
                    box.tag = i
                    let b = linkButton(task.text, id: task.page.id, small: false)
                    b.font = .systemFont(ofSize: NSFont.systemFontSize)
                    b.attributedTitle = NSAttributedString(string: task.text, attributes: [.foregroundColor: NSColor.labelColor, .font: b.font!])
                    let pair = NSStackView(views: [box, b])
                    pair.spacing = 0
                    views = [pair]
                } else {
                    let box = NSButton(checkboxWithTitle: task.text, target: self, action: #selector(toggle(_:)))
                    box.state = task.checked ? .on : .off
                    box.tag = i
                    box.lineBreakMode = .byTruncatingTail
                    views = [box]
                }
                if let repeats = task.repeats {
                    let r = NSImageView(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: repeats)!)
                    r.symbolConfiguration = .init(pointSize: NSFont.smallSystemFontSize, weight: .regular)
                    r.contentTintColor = .tertiaryLabelColor
                    r.toolTip = task.repeatsLabel
                    views.append(r)
                }
                views.append(linkButton(task.isRow ? (task.collection ?? "") : task.page.displayTitle, id: task.page.id, small: true))
                if let note = PageFooterModel.Content.overdueNote(task) {
                    let due = NSTextField(labelWithString: note)
                    due.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
                    due.textColor = .systemRed
                    views.append(due)
                }
                let row = NSStackView(views: views)
                row.spacing = 8
                stack.addArrangedSubview(row)
            }
            if let more = content.agendaMore { stack.addArrangedSubview(moreButton(more)) }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
        if !content.backlinks.isEmpty {
            stack.addArrangedSubview(header(content.backlinksTitle, detail: nil))
            for link in content.backlinks.prefix(PageFooterModel.Content.backlinkRows) {
                let title = linkButton(link.source.displayTitle, id: link.source.id, small: false)
                title.image = NSImage(systemSymbolName: link.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = link.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: link.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                // A link from a page-link property says which property.
                let context = NSTextField(wrappingLabelWithString: link.property.map { "\($0) property" } ?? link.context)
                context.textColor = .secondaryLabelColor
                context.font = .systemFont(ofSize: NSFont.systemFontSize)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let col = NSStackView(views: [title, context])
                col.orientation = .vertical
                col.alignment = .leading
                col.spacing = 2
                stack.addArrangedSubview(col)
                stack.setCustomSpacing(10, after: col)
            }
        }
        if !mentions.isEmpty {
            if let last = stack.arrangedSubviews.last, !(last is NSBox) { stack.setCustomSpacing(18, after: last) }
            let toggle = mentionsHeader(content.mentionsTitle, expanded: content.mentionsExpanded)
            stack.addArrangedSubview(toggle)
            if content.mentionsExpanded { stack.setCustomSpacing(10, after: toggle) }
            for (i, m) in mentions.prefix(PageFooterModel.Content.mentionRows).enumerated() where content.mentionsExpanded {
                let title = linkButton(m.source.displayTitle, id: m.source.id, small: false)
                title.image = NSImage(systemSymbolName: m.source.symbol, accessibilityDescription: nil)
                title.imagePosition = .imageLeading
                title.contentTintColor = m.source.tint ?? .secondaryLabelColor
                title.attributedTitle = NSAttributedString(string: m.source.displayTitle, attributes: [
                    .foregroundColor: NSColor.labelColor, .font: title.font!,
                ])
                let context = NSTextField(wrappingLabelWithString: "")
                context.attributedStringValue = Self.highlighted(m)
                context.maximumNumberOfLines = 2
                context.lineBreakMode = .byTruncatingTail
                let row = MentionRow(title: title, context: context, target: self, action: #selector(linkMention(_:)), tag: i)
                stack.addArrangedSubview(row)
                stack.setCustomSpacing(10, after: row)
            }
            stack.setCustomSpacing(18, after: stack.arrangedSubviews.last!)
        }
    }

    private func separator() -> NSView {
        let box = NSBox()
        box.boxType = .separator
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

    /// "Mentioned in 3 pages" with a disclosure triangle: the header's look, and a click on
    /// either opens or closes the list.
    private func mentionsHeader(_ text: String, expanded: Bool) -> NSView {
        let disclosure = NSButton(title: "", target: self, action: #selector(toggleMentions(_:)))
        disclosure.bezelStyle = .disclosure
        disclosure.setButtonType(.pushOnPushOff)
        disclosure.state = expanded ? .on : .off
        let label = NSButton(title: "", target: self, action: #selector(toggleMentions(_:)))
        label.isBordered = false
        label.attributedTitle = NSAttributedString(string: text.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        let row = NSStackView(views: [disclosure, label])
        row.spacing = 2
        return row
    }

    @objc private func toggleMentions(_ sender: NSButton) { onToggleMentions?() }

    private func linkButton(_ title: String, id: String, small: Bool) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(openPage(_:)))
        b.isBordered = false
        b.identifier = NSUserInterfaceItemIdentifier(id)
        b.font = small ? .systemFont(ofSize: NSFont.smallSystemFontSize) : .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        b.contentTintColor = small ? .tertiaryLabelColor : .labelColor
        if small { b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.tertiaryLabelColor, .font: b.font!]) }
        return b
    }

    /// "N more in Tasks" past the agenda's cap: a quiet link to Tasks.
    private func moreButton(_ title: String) -> NSButton {
        let b = NSButton(title: title, target: self, action: #selector(openTasks(_:)))
        b.isBordered = false
        b.font = .systemFont(ofSize: NSFont.systemFontSize)
        b.attributedTitle = NSAttributedString(string: title, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: b.font!])
        return b
    }

    @objc private func openTasks(_ sender: NSButton) { onOpenTasks?() }

    @objc private func openPage(_ sender: NSButton) {
        if let id = sender.identifier?.rawValue { onOpenPage?(id) }
    }

    /// The context line with the mention in the label color, the rest secondary.
    static func highlighted(_ m: Mention) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let out = NSMutableAttributedString(string: m.context, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: font])
        out.addAttributes([.foregroundColor: NSColor.labelColor, .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)],
                          range: NSRange(m.contextRange))
        return out
    }

    @objc private func linkMention(_ sender: NSButton) {
        guard mentions.indices.contains(sender.tag) else { return }
        sender.isEnabled = false
        onLinkMention?(mentions[sender.tag])
    }

    @objc private func toggle(_ sender: NSButton) {
        guard agenda.indices.contains(sender.tag) else { return }
        let task = agenda[sender.tag]
        Task { try? await App.store.toggle(task) }
    }
}

/// The footer's rows, top to bottom, laid out by frame, each measured alone
/// (a vertical `NSStackView`'s API, leading-aligned; a separator box spans
/// the width). One Auto Layout solve over a daily note's agenda, hundreds of
/// nested stacks, took seconds (perf audit).
final class FooterColumn: NSView {
    var spacing: CGFloat = 0
    var edgeInsets = NSEdgeInsets()
    private(set) var arrangedSubviews: [NSView] = []
    private var spacingAfter: [ObjectIdentifier: CGFloat] = [:]

    override var isFlipped: Bool { true }

    func addArrangedSubview(_ view: NSView) {
        arrangedSubviews.append(view)
        addSubview(view)
    }

    func setCustomSpacing(_ spacing: CGFloat, after view: NSView) {
        spacingAfter[ObjectIdentifier(view)] = spacing
    }

    func removeArrangedSubviews() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        arrangedSubviews = []
        spacingAfter = [:]
    }

    /// Places the rows for `width` (by their alignment rects, as a stack
    /// does); returns the height they take.
    func layOut(width: CGFloat) -> CGFloat {
        let inner = max(0, width - edgeInsets.left - edgeInsets.right)
        var y = edgeInsets.top
        for (i, view) in arrangedSubviews.enumerated() {
            if i > 0 { y += spacingAfter[ObjectIdentifier(arrangedSubviews[i - 1])] ?? spacing }
            let size = Self.alignmentSize(of: view, width: inner)
            view.frame = view.frame(forAlignmentRect: NSRect(x: edgeInsets.left, y: y, width: size.width, height: size.height))
            y += size.height
        }
        return y + edgeInsets.bottom
    }

    /// A row's own size (its alignment rect), at most `width` wide; wrapping
    /// labels in it wrap at `width`; a separator spans the width.
    private static func alignmentSize(of view: NSView, width: CGFloat) -> NSSize {
        wrapAt(width, in: view)
        let fit = view.fittingSize
        let insets = view.alignmentRectInsets
        let height = fit.height - insets.top - insets.bottom
        if let box = view as? NSBox, box.boxType == .separator { return NSSize(width: width, height: height) }
        if view is MentionRow { return NSSize(width: width, height: height) }
        return NSSize(width: min(fit.width - insets.left - insets.right, width), height: height)
    }

    private static func wrapAt(_ width: CGFloat, in view: NSView) {
        if let field = view as? NSTextField, field.maximumNumberOfLines != 1, field.cell?.wraps == true {
            field.preferredMaxLayoutWidth = width
        }
        view.subviews.forEach { wrapAt(width, in: $0) }
    }
}

/// An unlinked mention (D-29): the page, the line it's in, and Link as a quiet
/// glyph at the row's trailing edge, shown while the pointer is over the row or
/// the button has the keyboard focus (it stays in the key view loop while hidden).
final class MentionRow: NSView {
    private let link = FocusButton()
    private var hovering = false { didSet { update() } }

    init(title: NSButton, context: NSTextField, target: AnyObject, action: Selector, tag: Int) {
        super.init(frame: .zero)
        link.image = NSImage(systemSymbolName: "link.badge.plus", accessibilityDescription: "Link")
        link.isBordered = false
        link.imagePosition = .imageOnly
        link.contentTintColor = .secondaryLabelColor
        link.toolTip = "Link"
        link.target = target
        link.action = action
        link.tag = tag
        link.onFocus = { [weak self] in self?.update() }
        let col = NSStackView(views: [title, context])
        col.orientation = .vertical
        col.alignment = .leading
        col.spacing = 2
        for v in [col, link] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            col.topAnchor.constraint(equalTo: topAnchor),
            col.bottomAnchor.constraint(equalTo: bottomAnchor),
            col.leadingAnchor.constraint(equalTo: leadingAnchor),
            col.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: link.leadingAnchor, constant: -8),
            link.trailingAnchor.constraint(equalTo: trailingAnchor),
            link.centerYAnchor.constraint(equalTo: title.centerYAnchor),
        ])
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    private func update() {
        link.alphaValue = hovering || link.hasFocus ? 1 : 0
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
}

/// A button that says when it gains or loses the keyboard focus.
final class FocusButton: NSButton {
    var onFocus: (() -> Void)?
    private(set) var hasFocus = false

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { hasFocus = true; onFocus?() }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { hasFocus = false; onFocus?() }
        return ok
    }
}
