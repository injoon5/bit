import UIKit
import PhotosUI
import QuickLook
import UniformTypeIdentifiers
import BitKit
import BitTextKit

/// A page in the iPhone editor. The formatting bar (Q10) floats above the
/// keyboard and turns into the `[[` / `@` suggestion strip; the footer
/// (agenda, backlinks) scrolls with the text.
final class EditorViewController: UIViewController, BitTextViewCompletionDelegate {

    let pageId: String?
    let textView = BitTextView(theme: .iPhone)
    private var session: PageSession?
    private let bar = FormattingBar()
    private let footer = PageFooterView()
    private var footerObservations: [StoreObservation] = []
    private var contentObservation: NSKeyValueObservation?
    private var completionItems: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    var startEditingTitle = false
    /// Opened from Tasks: the caret goes to the end of this line (0-based).
    var startLine: Int?
    /// A collection's text (from its screen's Edit Text): not redirected to the collection.
    let textOnly: Bool
    private let properties = PropertiesGridView()
    /// Subpages under the text (M5-11): the drill-in is the page itself.
    private lazy var subpages = PageChildrenListView(pageId: pageId ?? "")
    private var parentObservation: StoreObservation?
    private var parentPage: Page?

    init(pageId: String?, textOnly: Bool = false) {
        self.pageId = pageId
        self.textOnly = textOnly
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        textView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(textView)
        // Without the keyboard, run to the bottom edge (the text scrolls under the
        // home indicator) instead of stopping at the safe area with a bare band.
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: view.topAnchor),
            textView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        textView.addSubview(footer)
        footer.onOpenPage = { [weak self] id in self?.openPage(id) }
        if pageId != nil {
            textView.addSubview(subpages)
            subpages.host = self
            subpages.onOpen = { [weak self] id in self?.openPage(id) }
            subpages.onHeightChange = { [weak self] in self?.layoutFooter() }
            subpages.onNewPage = { [weak self] in
                guard let self, let id = self.pageId else { return }
                Task { @MainActor in
                    guard let page = try? await App.store.createPage(parentId: id) else { return }
                    let editor = EditorViewController(pageId: page.id)
                    editor.startEditingTitle = true
                    self.navigationController?.pushViewController(editor, animated: true)
                }
            }
        }
        contentObservation = textView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.layoutFooter() }
        }

        // The bar is not the keyboard's accessory (that draws an opaque band
        // and clips the text at its top edge): it's a view of the page, pinned
        // above the keyboard, so the text scrolls under the floating buttons
        // with the stock soft edge effect behind them (M2-7).
        bar.textView = textView
        bar.onPick = { [weak self] item in self?.accept(item) }
        bar.onAttach = { [weak self] photos in if photos { self?.pickPhotos() } else { self?.pickFiles() } }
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
        edge.scrollView = textView
        edge.edge = .bottom
        bar.addInteraction(edge)
        for (name, showing) in [(UIResponder.keyboardWillShowNotification, true), (UIResponder.keyboardWillHideNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setBarVisible(showing) }
            }
        }
        textView.completionDelegate = self
        // Find in page (the stock find bar; ⌘F on a hardware keyboard).
        textView.isFindInteractionEnabled = true
        // Properties (Q-E): a grid in the space after the title.
        properties.host = self
        properties.onHeightChange = { [weak self] in self?.updatePropertiesHeight() }
        textView.titleAccessory = properties
        // bit-view blocks (M4).
        textView.makeEmbed = { [weak self] id, view in
            let v = EmbeddedCollectionView(collectionId: id, view: view)
            v.onOpen = { id in self?.openPage(id) }
            return v
        }
        textView.callbacks.textChanged = { [weak self] in self?.session?.textChanged() }
        textView.callbacks.openPage = { [weak self] id in self?.openPage(id) }
        textView.callbacks.openDate = { [weak self] iso in self?.openDay(iso) }
        textView.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        textView.callbacks.openAttachment = { [weak self] src in
            guard let self, let url = AttachmentServices.namedFile(src) else { return }
            let ql = QLPreviewController()
            let source = PreviewSource(url: url)
            ql.dataSource = source
            objc_setAssociatedObject(ql, &PreviewSource.key, source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            self.present(ql, animated: true)
        }
        textView.callbacks.editTable = { [weak self] table, save in
            let nav = UINavigationController(rootViewController: TableEditorController(table: table, save: save))
            nav.sheetPresentationController?.detents = [.medium(), .large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            self?.present(nav, animated: true)
        }

        if let pageId {
            let session = PageSession(pageId: pageId, textView: textView)
            self.session = session
            session.pageChanged = { [weak self] page in self?.pageChanged(page) }
            pageChanged(session.page)
            observeFooter(session.page)
        } else {
            textView.load(SampleDocuments.editorSample)
        }
        if let font = LaunchOptions.current.font { setTheme(font: font, width: nil) }

        NotificationCenter.default.addObserver(forName: .bitSaveNow, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.session?.save() }
        }

        let options = LaunchOptions.current
        if options.exportPDF != nil {
            Task { await PDFRendering.runFromLaunchArgument(font: options.font ?? .newYork) }
        }
        if !options.bench.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                await IOSBench(editor: self).run(options.bench)
            }
        }
    }

    /// The bar shows with the keyboard, only while this page's text is being
    /// edited; the text gets the bar's height as bottom inset so the caret line
    /// never ends up under it.
    private func setBarVisible(_ visible: Bool) {
        let show = visible && textView.isFirstResponder
        guard show != !bar.isHidden || bar.alpha != (show ? 1 : 0) else { return }
        if show { bar.isHidden = false }
        let inset = show ? FormattingBar.height + 4 : 0
        textView.contentInset.bottom = inset
        textView.verticalScrollIndicatorInsets.bottom = inset
        UIView.animate(withDuration: 0.2, animations: { self.bar.alpha = show ? 1 : 0 }) { _ in
            if !show && self.bar.alpha == 0 { self.bar.isHidden = true }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if startEditingTitle {
            startEditingTitle = false
            textView.becomeFirstResponder()
            let end = (textView.text as NSString).range(of: "\n").location
            textView.selectedRange = NSRange(location: end == NSNotFound ? (textView.text as NSString).length : end, length: 0)
        }
        if let line = startLine {
            startLine = nil
            let text = textView.text as NSString
            var start = 0
            for _ in 0..<line {
                let nl = text.range(of: "\n", range: NSRange(location: start, length: text.length - start)).location
                guard nl != NSNotFound else { break }
                start = nl + 1
            }
            let end = text.lineRange(for: NSRange(location: min(start, text.length), length: 0))
            let caret = NSMaxRange(end) > start && NSMaxRange(end) <= text.length && text.character(at: NSMaxRange(end) - 1) == 10
                ? NSMaxRange(end) - 1 : NSMaxRange(end)
            textView.becomeFirstResponder()
            textView.selectedRange = NSRange(location: min(caret, text.length), length: 0)
            textView.scrollRangeToVisible(textView.selectedRange)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session?.save()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    deinit {
        MainActor.assumeIsolated { session?.close() }
    }

    // MARK: - Page

    private var lastSettings: (String?, String?) = ("", "")

    private func pageChanged(_ page: Page?) {
        guard let page else { return }
        // The title is the first line of the text; the bar stays quiet (like Notes):
        // back buttons are a chevron only (M1-x), the menu still lists titles.
        navigationItem.backButtonTitle = page.kind == .template ? "Template" : page.displayTitle
        navigationItem.backButtonDisplayMode = .minimal
        configureItems(page)
        updateProperties(page)
        if (page.font, page.width) != lastSettings {
            lastSettings = (page.font, page.width)
            setTheme(font: page.font.flatMap(PageFont.init(rawValue:)) ?? .sfPro,
                     width: page.width.flatMap(PageWidth.init(rawValue:)) ?? .standard)
        }
    }

    private func setTheme(font: PageFont, width: PageWidth?) {
        var theme = textView.engine.theme
        theme.font = font
        if let width { theme.width = width }
        textView.engine.theme = theme
        layoutFooter()
    }

    // MARK: - Properties (M4)

    private func updateProperties(_ page: Page) {
        if page.parentId != parentPage?.id || parentObservation == nil {
            parentPage = page.parentId.flatMap { App.store.page($0) }
            parentObservation = page.parentId.map { pid in
                App.store.observePage(pid) { [weak self] parent in
                    guard let self, let current = self.session?.page else { return }
                    self.parentPage = parent
                    self.properties.update(page: current, collection: parent?.kind == .collection ? parent : nil)
                    self.updatePropertiesHeight()
                }
            }
        }
        properties.update(page: page, collection: parentPage?.kind == .collection ? parentPage : nil)
        updatePropertiesHeight()
    }

    private func updatePropertiesHeight() {
        textView.engine.titleAccessoryHeight = properties.fittingHeight
    }

    /// ⋯ ▸ Revert To: the page's kept versions, newest first (M2-9).
    private func revertMenu(_ pageId: String) -> UIMenu {
        let revisions = App.store.revisions(pageId).prefix(20)
        let children: [UIMenuElement] = revisions.isEmpty
            ? [UIAction(title: "No Earlier Versions", attributes: .disabled) { _ in }]
            : revisions.map { r in
                UIAction(title: RevisionLabels.title(r), subtitle: RevisionLabels.detail(r)) { [weak self] _ in
                    Task { await self?.session?.revert(to: r.id) }
                }
            }
        return UIMenu(title: "Revert To", image: UIImage(systemName: "clock.arrow.circlepath"), children: children)
    }

    private func configureItems(_ page: Page) {
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in
            self?.showSettings()
        })
        aa.accessibilityLabel = "Page settings"
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let s = App.store.summary(page.id) else { return completion([]) }
                // Its sections inline (as a submenu it showed as an empty first row with a chevron).
                completion(PageActions.menu(for: s, from: self, sourceView: nil, onNewSubpage: { [weak self] in
                    Task { @MainActor in
                        guard let p = try? await App.store.createPage(parentId: s.id) else { return }
                        let editor = EditorViewController(pageId: p.id)
                        editor.startEditingTitle = true
                        self?.navigationController?.pushViewController(editor, animated: true)
                    }
                }, onDeleted: { [weak self] in self?.navigationController?.popViewController(animated: true) },
                   extra: [UIAction(title: "Find in Page", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
                               self?.textView.findInteraction?.presentFindNavigator(showingReplace: false)
                           },
                           CollectionSupport.uiMenu(self.properties.addMenu(), title: "Add Property"),
                           UIAction(title: page.kind == .collection ? "Show Collection" : "Turn into Collection", image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
                               guard let self else { return }
                               let id = page.id
                               Task { @MainActor in
                                   if page.kind != .collection { try? await App.store.setCollection(id, true) }
                                   self.session?.save()
                                   var stack = self.navigationController?.viewControllers ?? []
                                   stack.removeAll { ($0 as? CollectionViewController)?.collectionId == id }
                                   if let i = stack.firstIndex(of: self) { stack[i] = CollectionViewController(collectionId: id) }
                                   self.navigationController?.setViewControllers(stack, animated: true)
                               }
                           },
                           UIAction(title: "Print or Export…", image: UIImage(systemName: "printer")) { [weak self] _ in
                       guard let self else { return }
                       self.session?.save()
                       PDFExport.run(pageId: page.id, markdown: textView.text, font: textView.engine.theme.font, from: self)
                   }, self.revertMenu(page.id)]).children)
            },
        ]))
        var items = [more, aa]
        if let date = page.dailyDate {
            let next = UIBarButtonItem(image: UIImage(systemName: "chevron.right"), primaryAction: UIAction { [weak self] _ in
                self?.openDay(DailyNotes.adding(days: 1, to: date), replace: true)
            })
            next.accessibilityLabel = "Next day"
            let prev = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), primaryAction: UIAction { [weak self] _ in
                self?.openDay(DailyNotes.adding(days: -1, to: date), replace: true)
            })
            prev.accessibilityLabel = "Previous day"
            items += [next, prev]
        }
        navigationItem.rightBarButtonItems = items
    }

    private var mentions: [Mention] = []
    private var footerRefresh: (() -> Void)?
    private var mentionsTask: Task<Void, Never>?
    private var mentionsTimer: Timer?

    private func observeFooter(_ page: Page?) {
        guard let page else { return }
        var backlinks: [Backlink] = []
        var agenda: [TaskItem]? = page.kind == .daily ? [] : nil
        let refresh = { [weak self] in
            guard let self else { return }
            self.footer.update(backlinks: backlinks, agenda: agenda, mentions: self.mentions)
            self.layoutFooter()
        }
        footerRefresh = refresh
        footerObservations.append(App.store.observeBacklinks(page.id, date: page.dailyDate) { links in
            backlinks = links
            refresh()
        })
        // Unlinked mentions (4-1): not for daily notes; read off the main thread,
        // again whenever the vault changes (debounced).
        if page.kind != .daily && page.kind != .template {
            footer.onLinkMention = { [weak self] m in
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self?.mentions.removeAll { $0.id == m.id }
                self?.footerRefresh?()
                Task { try? await App.store.linkMention(m, to: page.id) }
            }
            footerObservations.append(App.store.observeSummaries { [weak self] s in
                self?.subpages.update(PageTree(s))
                self?.scheduleMentions()
            })
            refreshMentions()
        }
        if let date = page.dailyDate {
            footerObservations.append(App.store.observeAgenda(date) { tasks in
                agenda = tasks.filter { $0.page.id != page.id }
                refresh()
            })
        }
    }

    private func scheduleMentions() {
        mentionsTimer?.invalidate()
        mentionsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMentions() }
        }
    }

    private func refreshMentions() {
        guard let id = pageId else { return }
        mentionsTask?.cancel()
        let store = App.store
        mentionsTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { store.unlinkedMentions(of: id) }.value
            guard !Task.isCancelled, let self, found != self.mentions else { return }
            self.mentions = found
            self.footerRefresh?()
        }
    }

    /// The footer sits right under the text, inside the text view's bottom inset.
    private func layoutFooter() {
        let width = textView.bounds.width - textView.textContainerInset.left - textView.textContainerInset.right
        guard width > 0 else { return }
        let height = footer.isEmpty ? 0 : footer.systemLayoutSizeFitting(CGSize(width: width, height: 0),
                                                                          withHorizontalFittingPriority: .required,
                                                                          verticalFittingPriority: .fittingSizeLevel).height
        // Subpages (M5-11) come right after the text, the footer after them.
        let childHeight = pageId == nil ? 0 : subpages.fittingHeight
        let bottom = 48 + childHeight + height
        if abs(textView.textContainerInset.bottom - bottom) > 0.5 { textView.textContainerInset.bottom = bottom }
        let top = textView.contentSize.height - bottom + 8
        if pageId != nil {
            subpages.isHidden = subpages.isEmpty
            subpages.frame = CGRect(x: textView.textContainerInset.left, y: top, width: width, height: childHeight)
        }
        footer.isHidden = footer.isEmpty
        footer.frame = CGRect(x: textView.textContainerInset.left, y: top + childHeight,
                              width: width, height: height)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutFooter()
    }

    // MARK: - Navigation

    private func openPage(_ id: String) {
        guard App.store.page(id) != nil else { return }
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    private func openDay(_ iso: String, replace: Bool = false) {
        Task { @MainActor in
            guard let page = try? await App.store.dailyPage(iso), let nav = navigationController else { return }
            let editor = EditorViewController(pageId: page.id)
            if replace {
                var stack = nav.viewControllers
                stack[stack.count - 1] = editor
                nav.setViewControllers(stack, animated: false)
            } else {
                nav.pushViewController(editor, animated: true)
            }
        }
    }

    private func showSettings() {
        guard let pageId else { return }
        presentFitting(PageSettingsSheet(pageId: pageId, text: textView.text))
    }

    // MARK: - Completion (the bar becomes a suggestion strip)

    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?) {
        self.trigger = trigger
        let all = trigger.map { Completion.items(for: $0, excluding: pageId) } ?? []
        // The create row lives in its own pinned button at the end of the row.
        let suggestions = all.filter { if case .create = $0.action { return false }; return true }
        let create = trigger.flatMap(Completion.createItem(for:))
        completionItems = suggestions + (create.map { [$0] } ?? [])
        bar.show(suggestions: suggestions, create: create)
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !completionItems.isEmpty else { return false }
        switch command {
        case .accept: accept(completionItems[0])
        case .cancel:
            textView.closeCompletion()
        case .up, .down:
            return false
        }
        return true
    }

    private func accept(_ item: CompletionItem) {
        guard let trigger else { return }
        if case .slash(let command) = item.action {
            textView.closeCompletion()
            if let edit = Completion.slashEdit(command, trigger: trigger, textView: textView) { textView.apply(edit) }
            if command == .image { pickPhotos() }
            if command == .collection { pickCollection() }
            return
        }
        let parent = pageId.flatMap { App.store.summary($0) }.flatMap { $0.kind == .note ? $0.parentId : nil }
        textView.closeCompletion()
        Task { @MainActor in
            guard let insertion = await Completion.insertion(for: item, trigger: trigger, parentId: parent),
                  trigger.range.upperBound <= (textView.text as NSString).length else { return }
            let caret = trigger.range.lowerBound + (insertion as NSString).length
            textView.apply(TextEdit(range: trigger.range, replacement: insertion, selection: caret..<caret))
        }
    }
}

