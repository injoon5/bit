import UIKit
import BitKit

/// Daily notes a day at a time, paged sideways like Calendar's day view: a
/// swipe follows the finger to the previous or next day, and ‹ › and Today
/// slide the same way. Up to three editors live side by side (the day before,
/// the day, the day after); the neighbours are made when the run loop is idle
/// after a page settles, and one step on, the far one goes. Every day opens
/// unsaved (`Store.dailyDraft`): stepping through days writes nothing; a
/// day's first edit makes it.
///
/// The pager owns the bars: the date as the title (the weekday under it),
/// Go to Date in the title's menu, ⋯ and Aa for the day on screen, and the
/// toolbar's Today and ‹ ›. Taps add up: each step goes on from where the
/// last one is headed, so quick taps never drop a day.
final class DayPagerViewController: UIViewController, UIScrollViewDelegate {

    private struct Slot {
        let iso: String
        let editor: EditorViewController
    }

    /// The day on screen (once a slide settles).
    private(set) var iso: String
    /// Before, on screen, after.
    private var slots: [Slot?] = [nil, nil, nil]
    /// The day on screen's editor.
    var current: EditorViewController { slots[1]!.editor }
    private let scroller = DayScroller()
    /// Where ‹ ›, Today or Go to Date are headed while a slide is on its way.
    private var target: String?
    /// A line to show once the day it's in settles (Handoff).
    private var pendingLine: Int?
    private var sliding = false
    private var neighboursScheduled = false

    private lazy var todayItem: UIBarButtonItem = {
        let item = UIBarButtonItem(title: Place.todayTitle, primaryAction: UIAction { [weak self] _ in self?.go(to: DailyNotes.today()) })
        // Its own glass, apart from the arrows (a text item would get one anyway).
        item.sharesBackground = false
        item.identifier = BarItemID.today
        return item
    }()

