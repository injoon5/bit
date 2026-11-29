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

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "c")
        observation = App.store.observeTrash { [weak self] items in
            self?.items = items
            self?.tableView.reloadData()
        }
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        items.isEmpty ? "The Trash is empty." : Trash.note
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
        let delete = UIContextualAction(style: .destructive, title: "Delete") { _, _, done in
            Task { try? await App.store.deleteForever(id) }
            done(true)
        }
        return UISwipeActionsConfiguration(actions: [delete])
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