/// The keyboard accessory (Q10), reworked in M2 (M2-7): only the five things
/// you use. Link · Task · Bold · Indent on the left (long-press Indent for
/// Outdent), Hide Keyboard on the right. It's a clear view, not a keyboard-
/// style `UIInputView`, so the glass buttons float over the page instead of
/// sitting on a black strip. It lives in the page view, pinned above the
/// keyboard (`keyboardLayoutGuide`), so the text scrolls under it. While
/// completing, the row shows suggestions.
final class FormattingBar: UIView {
    static let height: CGFloat = 54
    weak var textView: BitTextView?
    var onPick: ((CompletionItem) -> Void)?
    /// The attach button: true = photos, false = a file.
    var onAttach: ((Bool) -> Void)?
    private let tools = UIStackView()
    private let strip = UIScrollView()
    private let stack = UIStackView()
    /// "New page" / "Create “…”", pinned at the trailing end while completing a link.
    private let create = UIButton(configuration: .glass())
    private var createItem: CompletionItem?
    private var items: [CompletionItem] = []
    private weak var attachButton: UIButton?
    /// The photo-or-file button (the journal stream has none).
    var showsAttach = true { didSet { attachButton?.isHidden = !showsAttach } }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.height))
        backgroundColor = .clear
        autoresizingMask = .flexibleWidth
        // Every tool is the same 46 pt glass circle with its glyph centered, so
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
                b.widthAnchor.constraint(equalToConstant: 46),
                b.heightAnchor.constraint(equalToConstant: 46),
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
        addSubview(tools)

        stack.axis = .horizontal
        stack.spacing = 8
        // Pills of one and two lines line up at the top (your note).
        stack.alignment = .top
        stack.translatesAutoresizingMaskIntoConstraints = false
        strip.showsHorizontalScrollIndicator = false
        strip.alwaysBounceHorizontal = true
        strip.clipsToBounds = true
        strip.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(stack)
        addSubview(strip)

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
        addSubview(create)

        NSLayoutConstraint.activate([
            tools.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            tools.centerYAnchor.constraint(equalTo: centerYAnchor),
            strip.leadingAnchor.constraint(equalTo: leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: create.leadingAnchor, constant: -4),
            strip.topAnchor.constraint(equalTo: topAnchor),
            strip.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor, constant: 4),
            stack.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor, constant: -8),
            create.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            create.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            create.heightAnchor.constraint(equalToConstant: 46),
            create.widthAnchor.constraint(lessThanOrEqualToConstant: 170),
        ])
        strip.isHidden = true
        create.isHidden = true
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

    func show(suggestions: [CompletionItem], create createItem: CompletionItem?) {
        items = suggestions
        self.createItem = createItem
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, item) in suggestions.enumerated() {
            var config = i == 0 ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
            config.title = item.title
            config.subtitle = item.subtitle.isEmpty ? nil : item.subtitle
            config.image = UIImage(systemName: item.symbol)
            config.imagePadding = 6
            config.preferredSymbolConfigurationForImage = .init(textStyle: .footnote)
            config.cornerStyle = .capsule
            config.titleLineBreakMode = .byTruncatingTail
            config.subtitleLineBreakMode = .byTruncatingTail
            config.titleTextAttributesTransformer = .init { a in
                var a = a
                a.font = .preferredFont(forTextStyle: .subheadline)
                return a
            }
            config.subtitleTextAttributesTransformer = .init { a in
                var a = a
                a.font = .preferredFont(forTextStyle: .caption2)
                return a
            }
            let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onPick?(item) })
            if let tint = item.tint, i != 0 { button.configuration?.imageColorTransformer = .init { _ in tint } }
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 240).isActive = true
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
            stack.addArrangedSubview(button)
        }
        create.configuration?.title = createItem?.title
        create.isHidden = createItem == nil
        let showing = !suggestions.isEmpty || createItem != nil
        strip.isHidden = !showing
        tools.isHidden = showing
        strip.contentOffset = .zero
    }
}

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