    private lazy var previousItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), primaryAction: UIAction { [weak self] _ in self?.step(-1) })
        item.accessibilityLabel = "Previous Day"
        item.identifier = BarItemID.previousDay
        return item
    }()

    private lazy var nextItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "chevron.right"), primaryAction: UIAction { [weak self] _ in self?.step(1) })
        item.accessibilityLabel = "Next Day"
        item.identifier = BarItemID.nextDay
        return item
    }()

    init(iso: String) {
        self.iso = iso
        super.init(nibName: nil, bundle: nil)
        slots[1] = Slot(iso: iso, editor: Self.editor(for: iso))
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
        navigationItem.navigationBarMinimization = .never
        navigationItem.rightBarButtonItems = EditorViewController.pageItems { [weak self] in self?.current }
        // A tap on the date: Go to Date.
        navigationItem.titleMenuProvider = { [weak self] suggested in
            UIMenu(children: suggested + [UIAction(title: "Go to Date…", image: UIImage(systemName: "calendar")) { _ in
                self?.showDatePicker()
            }])
        }
        // The arrows share one glass at the trailing edge (the owner's note: both on the
        // right); Today, on any other day, is its own pill before them. They don't move
        // when Today shows or hides.
        toolbarItems = [.flexibleSpace(), todayItem, previousItem, nextItem]
        updateBars()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func editor(for iso: String) -> EditorViewController {
        let editor = EditorViewController(pageId: App.store.dailyDraft(iso).id)
        // Made before it's seen: it becomes recent once it's paged to.
        editor.touchesRecent = false
        editor.bottomEdgeOnlyWithBar = true
        return editor
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scroller.frame = view.bounds
        scroller.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroller.isPagingEnabled = true
        scroller.showsHorizontalScrollIndicator = false
        scroller.showsVerticalScrollIndicator = false
        scroller.alwaysBounceVertical = false
        scroller.isDirectionalLockEnabled = true
        // The day's text scrolls to the top on a status bar tap, and the bars follow it, not this.
        scroller.scrollsToTop = false
        scroller.contentInsetAdjustmentBehavior = .never
        // The bars blur the pager (the days in it) at the top; no blur over the
        // ‹ Today › toolbar at the bottom (the keyboard's bar blurs the day's own text).
        scroller.bottomEdgeEffect.isHidden = true
        scroller.delegate = self
        view.addSubview(scroller)
        embed(current, at: 1)
        current.becomeRecent()
        setContentScrollView(current.textView, for: [.top, .bottom])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        scroller.navigation = navigationController
        showToolbar(true, animated: animated)
        // Past midnight, Today shows on what was today.
        updateBars()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scheduleNeighbours()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        guard size.width > 0 else { return }
        scroller.contentSize = CGSize(width: size.width * 3, height: size.height)
        for (i, slot) in slots.enumerated() {
            let frame = frame(at: i)
            if let view = slot?.editor.view, view.frame != frame { view.frame = frame }
        }
        if !scroller.isTracking, !scroller.isDecelerating, !sliding, scroller.contentOffset.x != size.width {
            scroller.contentOffset = CGPoint(x: size.width, y: 0)
        }
    }

    private func frame(at i: Int) -> CGRect {
        CGRect(x: CGFloat(i) * view.bounds.width, y: 0, width: view.bounds.width, height: view.bounds.height)
    }

    // MARK: - Days

    /// ‹ › and ⌘⌥[ ]: on from where the last step is headed.
    func step(_ days: Int) {
        go(to: DailyNotes.adding(days: days, to: target ?? iso))
    }

    /// Slides to `day` (Today, Go to Date, a date link, ⌘T), in its direction.
    func go(to day: String, line: Int? = nil) {
        pendingLine = line
        if day == (target ?? iso) {
            if day == iso { revealPendingLine() }
            return
        }
        target = day
        guard isViewLoaded, view.window != nil, view.bounds.width > 0 else { return jump(to: day) }
        slide()
    }

    /// Off screen: the day is put in place, no slide.
    private func jump(to day: String) {
        target = nil
        for i in [0, 2] { if let slot = slots[i] { remove(slot.editor) }; slots[i] = nil }
        remove(current)
        let editor = Self.editor(for: day)
        slots[1] = Slot(iso: day, editor: editor)
        iso = day
        if isViewLoaded { embed(editor, at: 1) }
        settled(editing: false)
    }

    /// One slide toward `target`; its end (`settle`) starts the next while the target is further.
    private func slide() {
        guard let day = target, day != iso, !sliding, !scroller.isTracking, !scroller.isDecelerating else { return }
        let side = day > iso ? 2 : 0
        if slots[side]?.iso != day {
            if let slot = slots[side] { remove(slot.editor) }
            let editor = Self.editor(for: day)
            slots[side] = Slot(iso: day, editor: editor)
            embed(editor, at: side)
        }
        sliding = true
        scroller.setContentOffset(CGPoint(x: CGFloat(side) * view.bounds.width, y: 0), animated: true)
    }

    /// A slide or a swipe came to rest: the day it rests on becomes the middle one.
    private func settle() {
        sliding = false
        let width = view.bounds.width
        guard width > 0 else { return }
        // (Clamped: the width can change under a slide.)
        let page = min(max(Int((scroller.contentOffset.x / width).rounded()), 0), 2)
        if page != 1, let landed = slots[page] {
            let editing = current.textView.isFirstResponder
            if page == 2 {
                if let gone = slots[0] { remove(gone.editor) }
                slots = [slots[1], slots[2], nil]
            } else {
                if let gone = slots[2] { remove(gone.editor) }
                slots = [nil, slots[0], slots[1]]
            }
            iso = landed.iso
            // A neighbour left from a longer jump (Go to Date, Today, quick taps) isn't the
            // day either side: it goes, and the right one is made in its place.
            for (i, days) in [(0, -1), (2, 1)] {
                guard let slot = slots[i], slot.iso != DailyNotes.adding(days: days, to: iso) else { continue }
                remove(slot.editor)
                slots[i] = nil
            }
            for (i, slot) in slots.enumerated() { slot?.editor.view.frame = frame(at: i) }
            scroller.contentOffset = CGPoint(x: width, y: 0)
            settled(editing: editing)
        }
        if target == iso { target = nil }
        if target != nil { slide() }
    }

    /// A new day on screen: its title, Today, the bars following its text, and, if you
    /// were writing, the caret at its end.
    private func settled(editing: Bool) {
        updateBars(crossfade: true)
        setContentScrollView(current.textView, for: [.top, .bottom])
        current.becomeRecent()
        NotificationCenter.default.post(name: PlaceActivity.placeMoved, object: self)
        if editing { current.textView.caretToEnd(ofLine: .max) }
        revealPendingLine()
        scheduleNeighbours()
    }

    private func revealPendingLine() {
        guard let line = pendingLine else { return }
        pendingLine = nil
        current.textView.revealLine(line)
    }

    /// The days either side, made when the run loop is idle (never mid-scroll).
    private func scheduleNeighbours() {
        guard !neighboursScheduled else { return }
        neighboursScheduled = true
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.neighboursScheduled = false
                guard self.view.window != nil, !self.sliding, !self.scroller.isTracking, !self.scroller.isDecelerating else { return }
                // One a turn: the second waits for the next idle moment.
                if self.makeNeighbour() { self.scheduleNeighbours() }
            }
        }
    }

    /// Makes one missing neighbour (the next day first); false when both are there.
    @discardableResult
    private func makeNeighbour() -> Bool {
        for (i, days) in [(2, 1), (0, -1)] where slots[i] == nil {
            let day = DailyNotes.adding(days: days, to: iso)
            let editor = Self.editor(for: day)
            slots[i] = Slot(iso: day, editor: editor)
            embed(editor, at: i)
            editor.view.layoutIfNeeded()
            return true
        }
        return false
    }

    private func embed(_ editor: EditorViewController, at i: Int) {
        addChild(editor)
        editor.view.frame = frame(at: i)
        scroller.addSubview(editor.view)
        editor.didMove(toParent: self)
    }

    private func remove(_ editor: EditorViewController) {
        editor.willMove(toParent: nil)
        editor.viewIfLoaded?.removeFromSuperview()
        editor.removeFromParent()
    }

    // MARK: - Scrolling

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // A swipe catches a slide: the day it rests on is where you are.
        sliding = false
        target = nil
        while makeNeighbour() {}
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settle() }

    // MARK: - Bars

    private func updateBars(crossfade: Bool = false) {
        todayItem.isHidden = iso == DailyNotes.today()
        let (title, subtitle) = Self.titles(iso)
        guard navigationItem.title != title || navigationItem.subtitle != subtitle else { return }
        if crossfade, let bar = navigationController?.navigationBar {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            bar.layer.add(fade, forKey: "dayTitle")
        }
        navigationItem.title = title
        navigationItem.subtitle = subtitle
        navigationItem.backButtonTitle = title
    }

    /// "December 10" over "Wednesday" in the system language; another year's
    /// day says its year with the weekday ("2025, Wednesday").
    static func titles(_ iso: String) -> (String, String) {
        guard let date = DailyNotes.date(fromISO: iso) else { return (iso, "") }
        let style = Date.FormatStyle(locale: .current, calendar: .current)
        let title = date.formatted(style.month(.wide).day())
        let thisYear = iso.prefix(4) == DailyNotes.today().prefix(4)
        return (title, date.formatted(thisYear ? style.weekday(.wide) : style.weekday(.wide).year()))
    }

    private func showDatePicker() {
        presentFitting(DateSheet(goTo: iso, minimum: nil, maximum: nil) { [weak self] day in self?.go(to: day) })
    }

    // MARK: - Keys and Handoff

    /// The Mac's keys: Go ▸ Previous Day, Next Day, Go to Date….
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(title: "Previous Day", action: #selector(previousDay), input: "[", modifierFlags: [.command, .alternate]),
         UIKeyCommand(title: "Next Day", action: #selector(nextDay), input: "]", modifierFlags: [.command, .alternate]),
         UIKeyCommand(title: "Go to Date…", action: #selector(goToDate), input: "d", modifierFlags: [.command, .shift])]
    }

    @objc private func previousDay() { step(-1) }
    @objc private func nextDay() { step(1) }
    @objc private func goToDate() { showDatePicker() }

    /// The place activity (`PlaceActivity`) is this screen's: the day on screen and its line.
    override func updateUserActivityState(_ activity: NSUserActivity) {
        super.updateUserActivityState(activity)
        let editor = current
        activity.addUserInfoEntries(from: editor.isViewLoaded ? ["page": editor.pageId, "line": editor.textView.currentLine] : ["page": editor.pageId])
        // The day by its date too: one with no page yet has an id the other side can't open.
        activity.addUserInfoEntries(from: ["day": iso])
    }
}

/// The pager's scroller. Back swipes and paging don't fight: a swipe from the
/// screen's edge goes back (the stock edge pop wins), a swipe anywhere else
/// pages (the full-width content back swipe waits for paging to fail, and
/// there is always another day to page to).
final class DayScroller: UIScrollView {
    weak var navigation: UINavigationController?

    @objc func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gesture === panGestureRecognizer && other === navigation?.interactivePopGestureRecognizer
    }

    @objc func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        gesture === panGestureRecognizer && other === navigation?.interactiveContentPopGestureRecognizer
    }
}

