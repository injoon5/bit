import UIKit
import BitKit
import BitTextKit

/// The journal stream: newest first, the days with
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
final class JournalViewController: UIViewController, UICollectionViewDelegate {

    private typealias Item = JournalStream.Item

    private var collectionView: JournalCollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var days: [JournalDay] = []
    private var byIso: [String: JournalDay] = [:]
    private var stream = JournalStream(days: [], today: "", opened: [])
    private var observation: StoreObservation?
    private var todayNote = TodayNote()
    /// Blank days opened in this visit: they stay until you leave.
    private var opened = Set<String>()
    /// The bar is made on the first edit (its glass buttons cost ~230 ms the
    /// first time, Simulator, Release), which opening the stream shouldn't pay.
    /// A day leaves itself out of `[[`; a page made from it goes to the top level.
    private lazy var barHost: FormattingBarHost = {
        let host = FormattingBarHost(screen: self, showsAttach: false) { [weak self] tv in
            Completion.Context(pageId: self?.cells.allObjects.first { $0.textView === tv }?.session?.pageId, parentId: nil)
        }
        host.onComplete = { [weak self] tv in self?.activate(tv) }
        return host
    }()
    private weak var active: BitTextView?
    private let cells = NSHashTable<JournalDayCell>.weakObjects()
    private var scrolledToToday = false

