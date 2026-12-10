import UIKit
import PhotosUI
import QuickLook
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// What the iPhone screens with a page's text share (the editor, the
/// journal's days, a collection's text): the text view's callbacks, new
/// subpages, and the formatting bar (`FormattingBarHost`).
enum PageHost {

    /// The text view's callbacks, the same on every screen: links and
    /// `bit-view` embeds open through `openPage`, dates through `openDate`,
    /// attachments in Quick Look, tables in the table editor sheet.
    static func wire(_ textView: BitTextView, in screen: UIViewController, pageId: @escaping () -> String? = { nil },
                     openPage: @escaping (String) -> Void, openDate: @escaping (String) -> Void) {
        // A heading link: in this page, the caret goes to the heading;
        // another page opens there (a page without that heading opens at its top).
        let openHeading = { [weak screen, weak textView] (id: String, heading: String) in
            guard let screen, let textView else { return }
            if id == pageId() {
                if !textView.revealHeading(heading) { textView.scrollToTop() }
            } else if App.store.page(id) != nil {
                let vc = PageRouter.controller(for: id)
                vc.pageEditor?.startHeading = heading
                screen.navigationController?.pushViewController(vc, animated: true)
            }
        }
        // A pasted or dropped `.md` file becomes a page: a subpage of a
        // note, a row of a collection, top level from a daily note; its link goes in the text.
        textView.callbacks.importMarkdownFiles = { urls in
            let id = pageId()
            let kind = id.flatMap { App.store.summary($0)?.kind }
            let parent = kind == .note || kind == .collection ? id : nil
            return await MarkdownImportPicker.importFiles(urls, parentId: parent).map { page in
                PageLink.markdown(id: page.id, title: page.title.isEmpty ? PageText.untitled : page.title)
            }
        }
        textView.callbacks.openPage = openPage
        Completion.wire(textView, pageId: pageId)
        // Touch and hold a link: the page's start (at the heading for a
        // heading link), read-only; Open, Copy Page Link.
        textView.callbacks.openHeading = { id, heading in openHeading(id, heading) }
        textView.linkMenu = { id, heading, edit in
            guard let s = App.store.summary(id) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: {
                PagePreviewController(pageId: id, start: true, heading: heading)
            }, actionProvider: { _ in
                UIMenu(children: [
                    UIAction(title: "Open", image: UIImage(systemName: "doc.text")) { _ in
                        if let heading { openHeading(id, heading) } else { openPage(id) }
                    },
                    UIAction(title: "Copy Page Link", image: UIImage(systemName: "link")) { _ in
                        let title = s.displayTitle
                        // A link inside this page keeps its short form (just the heading).
                        let here = id == pageId()
                        UIPasteboard.general.string = heading.map { PageLink.markdown(id: id, title: here ? nil : title, heading: $0) }
                            ?? PageLink.markdown(id: id, title: title)
                        Haptics.success()
                        CopyToast.show("Page Link Copied", in: nil)
                    },
                    edit,
                ])
            })
        }
        // An inline #tag: the Library's search for it.
        textView.callbacks.openTag = { [weak screen] tag in
            guard let nav = screen?.navigationController, let library = nav.viewControllers.first as? LibraryViewController else { return }
            library.search("#" + tag)
        }
        textView.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        textView.callbacks.openAttachment = { [weak screen, weak textView] src in
            guard let screen, let textView else { return }
            // Every attachment of the page, in order: swipe through them (B3, 18).
            var seen = Set<String>()
            let sources = PageText.attachments(textView.text).map(\.source).filter { seen.insert($0).inserted }
            let items = (sources.contains(src) ? sources : [src]).compactMap { s in AttachmentServices.namedFile(s).map { (s, $0) } }
            guard let index = items.firstIndex(where: { $0.0 == src }) else { return }
            let ql = QLPreviewController()
            let source = PreviewSource(items: items, textView: textView)
            ql.dataSource = source
            ql.delegate = source
            ql.currentPreviewItemIndex = index
            // The stock zoom out of the image (as the gallery opens a card), and back into the
            // image the viewer ends on; it brings swipe down and pinch to close.
            ql.preferredTransition = .zoom { [weak source] context in
                guard let ql = context.zoomedViewController as? QLPreviewController else { return nil }
                return source?.standIn(at: ql.currentPreviewItemIndex)
            }
            // Quick Look holds its data source weakly.
            objc_setAssociatedObject(ql, &PreviewSource.key, source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            screen.present(ql, animated: true)
        }
        textView.callbacks.editTable = { [weak screen] table, save in
            screen?.presentSheet(TableEditorController(table: table, save: save))
        }
        // bit-view blocks.
        textView.makeEmbed = { id, view in
            let v = EmbeddedCollectionView(collectionId: id, view: view)
            v.onOpen = openPage
            return v
        }
    }