/// Bar items matched across pushes (iOS 26 `identifier`), so their glass carries over.
enum BarItemID {
    static let more = "bit.more"
    static let pageSettings = "bit.page.settings"
    static let today = "bit.day.today"
    static let previousDay = "bit.day.previous"
    static let nextDay = "bit.day.next"
}

extension UIBarMinimization {
    /// A bar that stays (writing surfaces: the caret scrolling the text never hides it).
    static var never: UIBarMinimization {
        var m = UIBarMinimization()
        m.minimizationBehavior = .never
        return m
    }
}

extension UIViewController {
    /// The toolbar shown or hidden, only when that changes.
    func showToolbar(_ show: Bool, animated: Bool) {
        guard let nav = navigationController, nav.isToolbarHidden == show else { return }
        nav.setToolbarHidden(!show, animated: animated)
    }

    /// The page editor this screen shows: itself, or a day pager's day.
    var pageEditor: EditorViewController? {
        (self as? EditorViewController) ?? (self as? DayPagerViewController)?.current
    }
}

extension UINavigationController {
    /// Opens a day without stacking it on itself: the day pager on top pages to
    /// it; a pager on that day further down is popped back to; else it's pushed.
    func showDay(_ iso: String, line: Int? = nil, animated: Bool = true) {
        if let pager = topViewController as? DayPagerViewController {
            pager.go(to: iso, line: line)
            return
        }
        if let pager = viewControllers.last(where: { ($0 as? DayPagerViewController)?.iso == iso }) as? DayPagerViewController {
            if let line { pager.current.startRevealLine = line }
            popToViewController(pager, animated: animated)
            return
        }
        let pager = DayPagerViewController(iso: iso)
        pager.current.startRevealLine = line
        pushViewController(pager, animated: animated)
    }
}
