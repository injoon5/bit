import UIKit
import VisionKit
import BitKit
import BitTextKit

/// The keyboard's tool row (Q10). It's a clear view, not a keyboard-style `UIInputView`, so the
/// glass buttons float over the page instead of sitting on a black strip; `FormattingBarHost`
/// places it above the keyboard, so the text scrolls under it. While completing, the row shows
/// suggestions.
///
/// Seven 44 pt slots fill an iPhone's width, so it holds:
/// - Link, Heading, Task and Bold: they never move.
/// - One slot that follows the selection (ideas 2D): Attach in text (Indent where a screen has
///   no attachments), Indent in a list, Expand Selection over words, Indent with the list
///   commands over several lines, Add Row on a table, a backtick in code. Touch and hold gives
///   the rest (Outdent, Shrink Selection, Add Column…), as Indent always has.
/// - Undo (touch and hold for Redo), then Hide Keyboard at the edge. Undo and Redo share one
///   button: a second one doesn't fit, and a sideways swipe on the bar moves the caret.
///
/// The bar's gestures (ideas 2B), from any of its buttons: a sideways drag moves the caret
/// (by words when fast) with the loupe; touch, hold, then drag selects; a swipe up or down
/// moves the line or block.
final class FormattingBar: UIView, UIScrollViewDelegate {
    static let height: CGFloat = 52
    weak var textView: BitTextView? {
        didSet {
            textView?.onSelectionChange = { [weak self] in self?.textChanged() }
            textChanged()
        }
    }
    var onPick: ((CompletionItem) -> Void)?

    enum Attach { case photos, files, camera, scan, drawing }
    var onAttach: ((Attach) -> Void)?
    /// Attachments (the journal stream and collection pages have none): its slot shows Indent.
    var showsAttach = true { didSet { updateContext() } }

    /// The buttons' glass is drawn together (iOS 26 glass container): they
    /// sample the page as one surface and morph as the tools and the
    /// suggestions swap, instead of seven glass views each on its own.
    private let glass: UIVisualEffectView = {
        let container = UIGlassContainerEffect()
        // Below the 8 pt between the buttons: at rest they stay separate circles.
        container.spacing = 4
        return UIVisualEffectView(effect: container)
    }()
    private let tools = UIStackView()
    private let strip = UIScrollView()
    /// The strip's ends fade where more pills run on past them, so a pill going
    /// under the edge (or under New) fades out instead of being cut.
    private let stripFade = CAGradientLayer()
    private static let fadeWidth: CGFloat = 24
    private let stack = UIStackView()
    /// "New page" / "Create “…”", pinned at the trailing end while completing a link.
    private let create = UIButton(configuration: .glass())
    private var createItem: CompletionItem?
    private var items: [CompletionItem] = []
    /// The strip ends at the create button while it shows, else at the screen's edge (no cut-off pill short of it).
    private lazy var stripToCreate = strip.trailingAnchor.constraint(equalTo: create.leadingAnchor, constant: -4)
    private lazy var stripToEdge = strip.trailingAnchor.constraint(equalTo: trailingAnchor)