    /// A new page under `parent` (nil: the top level), opened in an editor
    /// with the caret in its title.
    static func newPage(parent: String?, from screen: UIViewController) {
        Task { @MainActor [weak screen] in
            guard let page = try? await App.store.createPage(parentId: parent) else { return }
            let editor = EditorViewController(pageId: page.id)
            editor.startEditingTitle = true
            screen?.navigationController?.pushViewController(editor, animated: true)
        }
    }
}

/// A page's attachments for Quick Look, and where each is drawn: the
/// viewer zooms out of the image you tapped and back into the one you
/// end on (a stand-in snapshot of it, removed once Quick Look is gone).
final class PreviewSource: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    nonisolated(unsafe) static var key = 0
    private let items: [(src: String, url: URL)]
    private weak var textView: BitTextView?
    private var standIns: [String: UIView] = [:]

    init(items: [(String, URL)], textView: BitTextView?) {
        self.items = items.map { (src: $0.0, url: $0.1) }
        self.textView = textView
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { items.count }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { items[index].url as NSURL }

    /// The zoom's source for the item at `index`: a snapshot of it laid over the page. When
    /// the viewer ended on an image that is off screen, the page scrolls to it first, so
    /// the viewer closes into it.
    func standIn(at index: Int) -> UIView? {
        guard let textView, items.indices.contains(index) else { return nil }
        let src = items[index].src
        if let view = standIns[src] { return view }
        var rect = textView.attachmentRect(src)
        let scrolled = rect.map { !textView.bounds.intersects($0) } ?? true
        if scrolled {
            let r = (textView.text as NSString).range(of: src)
            if r.location != NSNotFound { textView.scrollRangeToVisible(r) }
            textView.layoutIfNeeded()
            if let found = textView.attachmentRect(src) {
                // Centered, within the page's scroll range.
                let inset = textView.adjustedContentInset
                let visible = textView.bounds.height - inset.top - inset.bottom
                let top = -inset.top, bottom = max(top, textView.contentSize.height + inset.bottom - textView.bounds.height)
                let y = min(max(found.midY - inset.top - visible / 2, top), bottom)
                textView.setContentOffset(CGPoint(x: textView.contentOffset.x, y: y), animated: false)
                textView.layoutIfNeeded()
            }
            rect = textView.attachmentRect(src)
        }
        guard let rect, textView.bounds.intersects(rect),
              let snap = textView.resizableSnapshotView(from: rect, afterScreenUpdates: scrolled, withCapInsets: .zero) else { return nil }
        snap.frame = rect
        snap.isUserInteractionEnabled = false
        textView.addSubview(snap)
        standIns[src] = snap
        return snap
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        standIns.values.forEach { $0.removeFromSuperview() }
        standIns = [:]
    }
}

// MARK: - The formatting bar

/// A screen's formatting bar (Q10) and the completion it shows: while
/// completing, the bar is the `[[` / `@` / `/` suggestion strip; a pick goes
/// through `Completion.accept`, and /image and /collection open their pickers
/// here. The bar is made on first use (its glass buttons cost ~230 ms the
/// first time, which opening a screen shouldn't pay).
final class FormattingBarHost: NSObject, BitTextViewCompletionDelegate {
    /// The text the bar and its pickers act on (a journal's changes with the day being edited).
    weak var textView: BitTextView? {
        didSet { if isMade { bar.textView = textView } }
    }
    private weak var screen: UIViewController?
    private let showsAttach: Bool
    /// The page being typed in (left out of `[[`) and where a page made from it goes.
    private let context: (BitTextView) -> Completion.Context
    /// A text view started completing (the journal makes the bar then).
    var onComplete: ((BitTextView) -> Void)?
    /// The bar shown or hidden with the keyboard (a daily note's bottom edge follows it).
    var onVisible: ((Bool) -> Void)?
    private var items: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    private(set) var isMade = false

