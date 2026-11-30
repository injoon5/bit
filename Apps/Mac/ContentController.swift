import AppKit
import BitKit

/// The window's right side: a page (the editor), the journal stream, Tasks
/// or a saved search's results (M6-8: a page of kind `search`).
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
