import UIKit
import QuickLook
import BitKit
import BitTextKit

/// The journal stream (5-1, M5-3, M5-8): newest first, the days with
/// writing (plus today, and any day opened this visit), each editable right
/// where it is.
///
/// - One `BitTextView` per day on screen, in a reused cell (never one giant
///   text view): only the days in view (and a few prefetched) have a live
///   text view and a `PageSession`, which saves and merges like the editor.
/// - A day's title line (as the editor draws it) opens its full page.
/// - Skipped days between two shown days are one quiet gap marker ("3 days",
///   or the day's short name); a tap lists them (a date picker past a month),
///   and the day picked is made, appears in place and gets the caret.
/// - The formatting bar floats above the keyboard, as in the editor, and the
///   caret line stays in view while you type.
final class JournalViewController: UIViewController, UICollectionViewDelegate, BitTextViewCompletionDelegate {

    nonisolated private enum Item: Hashable, Sendable {
        case day(String)
        /// The days strictly between two shown days, newest first.
        case gap(newer: String, older: String)
    }

    private var collectionView: JournalCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var days: [JournalDay] = []
    private var byIso: [String: JournalDay] = [:]
    private var observation: StoreObservation?
    /// Blank days opened in this visit: they stay until you leave.
    private var opened = Set<String>()
    /// Made on the first edit: its glass buttons cost ~230 ms the first time
    /// (Simulator, Release), which opening the stream shouldn't pay.
    private lazy var bar = FormattingBar()
    private var barReady = false
    private weak var active: BitTextView?
    private var completionItems: [CompletionItem] = []
    private var trigger: CompletionTrigger?
    private let cells = NSHashTable<JournalDayCell>.weakObjects()
    private var scrolledToToday = false
    /// The day to scroll to (and unfold) once it is in the stream.
    private var pendingScroll: String?

    /// Benchmarks: when the stream first laid out its days.
    var onFirstLayout: (() -> Void)?
    private(set) var created = CACurrentMediaTime()