    private(set) lazy var bar: FormattingBar = {
        isMade = true
        let bar = FormattingBar()
        bar.textView = textView
        bar.showsAttach = showsAttach
        bar.onPick = { [weak self] item in self?.accept(item) }
        bar.onAttach = { [weak self] photos in if photos { self?.pickPhotos() } else { self?.pickFiles() } }
        return bar
    }()

    init(screen: UIViewController, showsAttach: Bool, context: @escaping (BitTextView) -> Completion.Context) {
        self.screen = screen
        self.showsAttach = showsAttach
        self.context = context
        super.init()
    }

    /// The bar is not the keyboard's accessory (that draws an opaque band and
    /// clips the text at its top edge): it's a view of the page, pinned above
    /// the keyboard, so the text scrolls under the floating buttons with the
    /// stock soft edge effect behind them. It shows with the keyboard,
    /// only while this screen's text is being edited; `scrollView` gets the
    /// bar's height as bottom inset so the caret line never ends up under it.
    func pinAboveKeyboard(in view: UIView, scrollView: UIScrollView) {
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.alpha = 0
        bar.isHidden = true
        view.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -4),
            bar.heightAnchor.constraint(equalToConstant: FormattingBar.height),
        ])
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = scrollView
        edge.edge = .bottom
        bar.addInteraction(edge)
        for o in keyboardObservers { NotificationCenter.default.removeObserver(o) }
        keyboardObservers = [(UIResponder.keyboardWillShowNotification, true), (UIResponder.keyboardWillHideNotification, false)].map { name, showing in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak scrollView, weak view] note in
                let end = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                MainActor.assumeIsolated {
                    guard let self, let scrollView, let view else { return }
                    self.setVisible(showing && !Self.isHardwareKeyboard(end, in: view), insetting: scrollView)
                }
            }
        }
        isPinned = true
        // Pinned while the text is already being edited (the editor makes the
        // bar on the first edit): show it now, it rides up with the keyboard guide.
        if textView?.isFirstResponder == true { setVisible(true, insetting: scrollView) }
    }

    private(set) var isPinned = false
    /// Removed with the host (block observers stay registered until removed).
    private var keyboardObservers: [any NSObjectProtocol] = []

    isolated deinit {
        for o in keyboardObservers { NotificationCenter.default.removeObserver(o) }
    }

    /// A hardware keyboard leaves only the small shortcuts row (or nothing)
    /// on screen: the bar's tools are keys there (⌘K, ⇧⌘L, ⌘B, Tab), so it
    /// stays hidden instead of covering the text.
    static func isHardwareKeyboard(_ end: CGRect?, in view: UIView) -> Bool {
        guard let end, let window = view.window else { return false }
        return window.screen.bounds.intersection(end).height < 120
    }

    private func setVisible(_ visible: Bool, insetting scrollView: UIScrollView) {
        let show = visible && textView?.isFirstResponder == true && screen?.view.window != nil
        guard show != !bar.isHidden || bar.alpha != (show ? 1 : 0) else { return }
        let inset = show ? FormattingBar.height + 4 : 0
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = inset
        fade(show)
        onVisible?(show)
    }

    /// Fades the bar in or out (hidden once gone).
    func fade(_ show: Bool) {
        if show { bar.isHidden = false }
        UIView.animate(withDuration: 0.2, animations: { self.bar.alpha = show ? 1 : 0 }) { _ in
            if !show && self.bar.alpha == 0 { self.bar.isHidden = true }
        }
    }

    // MARK: - Completion (the bar becomes a suggestion strip)

    /// Completion at the caret while the bar is hidden (a hardware keyboard).
    private lazy var popover: CompletionPopover = {
        let p = CompletionPopover()
        p.onPick = { [weak self] item in self?.accept(item) }
        return p
    }()
    private var popoverShown = false
    /// How many rows the QuickType bar mirrors.
    private static let quickTypeRows = 3

    /// The bar is on screen (the software keyboard is up).
    private var barShowing: Bool { isMade && !bar.isHidden && bar.alpha > 0.01 }

    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?) {
        onComplete?(textView)
        self.textView = textView
        self.trigger = trigger
        // The create row lives in its own pinned button at the end of the row.
        // `[[#` / `[[Page#`: this page's headings as typed, not as last saved.
        var headings: [PageHeading]?
        if case .link(_, let query)? = trigger, Completion.headingQuery(query) != nil { headings = textView.headings }
        let (suggestions, create) = trigger.map {
            Completion.strip(for: $0, excluding: context(textView).pageId, currentHeadings: headings)
        } ?? ([], nil)
        items = suggestions + (create.map { [$0] } ?? [])
        // One surface at a time: the bar's strip (its first rows mirrored in QuickType, in place of
        // the keyboard's word predictions), or with the bar hidden, the list at the caret.
        if let trigger, !items.isEmpty, !barShowing {
            if isMade { bar.show(suggestions: [], create: nil) }
            showPopover(trigger, in: textView)
            textView.setQuickType(nil)
            return
        }
        hidePopover()
        if isMade { bar.show(suggestions: suggestions, create: create) }
        textView.onQuickTypePick = { [weak self] i in
            guard let self, self.items.indices.contains(i) else { return }
            self.accept(self.items[i])
        }
        textView.setQuickType(trigger == nil || items.isEmpty ? nil : items.prefix(Self.quickTypeRows).map(\.title))
    }

    private func showPopover(_ trigger: CompletionTrigger, in textView: BitTextView) {
        guard let container = screen?.view,
              let start = textView.position(from: textView.beginningOfDocument, offset: trigger.range.lowerBound),
              let end = textView.position(from: start, offset: trigger.range.count),
              let range = textView.textRange(from: start, to: end) else { return hidePopover() }
        let anchor = textView.convert(textView.firstRect(for: range), to: container)
        var area = container.bounds.inset(by: container.safeAreaInsets)
        area.size.height = min(area.height, container.keyboardLayoutGuide.layoutFrame.minY - area.minY)
        popover.show(items, in: container, anchor: anchor, area: area.insetBy(dx: 8, dy: 4))
        popoverShown = true
    }

    private func hidePopover() {
        guard popoverShown else { return }
        popoverShown = false
        popover.hide()
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !items.isEmpty else { return false }
        switch command {
        case .accept: accept(popoverShown ? popover.selectedItem ?? items[0] : items[0])
        case .cancel: textView.closeCompletion()
        case .up, .down:
            guard popoverShown else { return false }
            popover.move(command == .up ? -1 : 1)
        }
        return true
    }

    private func accept(_ item: CompletionItem) {
        guard let trigger, let textView else { return }
        hidePopover()
        textView.setQuickType(nil)
        switch Completion.accept(item, trigger: trigger, in: textView, context: context(textView)) {
        case .pickImage: pickPhotos()
        case .pickCollection: pickCollection()
        case nil: break
        }
    }

    // MARK: - Pickers

    /// /image: the photo picker; each photo becomes a line.
    func pickPhotos() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        config.selection = .ordered
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        screen?.present(picker, animated: true)
    }

    /// /collection: a stock action sheet of collections; the choice becomes a `bit-view` block.
    func pickCollection() {
        guard let textView else { return }
        let choices = Completion.collectionChoices()
        let sheet = UIAlertController(title: "Collection View", message: choices.isEmpty ? "No collections yet." : nil, preferredStyle: .actionSheet)
        for choice in choices {
            sheet.addAction(UIAlertAction(title: choice.title, style: .default) { [weak textView] _ in
                textView?.named("Insert Collection View") { textView?.insertAttachmentLines([choice.markdown]) }
            })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = textView
        screen?.present(sheet, animated: true)
    }

    /// Choose File…: any file from Files; images show inline, the rest as chips.
    func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        screen?.present(picker, animated: true)
    }

    private static func load(_ p: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { c in
            _ = p.loadDataRepresentation(for: type) { data, _ in c.resume(returning: data) }
        }
    }
}

