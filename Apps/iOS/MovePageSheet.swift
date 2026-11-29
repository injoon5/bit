import UIKit
import BitKit
import BitTextKit

/// Move… (design 11): the page tree as a list; pick the new parent.
final class MovePageSheet: UITableViewController {
    private let pageId: String
    private var rows: [(summary: PageSummary?, depth: Int)] = []

    init(pageId: String) {
        self.pageId = pageId
        super.init(style: .insetGrouped)
        title = "Move"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        let tree = PageTree(App.store.summaries())
        rows = [(nil, 0)]
        func add(_ nodes: [PageTree.Node], depth: Int) {
            for n in nodes where n.id != pageId {   // a page can't move into itself or its children
                rows.append((n.summary, depth))
                add(n.children, depth: depth + 1)
            }
        }
        add(tree.roots, depth: 0)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let n = PageTree(App.store.summaries()).childCount(of: pageId)
        return n == 0 ? nil : "Its \(n == 1 ? "subpage moves" : "\(n) subpages move") with it."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "c", for: indexPath)
        var content = UIListContentConfiguration.cell()
        let row = rows[indexPath.row]
        content.text = row.summary?.displayTitle ?? "Top Level"
        content.image = UIImage(systemName: row.summary?.symbol ?? "square.stack")
        content.imageProperties.tintColor = row.summary?.tint
        content.directionalLayoutMargins.leading += CGFloat(row.depth) * 20
        cell.contentConfiguration = content
        let current = App.store.summary(pageId)?.parentId
        cell.accessoryType = row.summary?.id == current ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let parent = rows[indexPath.row].summary?.id
        // Undoable from the screen underneath (the window's undo manager).
        let undo = presentingViewController?.undoManager
        let move = PageUndo.move(pageId, toParent: parent, index: Int.max, undoManager: undo)
        Task { @MainActor in
            _ = await move.value
            dismiss(animated: true)
        }
    }
}
