import UIKit
import BitKit
import BitTextKit

/// A page in the iPhone editor. The formatting bar (Q10) floats above the
/// keyboard and turns into the `[[` / `@` suggestion strip; the footer
/// (agenda, backlinks) scrolls with the text.
final class EditorViewController: UIViewController {

    let pageId: String
    let textView = BitTextView(theme: .iPhone)
    private var session: PageSession?
    private lazy var barHost = FormattingBarHost(screen: self, showsAttach: true) { [weak self] _ in .page(self?.session?.pageId) }
    private let footer = PageFooterView()
    private var footerModel: PageFooterModel?
    private var subpagesObservation: StoreObservation?
    private var contentObservation: NSKeyValueObservation?
    var startEditingTitle = false
    /// Opened from Tasks: the caret goes to the end of this line (0-based).
    var startLine: Int?
    /// Tasks ▸ New Task: a new task line at the end, ready to type.
    var startNewTask = false
    /// Opened from a heading link (M7-1): the caret at that heading's start.
    var startHeading: String?
    /// Handoff, restoration or an `open` from a nearby device (M9-5): that
    /// line near the top, the keyboard down.
    var startRevealLine: Int?
    private let properties = PropertiesGridView()
    /// Subpages under the text (M5-11): the drill-in is the page itself.
    private lazy var subpages = PageChildrenListView(pageId: pageId)
    private var parentObservation: StoreObservation?
    private var parentPage: Page?
    private var editingObserver: NSObjectProtocol?