extension FormattingBarHost: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty, let textView else { return }
        Task { @MainActor in
            var lines: [String] = []
            var failed = 0
            for r in results {
                let p = r.itemProvider
                let type = [UTType.heic, .jpeg, .png, .image].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .image
                guard let data = await Self.load(p, type: type) else { failed += 1; continue }
                // HEIC stays HEIC (small, and both apps read it; share pages get a JPEG copy).
                // The type from the bytes: the `.image` fallback can be WebP, GIF or RAW.
                let mime = ShareMedia.sniffedMime(data) ?? type.preferredMIMEType ?? "application/octet-stream"
                if let md = await AttachmentServices.store(data, mime: mime, name: p.suggestedName) { lines.append(md) }
            }
            if !lines.isEmpty { textView.named(lines.count == 1 ? "Insert Photo" : "Insert Photos") { textView.insertAttachmentLines(lines) } }
            if failed > 0 {
                AppAlert.show(failed == 1 ? "A Photo Couldn’t Be Added" : "\(failed) Photos Couldn’t Be Added",
                              "It couldn’t be loaded from your library. Try adding it again.")
            }
        }
    }
}

extension FormattingBarHost: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let textView else { return }
        Task { @MainActor in
            let lines = await AttachmentServices.lines(forFiles: urls)
            textView.named(lines.count == 1 ? "Insert File" : "Insert Files") { textView.insertAttachmentLines(lines) }
        }
    }
}