    /// The journal benchmark's one hook: when the stream first laid out its
    /// days, with the scroll view it sweeps.
    var onFirstLayout: ((UICollectionView) -> Void)?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = Place.journal.title
        navigationItem.largeTitleDisplayMode = .never
        // Writing happens here too: the bar stays put while the caret scrolls the content.
        navigationItem.navigationBarMinimization = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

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
        NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                guard let self, let id, let tv = self.cells.allObjects.first(where: { ObjectIdentifier($0.textView) == id })?.textView else { return }
                self.activate(tv)
                self.revealCaret(animated: true)
            }
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showToolbar(false, animated: animated)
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
            onFirstLayout?(collectionView)
        }
    }

    // MARK: - Data

    private func configureDataSource() {
        let dayCell = UICollectionView.CellRegistration<JournalDayCell, Item> { [weak self] cell, ip, item in
            guard let self, case .day(let iso) = item else { return }
            cells.add(cell)
            cell.owner = self
            cell.configure(byIso[iso] ?? JournalDay(iso: iso, pageId: nil, isBlank: true))
            cell.showsRule = !stream.isFollowedByGap(ip.item)
        }
        let gapCell = UICollectionView.CellRegistration<JournalGapCell, Item> { [weak self] cell, _, item in
            guard let self, case .gap(let newer, let older) = item else { return }
            let skipped = JournalStream.skipped(newer: newer, older: older)
            cell.configure(skipped: skipped) { [weak self] iso in self?.goTo(iso, writing: true) } pickDate: { [weak self] in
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

    private func apply(_ new: [JournalDay]) {
        todayNote.ensure()
        let old = byIso
        days = new
        byIso = Dictionary(new.map { ($0.iso, $0) }, uniquingKeysWith: { a, _ in a })
        reloadItems(changedFrom: old)
    }

    private func reloadItems(changedFrom old: [String: JournalDay]) {
        let shown = stream
        stream = JournalStream(days: days, today: DailyNotes.today(), opened: opened)
        var snap = NSDiffableDataSourceSnapshot<Int, Item>()
        snap.appendSections([0])
        snap.appendItems(stream.items)
        // A day whose page appeared (today's, just made) gets its text.
        let changed = snap.itemIdentifiers.filter { item in
            guard case .day(let iso) = item, let o = old[iso], let n = byIso[iso] else { return false }
            return o.pageId != n.pageId
        }
        // ...and a day whose next item changed (a gap came or went) gets its rule right.
        let items = snap.itemIdentifiers
        func beforeGaps(_ s: JournalStream) -> Set<Item> {
            Set(s.items.indices.filter { s.isFollowedByGap($0) }.map { s.items[$0] })
        }
        let rules = beforeGaps(shown).symmetricDifference(beforeGaps(stream)).filter { items.contains($0) && !changed.contains($0) }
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

    /// The day the stream is scrolling to, and whether the caret goes into it on arrival.
    private var arriving: (iso: String, focus: Bool)?

    /// Scrolls a day to the top (and, to write, puts the caret at its end once it's there).
    private func reveal(_ iso: String, focus: Bool) {
        guard let ip = indexPath(of: iso) else { return }
        collectionView.layoutIfNeeded()
        let top = -collectionView.adjustedContentInset.top
        let bottom = max(top, collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height)
        let y = collectionView.layoutAttributesForItem(at: ip).map { min(max($0.frame.minY + top, top), bottom) }
        guard let y, abs(y - collectionView.contentOffset.y) > 1 else { return arrived(iso, focus: focus) }
        arriving = (iso, focus)
        collectionView.scrollToItem(at: ip, at: .top, animated: true)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard let (iso, focus) = arriving else { return }
        arriving = nil
        // Self-sizing days on the way may have moved it: settle exactly on it.
        if let ip = indexPath(of: iso) { collectionView.scrollToItem(at: ip, at: .top, animated: false) }
        arrived(iso, focus: focus)
    }

    private func arrived(_ iso: String, focus: Bool) {
        guard focus, let ip = indexPath(of: iso) else { return }
        collectionView.layoutIfNeeded()
        (collectionView.cellForItem(at: ip) as? JournalDayCell)?.focusAtEnd()
    }

    /// A day picked from a gap, the date picker or a date link: it shows in
    /// place and slides into view. `writing` (a gap's day: a new place to
    /// write) puts the caret in it; Go to Date and links only show it. A day
    /// with no note yet shows unsaved; typing in it makes it (`Store.dailyDraft`).
    func goTo(_ iso: String, writing: Bool = false) {
        opened.insert(iso)
        reloadItems(changedFrom: byIso)
        reveal(iso, focus: writing)
    }

    // MARK: - Selection

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt ip: IndexPath) -> Bool { false }

    // MARK: - Navigation

    /// Go ▸ Go to Date… on the Mac (⇧⌘D).
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: "Go to Date…", action: #selector(goToDate), input: "d", modifierFlags: [.command, .shift])]
    }

    @objc private func goToDate() { showDatePicker(from: nil, to: nil) }

    func openPage(_ id: String) {
        guard let page = App.store.pageOrUnsavedDay(id) else { return }
        saveAll()
        // A day: back to its pager if it's on the stack (`showDay`).
        if let iso = page.dailyDate { return navigationController?.showDay(iso) ?? () }
        navigationController?.pushViewController(PageRouter.controller(for: id), animated: true)
    }

    /// A date link in a day: that day, in the stream.
    func openDay(_ iso: String) { goTo(iso) }

    /// Go to Date: a stock inline date picker (bounded to a gap's days from its marker).
    private func showDatePicker(from: String?, to: String?) {
        let sheet = DateSheet(goTo: to ?? DailyNotes.today(),
                              minimum: from.flatMap { DailyNotes.date(fromISO: $0) },
                              maximum: to.flatMap { DailyNotes.date(fromISO: $0) }) { [weak self] iso in
            // A gap's own picker makes a place to write; Go to Date only goes there.
            self?.goTo(iso, writing: from != nil)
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

    // MARK: - Formatting bar and text view callbacks (as in the editor)

    /// A day's text became the one being edited: the bar (made now if needed) follows it.
    private func activate(_ tv: BitTextView) {
        active = tv
        if !barHost.isMade {
            barHost.pinAboveKeyboard(in: view, scrollView: collectionView)
            NotificationCenter.default.addObserver(forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.revealCaret(animated: true) }
            }
        }
        barHost.textView = tv
    }

    func wire(_ tv: BitTextView) {
        tv.completionDelegate = barHost
        PageHost.wire(tv, in: self, openPage: { [weak self] id in self?.openPage(id) },
                      openDate: { [weak self] iso in self?.openDay(iso) })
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
    let textView: BitTextView = {
        // A day's title is a header in the stream, not a page title (your note: too big).
        var theme = EditorTheme.iPhone
        theme.titleScale = 22.0 / 17
        return BitTextView(theme: theme)
    }()
    private(set) var session: PageSession?
    private(set) var iso: String?
    weak var owner: JournalViewController? {
        didSet { if owner !== oldValue, let owner { owner.wire(textView) } }
    }
    private let titleButton = UIButton(type: .custom)
    private let chevron = UIImageView(image: UIImage(systemName: "chevron.forward",
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)))
    private let rule = UIView()
    /// Today, while it has no text (D-31): a prompt on its first line, over the
    /// text (touches go through to it), gone with the first character or the
    /// first composing keystroke. Other blank days show nothing.
    private let prompt = UILabel()
    private var fontKey: String?
    var showsRule = true { didSet { rule.isHidden = !showsRule } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        textView.automaticFullLayout = false
        textView.ownsUndo = true
        textView.isScrollEnabled = false
        // Find in the day being written (⌘F on a hardware keyboard), as the Mac's find bar does in the journal.
        textView.isFindInteractionEnabled = true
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
        prompt.text = "Write about today"
        prompt.textColor = .tertiaryLabel
        prompt.isUserInteractionEnabled = false
        prompt.isHidden = true
        prompt.isAccessibilityElement = false
        prompt.font = BitFonts.font(textView.theme.font, size: BitLook.bodySize)
        textView.addSubview(prompt)
        textView.callbacks.textChanged = { [weak self] in
            guard let self else { return }
            self.session?.textChanged()
            self.updatePrompt()
            self.setNeedsLayout()
            self.owner?.dayTextChanged(self)
        }
        backgroundConfiguration = .clear()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ day: JournalDay) {
        iso = day.iso
        defer { updatePrompt() }
        // A day with no note yet is unsaved until it's typed in (it keeps its session when made).
        let id = day.pageId ?? App.store.dailyDraft(day.iso).id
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
        textView.setPage(font: page?.font.flatMap(PageFont.init(rawValue:)) ?? PageDefaults.font)
        prompt.font = BitFonts.font(textView.theme.font, size: BitLook.bodySize)
    }

    /// Whether today shows its prompt: nothing after the title line, and nothing being composed.
    private var showsPrompt: Bool {
        guard iso == DailyNotes.today(), textView.markedTextRange == nil else { return false }
        let text = textView.text as NSString
        let nl = text.range(of: "\n").location
        guard nl != NSNotFound else { return true }
        return text.substring(from: nl + 1).allSatisfy(\.isWhitespace)
    }

    private func updatePrompt() {
        let show = showsPrompt
        if prompt.isHidden == show { prompt.isHidden = !show; if show { setNeedsLayout() } }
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
        prompt.isHidden = true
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
        placePrompt(after: end)
    }

    /// The prompt at the first line after the title, where typing starts.
    private func placePrompt(after titleEnd: Int) {
        guard !prompt.isHidden else { return }
        let n = (textView.text as NSString).length
        guard titleEnd < n, let p = textView.positionAt(titleEnd + 1) else { prompt.frame = .zero; return }
        let caret = textView.caretRect(for: p)
        guard !caret.isNull, !caret.isInfinite else { return }
        let inset = textView.textContainerInset
        prompt.frame = CGRect(x: inset.left, y: caret.minY, width: textView.bounds.width - inset.left - inset.right, height: caret.height)
    }
}

private extension BitTextView {
    func positionAt(_ offset: Int) -> UITextPosition? {
        position(from: beginningOfDocument, offset: offset)
    }
}

/// Skipped days between two shown days: hairlines either side of a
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
            guard let self, self.skipped.count > JournalStream.menuLimit else { return }
            self.onPickDate?()
        }, for: .primaryActionTriggered)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(skipped: [String], pick: @escaping (String) -> Void, pickDate: @escaping () -> Void) {
        self.skipped = skipped
        onPick = pick
        onPickDate = pickDate
        label.text = DailyNotes.gapLabel(skipped)
        button.accessibilityLabel = skipped.count == 1 ? "Write on \(label.text ?? "")" : "\(skipped.count) days without notes"
        if skipped.count <= JournalStream.menuLimit {
            button.showsMenuAsPrimaryAction = true
            button.menu = UIMenu(title: skipped.count == 1 ? "" : "Write on", children: skipped.map { iso in
                UIAction(title: DailyNotes.title(for: iso), image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.onPick?(iso) }
            })
        } else {
            button.showsMenuAsPrimaryAction = false
            button.menu = nil
        }
        setNeedsLayout()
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