    /// The context slot's buttons: one shows at a time.
    private var contextButtons: [BarContext: UIButton] = [:]
    private var attachButton: UIButton!
    private var undoButton: UIButton!
    private var shownContext: BarContext?
    private var undoObservers: [any NSObjectProtocol] = []

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.height))
        backgroundColor = .clear
        autoresizingMask = .flexibleWidth
        let t = { [weak self] in self?.textView }

        let left = [
            Self.button(title: "[[", label: "Link to page") { t()?.insertPageLink() },
            Self.button(title: "#", label: "Heading") { t()?.formatHeading() },
            Self.button(symbol: "checklist", label: "Task") { t()?.formatTask() },
            Self.button(symbol: "bold", label: "Bold") { t()?.toggleBoldface(nil) },
        ]

        // The context slot.
        let indent = Self.button(symbol: "increase.indent", label: "Indent") { t()?.indent(outdent: false) }
        // Long-press for the opposite: a stock menu on the same button.
        indent.menu = UIMenu(children: [
            UIAction(title: "Outdent", image: UIImage(systemName: "decrease.indent")) { _ in t()?.indent(outdent: true) },
            UIAction(title: "Indent", image: UIImage(systemName: "increase.indent")) { _ in t()?.indent(outdent: false) },
        ])
        indent.accessibilityHint = "Touch and hold to outdent"
        let lines = Self.button(symbol: "increase.indent", label: "Indent") { t()?.indent(outdent: false) }
        lines.menu = UIMenu(children: [
            UIMenu(options: .displayInline, children: [
                UIAction(title: "Make List", image: UIImage(systemName: "list.bullet")) { _ in t()?.makeList(.bullets) },
                UIAction(title: "Make Tasks", image: UIImage(systemName: "checklist")) { _ in t()?.makeList(.tasks) },
                UIAction(title: "Make Numbered List", image: UIImage(systemName: "list.number")) { _ in t()?.makeList(.numbered) },
            ]),
            UIAction(title: "Outdent", image: UIImage(systemName: "decrease.indent")) { _ in t()?.indent(outdent: true) },
            UIAction(title: "Indent", image: UIImage(systemName: "increase.indent")) { _ in t()?.indent(outdent: false) },
        ])
        let expand = Self.button(symbol: "selection.pin.in.out", label: "Expand Selection") { _ = t()?.expandSelection() }
        expand.menu = UIMenu(children: [
            UIAction(title: "Shrink Selection") { _ in _ = t()?.shrinkSelection() },
            UIAction(title: "Expand Selection") { _ in _ = t()?.expandSelection() },
        ])
        let table = Self.button(symbol: "tablecells", label: "Add Row") { t()?.extendTable(column: false) }
        table.menu = UIMenu(children: [
            UIAction(title: "Add Column", image: UIImage(systemName: "rectangle.split.3x1")) { _ in t()?.extendTable(column: true) },
            UIAction(title: "Add Row", image: UIImage(systemName: "rectangle.split.1x2")) { _ in t()?.extendTable(column: false) },
        ])
        let tick = Self.button(title: "`", label: "Backtick") { t()?.insertText("`") }
        // Photo or file (your note): a stock menu straight from the button; touch and hold
        // goes straight to Scan Document, as in Bear.
        let attach = Self.button(symbol: "photo.badge.plus", label: "Add photo or file") {}
        attach.showsMenuAsPrimaryAction = true
        attach.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.attachItems() ?? []) }])
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(attachHeld(_:)))
        hold.minimumPressDuration = 0.5
        attach.addGestureRecognizer(hold)
        attachButton = attach
        contextButtons = [.text: attach, .list: indent, .lines: lines, .selection: expand, .table: table, .code: tick]

        // Undo, Redo on hold; enabled from the text's own undo manager.
        let undo = Self.button(symbol: "arrow.uturn.backward", label: "Undo") { [weak self] in self?.undo(redo: false) }
        undo.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            let manager = self?.textView?.undoManager
            let redo = UIAction(title: manager?.redoMenuItemTitle ?? "Redo", image: UIImage(systemName: "arrow.uturn.forward")) { _ in self?.undo(redo: true) }
            if manager?.canRedo != true { redo.attributes = .disabled }
            let undo = UIAction(title: manager?.undoMenuItemTitle ?? "Undo", image: UIImage(systemName: "arrow.uturn.backward")) { _ in self?.undo(redo: false) }
            if manager?.canUndo != true { undo.attributes = .disabled }
            done([redo, undo])
        }])
        undo.accessibilityHint = "Touch and hold to redo"
        undoButton = undo

        let hide = Self.button(symbol: "keyboard.chevron.compact.down", label: "Hide keyboard") { t()?.resignFirstResponder() }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        for v in left + [attach, indent, lines, expand, table, tick] + [spacer, undo, hide] { tools.addArrangedSubview(v) }
        tools.axis = .horizontal
        tools.spacing = 8
        tools.alignment = .center
        tools.translatesAutoresizingMaskIntoConstraints = false
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glass)
        let content = glass.contentView
        content.addSubview(tools)

        stack.axis = .horizontal
        stack.spacing = 8
        // Pills of one and two lines line up at the top (your note).
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        strip.showsHorizontalScrollIndicator = false
        strip.alwaysBounceHorizontal = true
        strip.clipsToBounds = true
        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.delegate = self
        stripFade.startPoint = CGPoint(x: 0, y: 0.5)
        stripFade.endPoint = CGPoint(x: 1, y: 0.5)
        strip.layer.mask = stripFade
        strip.addSubview(stack)
        content.addSubview(strip)

        create.configuration?.image = UIImage(systemName: "plus")
        create.configuration?.preferredSymbolConfigurationForImage = .init(pointSize: 15, weight: .semibold)
        create.configuration?.imagePadding = 6
        create.configuration?.cornerStyle = .capsule
        create.configuration?.titleLineBreakMode = .byTruncatingTail
        create.addAction(UIAction { [weak self] _ in
            if let item = self?.createItem { self?.onPick?(item) }
        }, for: .primaryActionTriggered)
        create.translatesAutoresizingMaskIntoConstraints = false
        create.setContentCompressionResistancePriority(.required, for: .horizontal)
        content.addSubview(create)

        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            tools.centerYAnchor.constraint(equalTo: centerYAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor, constant: 4),
            stack.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor, constant: -8),
            create.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            create.centerYAnchor.constraint(equalTo: centerYAnchor),
            create.heightAnchor.constraint(equalToConstant: 44),
            create.widthAnchor.constraint(lessThanOrEqualToConstant: 170),
        ])
        strip.isHidden = true
        create.isHidden = true
        stripToEdge.isActive = true
        installGestures()
        updateContext()
        for name in [NSNotification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            undoObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let manager = (note.object as AnyObject?).map(ObjectIdentifier.init)
                MainActor.assumeIsolated {
                    guard let self, let own = self.textView?.undoManager, manager == ObjectIdentifier(own) else { return }
                    self.updateUndo()
                }
            })
        }
    }

    isolated deinit {
        for o in undoObservers { NotificationCenter.default.removeObserver(o) }
    }

    /// Every tool is the same 44 pt glass circle (the system's control size) with its glyph
    /// centered, so symbols with uneven optical weight ([[, the checklist) still line up.
    private static func button(title: String? = nil, symbol: String? = nil, label: String, _ action: @escaping () -> Void) -> UIButton {
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        if let title {
            config.attributedTitle = AttributedString(title, attributes: AttributeContainer([
                .font: UIFont.monospacedSystemFont(ofSize: 17, weight: .semibold)]))
        }
        if let symbol {
            config.image = UIImage(systemName: symbol)
            config.preferredSymbolConfigurationForImage = .init(pointSize: 17, weight: .medium)
        }
        config.contentInsets = .zero
        let b = UIButton(configuration: config, primaryAction: UIAction { _ in action() })
        b.accessibilityLabel = label
        b.contentHorizontalAlignment = .center
        b.contentVerticalAlignment = .center
        NSLayoutConstraint.activate([
            b.widthAnchor.constraint(equalToConstant: 44),
            b.heightAnchor.constraint(equalToConstant: 44),
        ])
        return b
    }

    /// Touches between the buttons fall through to the page under the bar.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The suggestion strip scrolls, so it takes the whole row.
        guard strip.isHidden else { return super.point(inside: point, with: event) }
        let p = convert(point, to: tools)
        return tools.arrangedSubviews.contains { !$0.isHidden && $0 is UIControl && $0.frame.insetBy(dx: -4, dy: -6).contains(p) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateStripFade()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateStripFade() }

    /// The mask covers what the strip shows (its bounds move as it scrolls); each end
    /// fades only while pills go on past it.
    private func updateStripFade() {
        let b = strip.bounds
        guard b.width > 0 else { return }
        let w = min(Self.fadeWidth / b.width, 0.5)
        let before = b.minX > 0.5
        let after = strip.contentSize.width - b.maxX > 0.5
        let solid = UIColor.black.cgColor, clear = UIColor.clear.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripFade.frame = b
        stripFade.colors = [before ? clear : solid, solid, solid, after ? clear : solid]
        stripFade.locations = [0, NSNumber(value: Double(w)), NSNumber(value: Double(1 - w)), 1]
        CATransaction.commit()
    }

    // MARK: - Following the text

    private func textChanged() {
        updateContext()
        updateUndo()
    }

    /// The context slot shows the button for where the selection is. Nothing changes while
    /// text is being composed.
    private func updateContext() {
        guard textView?.markedTextRange == nil else { return }
        var context = textView?.barContext ?? .text
        if context == .text, !showsAttach { context = .list }
        guard context != shownContext else { return }
        shownContext = context
        let shown = contextButtons[context]
        for b in Set(contextButtons.values) where b !== shown { b.isHidden = true }
        shown?.isHidden = false
    }

    private func updateUndo() {
        let manager = textView?.undoManager
        undoButton.isEnabled = manager?.canUndo == true || manager?.canRedo == true
    }

    private func undo(redo: Bool) {
        guard let textView, let manager = textView.undoManager else { return }
        if textView.markedTextRange != nil { textView.unmarkText() }
        if redo, manager.canRedo { manager.redo() } else if !redo, manager.canUndo { manager.undo() }
        updateUndo()
    }

    // MARK: - Attach

    private func attachItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = [
            UIAction(title: "Photo Library", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.onAttach?(.photos) },
        ]
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            items.append(UIAction(title: "Take Photo", image: UIImage(systemName: "camera")) { [weak self] _ in self?.onAttach?(.camera) })
        }
        if VNDocumentCameraViewController.isSupported {
            items.append(UIAction(title: "Scan Document", image: UIImage(systemName: "doc.viewfinder")) { [weak self] _ in self?.onAttach?(.scan) })
        }
        items.append(UIAction(title: "Drawing", image: UIImage(systemName: "pencil.tip.crop.circle")) { [weak self] _ in self?.onAttach?(.drawing) })
        items.append(UIAction(title: "Choose File…", image: UIImage(systemName: "doc")) { [weak self] _ in self?.onAttach?(.files) })
        return items
    }

    /// Touch and hold on Attach: Scan Document at once (the menu that opened on touch goes).
    @objc private func attachHeld(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, VNDocumentCameraViewController.isSupported else { return }
        attachButton.contextMenuInteraction?.dismissMenu()
        onAttach?(.scan)
    }

    // MARK: - Gestures (2B)

    private enum DragMode { case caret, select, lines }
    private var dragMode: DragMode?
    /// How much of the drag the steps have used up.
    private var consumed: CGFloat = 0
    private var touchDown: TimeInterval = 0
    /// Points of travel per character, per line move.
    private static let charStep: CGFloat = 9, lineStep: CGFloat = 32
    /// Faster than this (points a second) the caret moves by words.
    private static let wordSpeed: CGFloat = 650
    /// Held this long before moving: the drag selects.
    private static let holdToSelect: TimeInterval = 0.3

    private func installGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        tools.addGestureRecognizer(pan)
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard let textView else { return }
        let t = g.translation(in: self)
        switch g.state {
        case .began:
            consumed = 0
            let held = ProcessInfo.processInfo.systemUptime - touchDown
            if held >= Self.holdToSelect {
                dragMode = .select
            } else {
                dragMode = abs(t.y) > abs(t.x) ? .lines : .caret
            }
            if dragMode != .lines { textView.beginBarDrag(extending: dragMode == .select) }
        case .changed:
            guard let dragMode else { return }
            if dragMode == .lines {
                let d = t.y - consumed
                if abs(d) >= Self.lineStep {
                    consumed += d > 0 ? Self.lineStep : -Self.lineStep
                    textView.barMoveLines(up: d < 0)
                }
                return
            }
            let fast = abs(g.velocity(in: self).x) > Self.wordSpeed && dragMode == .caret
            let step = fast ? Self.charStep * 2.5 : Self.charStep
            var d = t.x - consumed
            while abs(d) >= step {
                consumed += d > 0 ? step : -step
                if !textView.barStep(forward: d > 0, word: fast) { consumed = t.x; break }
                d = t.x - consumed
            }
        default:
            if dragMode != .lines { textView.endBarDrag() }
            dragMode = nil
        }
    }

    // MARK: - Completion strip

    func show(suggestions: [CompletionItem], create createItem: CompletionItem?) {
        items = suggestions
        self.createItem = createItem
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, item) in suggestions.enumerated() {
            var config = i == 0 ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
            config.title = item.title
            // The characters the query matched in semibold (the color stays the button's).
            if !item.matched.isEmpty,
               let title = try? AttributedString(CompletionText.title(item, font: .preferredFont(forTextStyle: .subheadline)), including: \.uiKit) {
                config.attributedTitle = title
            }
            config.subtitle = item.subtitle.isEmpty ? nil : item.subtitle
            config.image = UIImage(systemName: item.symbol)
            config.imagePadding = 6
            config.preferredSymbolConfigurationForImage = .init(textStyle: .footnote)
            config.cornerStyle = .capsule
            config.titleLineBreakMode = .byTruncatingTail
            config.subtitleLineBreakMode = .byTruncatingTail
            if item.matched.isEmpty {
                config.titleTextAttributesTransformer = .init { a in
                    var a = a
                    a.font = .preferredFont(forTextStyle: .subheadline)
                    return a
                }
            }
            config.subtitleTextAttributesTransformer = .init { a in
                var a = a
                a.font = .preferredFont(forTextStyle: .caption2)
                return a
            }
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onPick?(item) })
            if let tint = item.tint, i != 0 { button.configuration?.imageColorTransformer = .init { _ in tint } }
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
            stack.addArrangedSubview(button)
        }
        create.configuration?.title = createItem?.title
        create.isHidden = createItem == nil
        // Off before on: the two never hold at once.
        let (on, off) = createItem == nil ? (stripToEdge, stripToCreate) : (stripToCreate, stripToEdge)
        off.isActive = false
        on.isActive = true
        let showing = !suggestions.isEmpty || createItem != nil
        strip.isHidden = !showing
        tools.isHidden = showing
        strip.contentOffset = .zero
        strip.layoutIfNeeded()
        updateStripFade()
    }
}

extension FormattingBar: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touchDown = touch.timestamp
        return true
    }

    /// Only over the tools (never the suggestion strip, which scrolls), on a text being edited.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g.view === tools else { return super.gestureRecognizerShouldBegin(g) }
        return strip.isHidden && textView?.isFirstResponder == true
    }
}