/// The keyboard's tool row (Q10): Link, Heading, Task,
/// Bold, Indent (long-press for Outdent) and Attach on the left, Hide
/// Keyboard on the right. It's a clear view, not a keyboard-style
/// `UIInputView`, so the glass buttons float over the page instead of
/// sitting on a black strip; `FormattingBarHost` places it above the
/// keyboard, so the text scrolls under it. While completing, the row shows
/// suggestions.
final class FormattingBar: UIView, UIScrollViewDelegate {
    static let height: CGFloat = 52
    weak var textView: BitTextView?
    var onPick: ((CompletionItem) -> Void)?
    /// The attach button: true = photos, false = a file.
    var onAttach: ((Bool) -> Void)?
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
    private weak var attachButton: UIButton?
    /// The photo-or-file button (the journal stream has none).
    var showsAttach = true { didSet { attachButton?.isHidden = !showsAttach } }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.height))
        backgroundColor = .clear
        autoresizingMask = .flexibleWidth
        // Every tool is the same 44 pt glass circle (the system's control
        // size) with its glyph centered, so
        // symbols with uneven optical weight ([[, the checklist) still line up.
        func button(title: String? = nil, symbol: String? = nil, label: String, _ action: @escaping () -> Void) -> UIButton {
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
        let indent = button(symbol: "increase.indent", label: "Indent") { [weak self] in self?.textView?.indent(outdent: false) }
        // Long-press for the opposite: a stock menu on the same button.
        indent.menu = UIMenu(children: [
            UIAction(title: "Outdent", image: UIImage(systemName: "decrease.indent")) { [weak self] _ in self?.textView?.indent(outdent: true) },
            UIAction(title: "Indent", image: UIImage(systemName: "increase.indent")) { [weak self] _ in self?.textView?.indent(outdent: false) },
        ])
        indent.accessibilityHint = "Touch and hold to outdent"
        // Photo or file (your note): a stock menu straight from the button.
        let attach = button(symbol: "photo.badge.plus", label: "Add photo or file") {}
        attachButton = attach
        attach.showsMenuAsPrimaryAction = true
        attach.menu = UIMenu(children: [
            UIAction(title: "Photo Library", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.onAttach?(true) },
            UIAction(title: "Choose File…", image: UIImage(systemName: "doc")) { [weak self] _ in self?.onAttach?(false) },
        ])
        let left = [
            button(title: "[[", label: "Link to page") { [weak self] in self?.textView?.insertPageLink() },
            button(title: "#", label: "Heading") { [weak self] in self?.textView?.formatHeading() },
            button(symbol: "checklist", label: "Task") { [weak self] in self?.textView?.formatTask() },
            button(symbol: "bold", label: "Bold") { [weak self] in self?.textView?.toggleBoldface(nil) },
            indent,
            attach,
        ]
        let hide = button(symbol: "keyboard.chevron.compact.down", label: "Hide keyboard") { [weak self] in self?.textView?.resignFirstResponder() }
        let spacer = UIView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        for v in left + [spacer, hide] { tools.addArrangedSubview(v) }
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
    }

    /// Touches between the buttons fall through to the page under the bar.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // The suggestion strip scrolls, so it takes the whole row.
        guard strip.isHidden else { return super.point(inside: point, with: event) }
        let p = convert(point, to: tools)
        return tools.arrangedSubviews.contains { $0 is UIControl && $0.frame.insetBy(dx: -4, dy: -6).contains(p) }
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