    init(pageId: String) {
        self.pageId = pageId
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
        footer.onLinkMention = { [weak self] m in self?.footerModel?.link(m) }
        textView.addSubview(subpages)
        subpages.host = self
        subpages.onOpen = { [weak self] id in self?.openPage(id) }
        subpages.onHeightChange = { [weak self] in self?.layoutFooter() }
        subpages.onNewPage = { [weak self] in
            guard let self else { return }
            PageHost.newPage(parent: pageId, from: self)
        }
        contentObservation = textView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.layoutFooter() }
        }

        barHost.textView = textView
        // The bar is made on the first edit, not with the screen (its glass
        // buttons were most of an editor's first open; reading needs none).
        editingObserver = NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: textView,
                                                                 queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.barHost.isPinned else { return }
                self.barHost.pinAboveKeyboard(in: self.view, scrollView: self.textView)
            }
        }
        textView.completionDelegate = barHost
        // Find in page (the stock find bar; ⌘F on a hardware keyboard).
        textView.isFindInteractionEnabled = true
        // Properties (Q-E): a grid in the space after the title.
        properties.host = self
        properties.onHeightChange = { [weak self] in self?.updatePropertiesHeight() }
        properties.onOpenPage = { [weak self] id in self?.openPage(id) }
        textView.titleAccessory = properties
        textView.callbacks.textChanged = { [weak self] in
            self?.session?.textChanged()
            self?.userActivity?.needsSave = true
        }
        // Where you are moves on a scroll too (Handoff reads it when asked, M9-5).
        textView.panGestureRecognizer.addTarget(self, action: #selector(textPanned(_:)))
        PageHost.wire(textView, in: self, pageId: { [weak self] in self?.pageId }, openPage: { [weak self] id in self?.openPage(id) },
                      openDate: { [weak self] iso in self?.openDay(iso) })

        let session = PageSession(pageId: pageId, textView: textView)
        self.session = session
        session.pageChanged = { [weak self] page in self?.pageChanged(page) }
        pageChanged(session.page)
        observeFooter(session.page)
        LaunchHooks.configure(self)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if startEditingTitle {
            startEditingTitle = false
            textView.focusEndOfTitle()
        }
        if let line = startLine {
            startLine = nil
            textView.caretToEnd(ofLine: line)
        }
        if startNewTask {
            startNewTask = false
            textView.startTaskAtEnd()
        }
        if let heading = startHeading {
            startHeading = nil
            textView.revealHeading(heading)
        }
        if let line = startRevealLine {
            startRevealLine = nil
            textView.revealLine(line)
        }
    }

    @objc private func textPanned(_ pan: UIPanGestureRecognizer) {
        if pan.state == .ended { userActivity?.needsSave = true }
    }

    /// The shared place activity (M9-5), before it goes out: UIKit empties
    /// its `userInfo` first, so the page goes in again with the line.
    override func updateUserActivityState(_ activity: NSUserActivity) {
        super.updateUserActivityState(activity)
        activity.addUserInfoEntries(from: isViewLoaded ? ["page": pageId, "line": textView.currentLine] : ["page": pageId])
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session?.save()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Daily notes keep the day stepper in the toolbar.
        navigationController?.setToolbarHidden(toolbarItems?.isEmpty ?? true, animated: animated)
    }

    deinit {
        MainActor.assumeIsolated {
            session?.close()
            if let editingObserver { NotificationCenter.default.removeObserver(editingObserver) }
        }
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

    /// Text with no page behind it (benchmarks, the sample PDF export).
    func loadDetached(_ text: String) {
        loadViewIfNeeded()
        session?.close()
        session = nil
        footerModel = nil
        subpagesObservation = nil
        subpages.update(PageTree([]))
        toolbarItems = nil
        navigationController?.setToolbarHidden(true, animated: false)
        footer.show(PageFooterModel.Content())
        textView.load(text)
        layoutFooter()
    }

    /// `-BitFont`: the text's font until the page's own settings change.
    func setFont(_ font: PageFont) {
        setTheme(font: font, width: nil)
    }

    private func setTheme(font: PageFont, width: PageWidth?) {
        textView.setPage(font: font, width: width)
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
        textView.titleAccessoryHeight = properties.fittingHeight
    }

    /// ⋯ ▸ Revert To: the page's kept versions, newest first (M2-9). Picking
    /// one shows what restoring it changes, with Cancel and Restore (M7-6).
    private func revertMenu(_ pageId: String) -> UIMenu {
        let revisions = App.store.revisions(pageId).prefix(RevisionLabels.menuLimit)
        let children: [UIMenuElement] = revisions.isEmpty
            ? [UIAction(title: RevisionLabels.noneTitle, attributes: .disabled) { _ in }]
            : revisions.map { r in
                UIAction(title: RevisionLabels.title(r), subtitle: RevisionLabels.detail(r)) { [weak self] _ in
                    self?.showRevision(r)
                }
            }
        return UIMenu(title: "Revert To", image: UIImage(systemName: "clock.arrow.circlepath"), children: children)
    }

    func showRevision(_ r: Revision) {
        session?.save()
        RevisionSheet.present(r, current: textView.text, from: self) { [weak self] in
            Task { await self?.session?.revert(to: r.id) }
        }
    }

    private func configureItems(_ page: Page) {
        let aa = UIBarButtonItem(image: UIImage(systemName: "textformat.size"), primaryAction: UIAction { [weak self] _ in
            self?.showSettings()
        })
        aa.accessibilityLabel = "Page settings"
        let more = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self, let s = App.store.summary(page.id) else { return completion([]) }
                // Its sections inline (as a submenu it showed as an empty first row with a chevron):
                // the page, then what's in it, then sharing, then Move to Trash.
                completion(PageActions.menu(for: s, from: self, sourceView: nil,
                                            onDeleted: { [weak self] in self?.navigationController?.popViewController(animated: true) },
                   content: [UIAction(title: "Find in Page", image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
                                 self?.textView.findInteraction?.presentFindNavigator(showingReplace: false)
                             },
                             UIMenu(title: "Add Property", image: UIImage(systemName: "plus.rectangle.on.rectangle"),
                                    children: CollectionSupport.uiMenu(self.properties.addMenu()).children),
                             UIAction(title: page.kind == .collection ? "Show Collection" : "Turn into Collection",
                                      image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in self?.turnIntoCollection(page) }],
                   output: [UIAction(title: "Print or Export…", image: UIImage(systemName: "printer")) { [weak self] _ in
                                guard let self else { return }
                                self.session?.save()
                                PDFExport.run(pageId: page.id, markdown: textView.text, font: textView.theme.font, from: self)
                            },
                            self.revertMenu(page.id)]).children)
            },
        ]))
        more.accessibilityLabel = "More"
        navigationItem.rightBarButtonItems = [more, aa]
        configureDayBar(page)
    }

    /// A daily note steps through days from the bottom toolbar (previous,
    /// Today, next), so the navigation bar keeps two trailing items like
    /// every page (B1: at most three).
    private func configureDayBar(_ page: Page) {
        guard let date = page.dailyDate else {
            toolbarItems = nil
            return
        }
        let prev = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), primaryAction: UIAction { [weak self] _ in
            self?.openDay(DailyNotes.adding(days: -1, to: date), replace: true)
        })
        prev.accessibilityLabel = "Previous Day"
        let next = UIBarButtonItem(image: UIImage(systemName: "chevron.right"), primaryAction: UIAction { [weak self] _ in
            self?.openDay(DailyNotes.adding(days: 1, to: date), replace: true)
        })
        next.accessibilityLabel = "Next Day"
        let today = DailyNotes.today()
        let todayItem = UIBarButtonItem(title: Place.todayTitle, primaryAction: UIAction { [weak self] _ in
            self?.openDay(today, replace: true)
        })
        todayItem.isHidden = date == today
        toolbarItems = [prev, .flexibleSpace(), todayItem, .flexibleSpace(), next]
        if view.window != nil { navigationController?.setToolbarHidden(false, animated: false) }
    }

    /// ⋯ ▸ Turn into Collection: the same page, on the collection screen.
    private func turnIntoCollection(_ page: Page) {
        let id = page.id
        Task { @MainActor in
            if page.kind != .collection { try? await App.store.setCollection(id, true) }
            self.session?.save()
            var stack = self.navigationController?.viewControllers ?? []
            stack.removeAll { ($0 as? CollectionViewController)?.collectionId == id }
            if let i = stack.firstIndex(of: self) { stack[i] = CollectionViewController(collectionId: id) }
            self.navigationController?.setViewControllers(stack, animated: true)
        }
    }

    private func observeFooter(_ page: Page?) {
        guard let page else { return }
        footerModel = PageFooterModel(page: page) { [weak self] content in
            self?.footer.show(content)
            self?.layoutFooter()
        }
        // Subpages (M5-11): daily notes and templates list none.
        if page.kind != .daily, page.kind != .template {
            subpagesObservation = App.store.observeSummaries { [weak self] s in self?.subpages.update(PageTree(s)) }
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
        let childHeight = subpages.fittingHeight
        let bottom = 48 + childHeight + height
        if abs(textView.textContainerInset.bottom - bottom) > 0.5 { textView.textContainerInset.bottom = bottom }
        let top = textView.contentSize.height - bottom + 8
        subpages.isHidden = subpages.isEmpty
        subpages.frame = CGRect(x: textView.textContainerInset.left, y: top, width: width, height: childHeight)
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

    /// A daily note steps through days with the Mac's keys (Go ▸ Previous Day, Next Day).
    override var keyCommands: [UIKeyCommand]? {
        guard session?.page?.dailyDate != nil else { return nil }
        return [UIKeyCommand(title: "Previous Day", action: #selector(previousDay), input: "[", modifierFlags: [.command, .alternate]),
                UIKeyCommand(title: "Next Day", action: #selector(nextDay), input: "]", modifierFlags: [.command, .alternate])]
    }

    @objc private func previousDay() {
        if let date = session?.page?.dailyDate { openDay(DailyNotes.adding(days: -1, to: date), replace: true) }
    }

    @objc private func nextDay() {
        if let date = session?.page?.dailyDate { openDay(DailyNotes.adding(days: 1, to: date), replace: true) }
    }

    private func showSettings() {
        presentFitting(PageSettingsSheet(pageId: pageId, text: textView.text), keepsPageLive: true, opaque: true)
    }

}