    init() {
        super.init(nibName: nil, bundle: nil)
        title = "Journal"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    var scrollView: UICollectionView { collectionView }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .systemBackground
        let layout = UICollectionViewCompositionalLayout { _, env in
            let s = NSCollectionLayoutSection.list(using: config, layoutEnvironment: env)
            s.contentInsets.bottom = 40
            return s
        }
        collectionView = JournalCollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        collectionView.selfSizingInvalidation = .enabledIncludingConstraints
        view.addSubview(collectionView)
        view.keyboardLayoutGuide.usesBottomSafeArea = false
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        configureDataSource()
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "calendar"), primaryAction: UIAction { [weak self] _ in
            self?.showDatePicker(from: nil, to: nil)
        })
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Go to Date"

        observation = App.store.observeJournal { [weak self] days in self?.apply(days) }
        // Today always has a note to write in.
        Task { try? await App.store.dailyPage(DailyNotes.today()) }
        NotificationCenter.default.addObserver(forName: .bitSaveNow, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveAll() }
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.observation = App.store.observeJournal { [weak self] days in self?.apply(days) }
                Task { try? await App.store.dailyPage(DailyNotes.today()) }
            }
        }
        NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let id, let tv = self.cells.allObjects.first(where: { ObjectIdentifier($0.textView) == id })?.textView else { return }
                self.active = tv
                if !self.barReady { self.configureBar() }
                self.bar.textView = tv
                self.revealCaret(animated: true)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setToolbarHidden(true, animated: animated)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveAll()
    }

    private func saveAll() {
        for cell in cells.allObjects { cell.session?.save() }
    }

    private var laidOutOnce = false

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !scrolledToToday, !days.isEmpty, collectionView.bounds.height > 0 {
            scrolledToToday = true
            scrollToDay(DailyNotes.today(), animated: false)
        }
        if !laidOutOnce, !days.isEmpty, !collectionView.visibleCells.isEmpty {
            laidOutOnce = true
            onFirstLayout?()
        }
    }

    // MARK: - Data

    private func configureDataSource() {
        let dayCell = UICollectionView.CellRegistration<JournalDayCell, Item> { [weak self] cell, ip, item in
            guard let self, case .day(let iso) = item else { return }
            cells.add(cell)
            cell.owner = self
            cell.configure(byIso[iso] ?? JournalDay(iso: iso, pageId: nil, isBlank: true))
            // A gap marker draws its own hairlines: no rule above it.
            let items = dataSource.snapshot().itemIdentifiers
            if ip.item + 1 < items.count, case .gap = items[ip.item + 1] { cell.showsRule = false } else { cell.showsRule = true }
        }
        let gapCell = UICollectionView.CellRegistration<JournalGapCell, Item> { [weak self] cell, _, item in
            guard let self, case .gap(let newer, let older) = item else { return }
            let skipped = Self.days(between: newer, and: older)
            cell.configure(skipped: skipped) { [weak self] iso in self?.goTo(iso) } pickDate: { [weak self] in
                self?.showDatePicker(from: skipped.last, to: skipped.first)
            }
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, ip, item in
            switch item {
            case .day: cv.dequeueConfiguredReusableCell(using: dayCell, for: ip, item: item)
            case .gap: cv.dequeueConfiguredReusableCell(using: gapCell, for: ip, item: item)
            }
        }
    }

    /// The days strictly between two ISO days, newest first.
    static func days(between newer: String, and older: String) -> [String] {
        var out: [String] = []
        var d = DailyNotes.adding(days: -1, to: newer)
        while d > older, out.count < 4000 {
            out.append(d)
            d = DailyNotes.adding(days: -1, to: d)
        }
        return out
    }

    /// Shown: days with writing, today, and days opened this visit.
    private func isShown(_ day: JournalDay) -> Bool {
        !day.isBlank || day.iso == DailyNotes.today() || opened.contains(day.iso)
    }

    private func items(for days: [JournalDay]) -> [Item] {
        let shown = days.filter(isShown).map(\.iso)
        var items: [Item] = []
        for (i, iso) in shown.enumerated() {
            if i > 0, DailyNotes.adding(days: -1, to: shown[i - 1]) != iso {
                items.append(.gap(newer: shown[i - 1], older: iso))
            }
            items.append(.day(iso))
        }
        return items
    }

    private func apply(_ new: [JournalDay]) {
        let old = byIso
        days = new
        byIso = Dictionary(new.map { ($0.iso, $0) }, uniquingKeysWith: { a, _ in a })
        reloadItems(changedFrom: old)
        if let iso = pendingScroll, byIso[iso]?.pageId != nil {
            pendingScroll = nil
            reveal(iso, focus: true)
        }
    }

    private func reloadItems(changedFrom old: [String: JournalDay]) {
        var snap = NSDiffableDataSourceSnapshot<Int, Item>()
        snap.appendSections([0])
        snap.appendItems(items(for: days))
        // A day whose page appeared (today's, just made) gets its text.
        let changed = snap.itemIdentifiers.filter { item in
            guard case .day(let iso) = item, let o = old[iso], let n = byIso[iso] else { return false }
            return o.pageId != n.pageId
        }
        // ...and a day whose next item changed (a gap came or went) gets its rule right.
        let items = snap.itemIdentifiers
        func beforeGaps(_ all: [Item]) -> Set<Item> {
            Set(all.indices.compactMap { i -> Item? in
                if case .gap = all[i], i > 0 { return all[i - 1] }
                return nil
            })
        }
        let before = beforeGaps(dataSource.snapshot().itemIdentifiers)
        let now = beforeGaps(items)
        let rules = before.symmetricDifference(now).filter { items.contains($0) && !changed.contains($0) }
        snap.reconfigureItems(changed + rules)
        dataSource.apply(snap, animatingDifferences: false)
    }

    func indexPath(of iso: String) -> IndexPath? {
        dataSource.snapshot().itemIdentifiers.firstIndex(of: .day(iso)).map { IndexPath(item: $0, section: 0) }
    }

    func scrollToDay(_ iso: String, animated: Bool) {
        guard let ip = indexPath(of: iso) else { return }
        collectionView.scrollToItem(at: ip, at: .top, animated: animated)
    }

    /// Brings a day into view (and, to write, the caret to its end).
    private func reveal(_ iso: String, focus: Bool) {
        guard let ip = indexPath(of: iso) else { return }
        collectionView.scrollToItem(at: ip, at: .top, animated: false)
        collectionView.layoutIfNeeded()
        if focus, let cell = collectionView.cellForItem(at: ip) as? JournalDayCell { cell.focusAtEnd() }
    }

    /// A day picked from a gap, the date picker or a date link: its note is
    /// made if needed, shows in place, scrolls into view with the caret in it.
    func goTo(_ iso: String) {
        opened.insert(iso)
        if byIso[iso]?.pageId != nil {
            reloadItems(changedFrom: byIso)
            reveal(iso, focus: true)
            return
        }
        pendingScroll = iso
        Task { try? await App.store.dailyPage(iso) }
    }

    // MARK: - Selection

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool { false }

    // MARK: - Navigation

    func openPage(_ id: String) {
        guard App.store.page(id) != nil else { return }
        saveAll()
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    /// A date link in a day: that day, in the stream.
    func openDay(_ iso: String) { goTo(iso) }

    /// Go to Date: a stock inline date picker (bounded to a gap's days from its marker).
    private func showDatePicker(from: String?, to: String?) {
        let sheet = DayPickerSheet(selected: to ?? DailyNotes.today(),
                                   minimum: from.flatMap { DailyNotes.date(fromISO: $0) },
                                   maximum: to.flatMap { DailyNotes.date(fromISO: $0) }) { [weak self] iso in
            self?.goTo(iso)
        }
        presentFitting(sheet)
    }

    // MARK: - Typing

    /// A day's text changed: the cell resizes itself (self-sizing), then the
    /// caret line is brought into view.
    func dayTextChanged(_ cell: JournalDayCell) {
        DispatchQueue.main.async { [weak self] in self?.revealCaret(animated: false) }
    }

    func revealCaret(animated: Bool) {
        guard let tv = active, tv.isFirstResponder, let r = tv.selectedTextRange else { return }
        collectionView.layoutIfNeeded()
        let caret = tv.caretRect(for: r.end)
        guard !caret.isNull, !caret.isInfinite else { return }
        let rect = collectionView.convert(caret, from: tv).insetBy(dx: 0, dy: -16)
        let visible = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        guard !visible.contains(rect) else { return }
        collectionView.revealRect(rect, animated: animated)
    }

    // MARK: - Formatting bar (as in the editor)

    private func configureBar() {
        barReady = true
        bar.onPick = { [weak self] item in self?.accept(item) }
        bar.showsAttach = false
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
        edge.scrollView = collectionView
        edge.edge = .bottom
        bar.addInteraction(edge)
        for (name, showing) in [(UIResponder.keyboardWillShowNotification, true), (UIResponder.keyboardWillHideNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setBarVisible(showing) }
            }
        }
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revealCaret(animated: true) }
        }
    }

    private func setBarVisible(_ visible: Bool) {
        let show = visible && active?.isFirstResponder == true && view.window != nil
        guard show != !bar.isHidden || bar.alpha != (show ? 1 : 0) else { return }
        if show { bar.isHidden = false }
        let inset = show ? FormattingBar.height + 4 : 0
        collectionView.contentInset.bottom = inset
        collectionView.verticalScrollIndicatorInsets.bottom = inset
        UIView.animate(withDuration: 0.2, animations: { self.bar.alpha = show ? 1 : 0 }) { _ in
            if !show && self.bar.alpha == 0 { self.bar.isHidden = true }
        }
    }

    func textView(_ textView: BitTextView, completionChanged trigger: CompletionTrigger?) {
        active = textView
        if !barReady { configureBar() }
        bar.textView = textView
        self.trigger = trigger
        let pageId = (cells.allObjects.first { $0.textView === textView })?.session?.pageId
        let all = trigger.map { Completion.items(for: $0, excluding: pageId) } ?? []
        let suggestions = all.filter { if case .create = $0.action { return false }; return true }
        let create = trigger.flatMap(Completion.createItem(for:))
        completionItems = suggestions + (create.map { [$0] } ?? [])
        bar.show(suggestions: suggestions, create: create)
    }

    func textView(_ textView: BitTextView, completionCommand command: CompletionCommand) -> Bool {
        guard trigger != nil, !completionItems.isEmpty else { return false }
        switch command {
        case .accept: accept(completionItems[0])
        case .cancel: textView.closeCompletion()
        case .up, .down: return false
        }
        return true
    }

    private func accept(_ item: CompletionItem) {
        guard let trigger, let textView = active else { return }
        if case .slash(let command) = item.action {
            textView.closeCompletion()
            if let edit = Completion.slashEdit(command, trigger: trigger, textView: textView) { textView.apply(edit) }
            return
        }
        textView.closeCompletion()
        Task { @MainActor in
            guard let insertion = await Completion.insertion(for: item, trigger: trigger, parentId: nil),
                  trigger.range.upperBound <= (textView.text as NSString).length else { return }
            let caret = trigger.range.lowerBound + (insertion as NSString).length
            textView.apply(TextEdit(range: trigger.range, replacement: insertion, selection: caret..<caret))
        }
    }

    // MARK: - Text view callbacks (as in the editor)

    func wire(_ tv: BitTextView) {
        tv.completionDelegate = self
        tv.callbacks.openPage = { [weak self] id in self?.openPage(id) }
        tv.callbacks.openDate = { [weak self] iso in self?.openDay(iso) }
        tv.callbacks.storeAttachment = { data, mime, name in await AttachmentServices.store(data, mime: mime, name: name) }
        tv.callbacks.openAttachment = { [weak self] src in
            guard let self, let url = AttachmentServices.namedFile(src) else { return }
            let ql = QLPreviewController()
            let source = PreviewSource(url: url)
            ql.dataSource = source
            objc_setAssociatedObject(ql, &PreviewSource.key, source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            self.present(ql, animated: true)
        }
        tv.callbacks.editTable = { [weak self] table, save in
            let nav = UINavigationController(rootViewController: TableEditorController(table: table, save: save))
            nav.sheetPresentationController?.detents = [.medium(), .large()]
            nav.sheetPresentationController?.prefersGrabberVisible = true
            self?.present(nav, animated: true)
        }
        tv.makeEmbed = { [weak self] id, view in
            let v = EmbeddedCollectionView(collectionId: id, view: view)
            v.onOpen = { id in self?.openPage(id) }
            return v
        }
    }
}