// MARK: - Attachments (M3)

/// Quick Look's data source for one file.
final class PreviewSource: NSObject, QLPreviewControllerDataSource {
    nonisolated(unsafe) static var key = 0
    let url: URL
    init(url: URL) { self.url = url }
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem { url as NSURL }
}

extension EditorViewController: PHPickerViewControllerDelegate {
    /// /image: the photo picker; each photo becomes a line.
    func pickPhotos() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        config.selection = .ordered
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else { return }
        Task { @MainActor in
            var lines: [String] = []
            for r in results {
                let p = r.itemProvider
                let type = [UTType.heic, .jpeg, .png, .image].first { p.hasItemConformingToTypeIdentifier($0.identifier) } ?? .image
                guard let data = await Self.load(p, type: type) else { continue }
                // HEIC stays HEIC (small, and both apps read it).
                let mime = type.preferredMIMEType ?? "image/jpeg"
                if let md = await AttachmentServices.store(data, mime: mime, name: p.suggestedName) { lines.append(md) }
            }
            textView.insertAttachmentLines(lines)
        }
    }

    /// /collection: a stock action sheet of collections; the choice becomes a `bit-view` block.
    func pickCollection() {
        let collections = App.store.summaries().filter { $0.kind == .collection }
        let sheet = UIAlertController(title: "Collection View", message: collections.isEmpty ? "No collections yet." : nil, preferredStyle: .actionSheet)
        for c in collections {
            for kind in CollectionView.Kind.allCases {
                sheet.addAction(UIAlertAction(title: "\(c.displayTitle) — \(kind.title)", style: .default) { [weak self] _ in
                    self?.textView.insertAttachmentLines([CollectionEmbed.markdown(collection: c.id, view: kind.rawValue)])
                })
            }
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = textView
        present(sheet, animated: true)
    }

    /// Choose File…: any file from Files; images show inline, the rest as chips.
    func pickFiles() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = self
        present(picker, animated: true)
    }

    private static func load(_ p: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { c in
            _ = p.loadDataRepresentation(for: type) { data, _ in c.resume(returning: data) }
        }
    }
}

extension EditorViewController: UIDocumentPickerDelegate {
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in
            var lines: [String] = []
            for url in urls {
                guard let data = try? Data(contentsOf: url) else { continue }
                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                if let md = await AttachmentServices.store(data, mime: mime, name: url.lastPathComponent) { lines.append(md) }
            }
            textView.insertAttachmentLines(lines)
        }
    }
}