/// The first editor of a launch paid ~75 ms more than the next one (Release,
/// Simulator): the first `BitTextView` sets up TextKit 2, the fonts and the
/// spelling checker, and the first formatting bar its glass. Both are made
/// once, off screen, when the app is idle after launch, so the first page
/// opens like any other. Then, one step per run-loop turn (perf audit, the
/// first page still paid ~200 ms more): a page read and observed as a page's
/// session does (the store's decode and observation), a footer with a few
/// rows, and a place activity like the one an open page makes. Nothing shows
/// and nothing is written. Runs in the default run-loop mode only: never in
/// the middle of a scroll.
@MainActor
enum EditorPrewarm {
    private static var done = false
    private static var pageId: String?
    private static var agenda: StoreObservation?

    static func schedule(after delay: TimeInterval = 0.3) {
        guard !done else { return }
        done = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            steps([editor, store, footer, activity])
        }
    }

    /// Each step in its own turn of the run loop, when it's idle.
    private static func steps(_ list: [@MainActor @Sendable () -> Void]) {
        guard let first = list.first else { return }
        RunLoop.main.perform(inModes: [.default]) {
            MainActor.assumeIsolated {
                first()
                steps(Array(list.dropFirst()))
            }
        }
    }

    private static func editor() {
        let tv = BitTextView(theme: .iPhone)
        tv.automaticFullLayout = false
        tv.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        tv.load("Prewarm\n## Heading\n- [ ] A task @2026-01-01\n**Bold** and *italic*, 한글과 `code`.\n- item\n1. one")
        tv.layoutIfNeeded()
        let bar = FormattingBar()
        bar.layoutIfNeeded()
    }

    /// The page you're likeliest to open, decoded and observed as `PageSession` does, then let go.
    private static func store() {
        let id = RecentPages.ids.first { App.store.summary($0) != nil } ?? PageID.daily(DailyNotes.today())
        guard App.store.page(id) != nil else { return }
        pageId = id
        App.store.observePage(id) { _ in }.cancel()
    }

    /// A footer with a few of today's tasks and the page's backlinks, laid out off screen.
    private static func footer() {
        let id = pageId
        agenda = App.store.observeAgenda(DailyNotes.today(), immediately: false) { tasks in
            agenda?.cancel()
            agenda = nil
            var content = PageFooterModel.Content(agenda: Array(tasks.prefix(2)))
            content.backlinks = id.map { Array(App.store.backlinks($0).prefix(2)) } ?? []
            let view = PageFooterView()
            view.show(content)
            _ = view.fittingHeight(width: 358)
        }
    }

    /// An activity like the one an open page makes current (`PlaceActivity`), never made current.
    private static func activity() {
        let a = NSUserActivity(activityType: PlaceActivity.type)
        a.isEligibleForHandoff = true
        a.isEligibleForSearch = false
        a.isEligibleForPrediction = false
        a.isEligibleForPublicIndexing = false
        a.title = "Prewarm"
        a.userInfo = pageId.map { ["page": $0, "line": 0] } ?? [:]
        _ = PlaceActivity.place(of: UIViewController())   // its casts' first lookups
    }
}
