import AppKit
import BitKit

/// The window's right side: a page (the editor), the journal stream, Tasks
/// or a saved search's results (a page of kind `search`).
/// One child shows at a time; the others keep their state but stop observing.
final class ContentController: NSViewController {
    let editor: EditorViewController
    let journal = JournalViewController()
    let tasks = TasksViewController()
    let search = SearchResultsViewController()
    /// What shows (nil until the first page opens: the empty editor).
    private(set) var place: Place?

    init(editor: EditorViewController) {
        self.editor = editor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView()
        root.wantsLayer = true
        for child in [editor, journal, tasks, search] as [NSViewController] {
            addChild(child)
            child.view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(child.view)
            NSLayoutConstraint.activate([
                child.view.topAnchor.constraint(equalTo: root.topAnchor),
                child.view.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                child.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                child.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ])
        }
        view = root
        apply()
    }

    /// Saves the page and the journal's open days (the window lost focus).
    func saveNow() {
        editor.saveNow()
        journal.saveNow()
    }

    func show(_ place: Place) {
        _ = view
        guard place != self.place else { return }
        let before = self.place
        self.place = place
        if child(before) !== child(place) {
            switch child(before) {
            case journal: journal.saveNow(); journal.stop()
            case tasks: tasks.stop()
            case search: search.stop()
            default: editor.close()
            }
            apply()
        }
        if case .page(let id) = place {
            if child(place) === search { search.show(searchId: id) } else { editor.show(pageId: id) }
        }
    }

    // MARK: - Swipe and slide

    /// A two-finger swipe over the content: -1 toward older (the fingers move right,
    /// like Back in Safari), 1 toward newer. Asked first whether that way leads anywhere.
    var onSwipe: ((Int) -> Void)?
    var canSwipe: ((Int) -> Bool)?

    /// Horizontal scrolls the page itself can't use (a wide table scrolls its own way) come
    /// here, as Safari's Back swipe does; vertical scrolling is untouched.
    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool { axis == .horizontal }

    override func scrollWheel(with event: NSEvent) {
        guard event.phase == .began, NSEvent.isSwipeTrackingFromScrollEventsEnabled,
              abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY), let canSwipe else {
            return super.scrollWheel(with: event)
        }
        // Positive amounts are a swipe to the right: the older side.
        let older = canSwipe(-1), newer = canSwipe(1)
        guard older || newer else { return super.scrollWheel(with: event) }
        var way: CGFloat = 0
        var done = false
        event.trackSwipeEvent(options: [.lockDirection, .clampGestureAmount],
                              dampenAmountThresholdMin: newer ? -1 : 0, max: older ? 1 : 0) { [weak self] amount, phase, _, _ in
            if amount != 0 { way = amount }
            // Lifted past the threshold (a short swipe back is `.cancelled`). The handler
            // goes on reporting until its animation settles: act once.
            guard phase == .ended, !done, way != 0 else { return }
            done = true
            self?.onSwipe?(way > 0 ? -1 : 1)
        }
    }

    /// The new content eases in from the side it comes from (-1: from the left, an
    /// older day or Back), a short slide and fade.
    func slideIn(from direction: Int) {
        guard let layer = view.layer, direction != 0 else { return }
        let move = CABasicAnimation(keyPath: "transform.translation.x")
        move.fromValue = CGFloat(direction) * 24
        move.toValue = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.3
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [move, fade]
        group.duration = 0.2
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "bit.slide")
    }

    /// The window is closing: everything saves and stops observing.
    func close() {
        journal.saveNow()
        journal.stop()
        tasks.stop()
        search.stop()
        editor.close()
    }

    private func child(_ place: Place?) -> NSViewController {
        switch place {
        case .journal?: journal
        case .tasks?: tasks
        case .page(let id)?: App.store.summary(id)?.kind == .search ? search : editor
        case nil: editor
        }
    }

    private func apply() {
        let shown = child(place)
        editor.view.isHidden = shown !== editor
        journal.view.isHidden = shown !== journal
        tasks.view.isHidden = shown !== tasks
        search.view.isHidden = shown !== search
        switch place {
        case .journal?: journal.start()
        case .tasks?: tasks.start()
        case .page?, nil: break
        }
    }
}