/// The stream's scroller. A day's text view doesn't scroll, so UIKit hands
/// its "show this range" requests (a load putting the caret at the start, a
/// selection) to the nearest scroll view: this one. Taken as asked, a day
/// loading below the screen pulled the stream down to it, and the next one
/// further, to the end. Only the day being edited may move the stream.
final class JournalCollectionView: UICollectionView {
    private var revealing = false

    func revealRect(_ rect: CGRect, animated: Bool) {
        revealing = true
        super.scrollRectToVisible(rect, animated: animated)
        revealing = false
    }

    override func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        guard revealing || isEditingDay else { return }
        super.scrollRectToVisible(rect, animated: animated)
    }

    private var isEditingDay: Bool {
        visibleCells.contains { ($0 as? JournalDayCell)?.textView.isFirstResponder == true }
    }
}

/// One day of the stream: the day's note in a `BitTextView` that doesn't
/// scroll (the stream does), sized to its text. The title line is a button
/// to the full page, with a quiet chevron after the title.
final class JournalDayCell: UICollectionViewCell {
    let textView = BitTextView(theme: .iPhone)
    private(set) var session: PageSession?
    private(set) var iso: String?
    weak var owner: JournalViewController? {
        didSet { if owner !== oldValue, let owner { owner.wire(textView) } }
    }
    private let titleButton = UIButton(type: .custom)
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward",
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
    private let rule = UIView()
    private var fontKey: String?
    var showsRule = true { didSet { rule.isHidden = !showsRule } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        textView.automaticFullLayout = false
        textView.ownsUndo = true
        textView.isScrollEnabled = false
        // A day's title is a header in the stream, not a page title (your note: too big).
        var theme = textView.engine.theme
        theme.titleScale = 22.0 / 17
        textView.engine.theme = theme
        textView.textContainerInset = UIEdgeInsets(top: 14, left: BitLook.textMargin, bottom: 18, right: BitLook.textMargin)
        textView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(textView)
        rule.backgroundColor = .separator
        rule.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(rule)
        NSLayoutConstraint.activate([
            textView.topAnchor.constraint(equalTo: contentView.topAnchor),
            textView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rule.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: BitLook.textMargin),
            rule.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -BitLook.textMargin),
            rule.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            rule.heightAnchor.constraint(equalToConstant: 1 / 3),
        ])
        titleButton.addAction(UIAction { [weak self] _ in
            guard let self, let id = self.session?.pageId else { return }
            self.owner?.openPage(id)
        }, for: .primaryActionTriggered)
        titleButton.accessibilityLabel = "Open day"
        textView.addSubview(titleButton)
        chevron.tintColor = .tertiaryLabel
        chevron.isUserInteractionEnabled = false
        textView.addSubview(chevron)
        textView.callbacks.textChanged = { [weak self] in
            guard let self else { return }
            self.session?.textChanged()
            self.setNeedsLayout()
            self.owner?.dayTextChanged(self)
        }
        backgroundConfiguration = .clear()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ day: JournalDay) {
        iso = day.iso
        guard let id = day.pageId else {
            session?.close()
            session = nil
            textView.load(DailyNotes.body(for: day.iso, template: nil))
            textView.isEditable = false
            return
        }
        textView.isEditable = true
        guard session?.pageId != id else { return }
        session?.close()
        let s = PageSession(pageId: id, textView: textView, touchRecent: false)
        s.pageChanged = { [weak self] page in self?.applyFont(page) }
        session = s
        applyFont(s.page)
        setNeedsLayout()
    }

    private func applyFont(_ page: Page?) {
        let key = page?.font ?? ""
        guard key != fontKey else { return }
        fontKey = key
        var theme = textView.engine.theme
        theme.font = page?.font.flatMap(PageFont.init(rawValue:)) ?? .sfPro
        if theme != textView.engine.theme { textView.engine.theme = theme }
    }

    func focusAtEnd() {
        _ = textView.becomeFirstResponder()
        let n = (textView.text as NSString).length
        textView.selectedRange = NSRange(location: n, length: 0)
        owner?.revealCaret(animated: false)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if textView.isFirstResponder { textView.resignFirstResponder() }
        session?.close()
        session = nil
        iso = nil
    }

    /// The title button covers the first line; the chevron sits after its text.
    override func layoutSubviews() {
        super.layoutSubviews()
        let text = textView.text as NSString
        let nl = text.range(of: "\n").location
        let end = nl == NSNotFound ? text.length : nl
        guard end > 0, let tlm = textView.textLayoutManager,
              let fragment = tlm.textLayoutFragment(for: tlm.documentRange.location) else {
            titleButton.frame = .zero
            chevron.isHidden = true
            return
        }
        if fragment.state != .layoutAvailable { tlm.ensureLayout(for: fragment.rangeInElement) }
        let inset = textView.textContainerInset
        let frame = fragment.layoutFragmentFrame.offsetBy(dx: inset.left, dy: inset.top)
        titleButton.frame = CGRect(x: 0, y: 0, width: textView.bounds.width, height: frame.maxY)
        guard let last = fragment.textLineFragments.last else { chevron.isHidden = true; return }
        let lineRect = last.typographicBounds.offsetBy(dx: frame.minX, dy: frame.minY)
        var lineEnd = lineRect.minX + last.typographicBounds.width
        if let p = textView.positionAt(end) {
            let caret = textView.caretRect(for: p)
            if !caret.isNull, !caret.isInfinite, caret.minX > 0 { lineEnd = caret.minX }
        }
        let size = chevron.intrinsicContentSize
        chevron.frame = CGRect(x: min(lineEnd + 8, textView.bounds.width - inset.right - size.width),
                               y: lineRect.midY - size.height / 2, width: size.width, height: size.height)
        chevron.isHidden = session == nil
    }
}

