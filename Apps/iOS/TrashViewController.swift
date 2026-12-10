import UIKit
import BitKit
import BitTextKit

final class TrashViewController: UITableViewController {
    private var items: [TrashedPage] = []
    private var observation: StoreObservation?

    init() {
        super.init(style: .insetGrouped)
        title = "Trash"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // No toolbar (the Library's showed here empty).
        showToolbar(false, animated: animated)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
        observation = App.store.observeTrash { [weak self] items in
            self?.items = items
            self?.tableView.reloadData()
            self?.setNeedsUpdateContentUnavailableConfiguration()
        }
    }

    /// An empty Trash says so in the middle of the screen (the stock empty state).
    override func updateContentUnavailableConfiguration(using state: UIContentUnavailableConfigurationState) {
        guard items.isEmpty else { return contentUnavailableConfiguration = nil }
        var empty = UIContentUnavailableConfiguration.empty()
        empty.image = UIImage(named: "bit.trash")
        empty.text = "Trash Is Empty"
        empty.secondaryText = "Pages you move to the Trash stay here for \(Trash.retentionDays) days."
        contentUnavailableConfiguration = empty
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        items.isEmpty ? nil : Trash.note
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "c", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = items[indexPath.row].summary.displayTitle
        content.secondaryText = items[indexPath.row].trashedAt.formatted(.relative(presentation: .named))
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: items[indexPath.row].summary.symbol)
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = items[indexPath.row].id
        let delete = UIContextualAction(style: .destructive, title: "Delete") { [weak self] _, view, done in
            self?.confirmDelete(id, from: view) { done($0) }
        }
        return UISwipeActionsConfiguration(actions: [delete])
    }

    /// Touch and hold a row: Restore, Delete Now (the swipes' actions, HIG: never only a gesture).
    override func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                            point: CGPoint) -> UIContextMenuConfiguration? {
        let id = items[indexPath.row].id
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            UIMenu(children: [
                UIAction(title: "Restore", image: UIImage(systemName: "arrow.uturn.backward")) { _ in
                    Task { try? await App.store.restore(id) }
                },
                UIMenu(options: .displayInline, children: [
                    UIAction(title: "Delete Now", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                        self?.confirmDelete(id, from: tableView.cellForRow(at: indexPath)) { _ in }
                    },
                ]),
            ])
        })
    }

    /// Deleting from the Trash can't be undone: ask first (HIG alerts are for exactly this).
    private func confirmDelete(_ id: String, from source: UIView?, done: @escaping (Bool) -> Void) {
        let title = items.first { $0.id == id }?.summary.displayTitle ?? PageText.untitled
        let alert = UIAlertController(title: "Delete “\(title)” Now?", message: "You can’t undo this.", preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
            Task { try? await App.store.deleteForever(id) }
            done(true)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done(false) })
        alert.popoverPresentationController?.sourceView = source
        present(alert, animated: true)
    }

    override func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let id = items[indexPath.row].id
        let restore = UIContextualAction(style: .normal, title: "Restore") { _, _, done in
            Task { try? await App.store.restore(id) }
            done(true)
        }
        restore.backgroundColor = .systemBlue
        return UISwipeActionsConfiguration(actions: [restore])
    }
}
