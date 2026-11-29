import AppKit
import BitKit

/// The window's right side: a page (the editor), the journal stream or Tasks.
/// One child shows at a time; the others keep their state but stop observing.
final class ContentController: NSViewController {
    enum Mode: Equatable { case page, journal, tasks }

    let editor: EditorViewController
    let journal = JournalViewController()
    let tasks = TasksViewController()
    private(set) var mode: Mode = .page

    init(editor: EditorViewController) {
        self.editor = editor
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let root = NSView()
        for child in [editor, journal, tasks] as [NSViewController] {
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

    /// Saves the page and the journal's open days (the window lost focus, the app is quitting).
    func saveNow() {
        editor.saveNow()
        journal.saveNow()
    }

    func show(_ mode: Mode) {
        _ = view
        guard mode != self.mode else { return }
        switch self.mode {
        case .page: editor.saveNow()
        case .journal: journal.saveNow(); journal.stop()
        case .tasks: tasks.stop()
        }
        self.mode = mode
        apply()
    }

    private func apply() {
        editor.view.isHidden = mode != .page
        journal.view.isHidden = mode != .journal
        tasks.view.isHidden = mode != .tasks
        switch mode {
        case .page: break
        case .journal: journal.start()
        case .tasks: tasks.start()
        }
    }
}