private extension BitTextView {
    func positionAt(_ offset: Int) -> UITextPosition? {
        position(from: beginningOfDocument, offset: offset)
    }
}

/// Skipped days between two shown days (M5-8): hairlines either side of a
/// short centered label ("3 days", or the one day's short name). A tap lists
/// the days, newest first (a stock menu), or past a month opens a date picker.
final class JournalGapCell: UICollectionViewCell {
    private let button = UIButton(type: .system)
    private let label = UILabel()
    private let left = UIView()
    private let right = UIView()
    private var skipped: [String] = []
    private var onPick: ((String) -> Void)?
    private var onPickDate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        for v in [left, right] { v.backgroundColor = .separator }
        for v in [left, right, label, button] as [UIView] { contentView.addSubview(v) }
        button.showsMenuAsPrimaryAction = true
        button.addAction(UIAction { [weak self] _ in
            guard let self, self.skipped.count > 31 else { return }
            self.onPickDate?()
        }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(skipped: [String], pick: @escaping (String) -> Void, pickDate: @escaping () -> Void) {
        self.skipped = skipped
        onPick = pick
        onPickDate = pickDate
        label.text = skipped.count == 1 ? Self.shortName(skipped[0]) : "\(skipped.count) days"
        button.accessibilityLabel = skipped.count == 1 ? "Write on \(label.text ?? "")" : "\(skipped.count) days without notes"
        if skipped.count <= 31 {
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(title: skipped.count == 1 ? "" : "Write on", children: skipped.map { iso in
                UIAction(title: Self.longName(iso), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.onPick?(iso) }
            })
        } else {
            button.showsMenuAsPrimaryAction = false
            button.menu = nil
        }
        setNeedsLayout()
    }

    static func shortName(_ iso: String) -> String {
        guard let d = DailyNotes.date(fromISO: iso) else { return iso }
        let sameYear = iso.prefix(4) == DailyNotes.today().prefix(4)
        return sameYear ? d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            : d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }

    static func longName(_ iso: String) -> String {
        guard let d = DailyNotes.date(fromISO: iso) else { return iso }
        return d.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority h: UILayoutPriority,
                                          verticalFittingPriority v: UILayoutPriority) -> CGSize {
        CGSize(width: targetSize.width, height: 44)
    }

    override func preferredLayoutAttributesFitting(_ attrs: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let a = super.preferredLayoutAttributesFitting(attrs)
        a.size.height = 44
        return a
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        let m = BitLook.textMargin
        let w = min(ceil(label.intrinsicContentSize.width), b.width - 2 * m - 40)
        label.frame = CGRect(x: (b.width - w) / 2, y: 0, width: w, height: b.height)
        let hair = 1 / max(1, traitCollection.displayScale)
        left.frame = CGRect(x: m, y: (b.height - hair) / 2, width: max(0, label.frame.minX - 10 - m), height: hair)
        right.frame = CGRect(x: label.frame.maxX + 10, y: (b.height - hair) / 2, width: max(0, b.width - m - label.frame.maxX - 10), height: hair)
        button.frame = b
    }
}

/// Go to Date (M5-8): the stock inline date picker in a fitting sheet.
final class DayPickerSheet: UIViewController, FittingSheet {
    private let picker = UIDatePicker()
    private let onPick: (String) -> Void
    private(set) var fittingHeight: CGFloat = 470

    init(selected: String, minimum: Date?, maximum: Date?, onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        super.init(nibName: nil, bundle: nil)
        title = "Go to Date"
        picker.datePickerMode = .date
        picker.preferredDatePickerStyle = .inline
        var calendar = Calendar.current
        calendar.firstWeekday = JournalSettings.firstWeekday
        picker.calendar = calendar
        picker.minimumDate = minimum
        picker.maximumDate = maximum
        picker.date = DailyNotes.date(fromISO: selected) ?? Date()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Today", primaryAction: UIAction { [weak self] _ in
            self?.pick(DailyNotes.today())
        })
        if let max = picker.maximumDate, max < Calendar.current.startOfDay(for: Date()) { navigationItem.leftBarButtonItem = nil }
        picker.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.pick(DailyNotes.isoDate(self.picker.date))
        }, for: .valueChanged)
        picker.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            picker.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = picker.frame.maxY + 8
        if picker.frame.height > 0, abs(height - fittingHeight) > 1 {
            fittingHeight = height
            refit()
        }
    }

    private func pick(_ iso: String) {
        dismiss(animated: true) { [onPick] in onPick(iso) }
    }
}
