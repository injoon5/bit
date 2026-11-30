import UIKit
import BitKit
import BitTextKit

/// Picks pages for a page-link property or filter (M6-5): a stock search
/// list with the `[[` suggestions (recent pages first, fuzzy titles and
/// aliases). With `multiple`, the chosen pages are listed on top (swipe or
/// the minus to remove one) and Done saves; otherwise a tap picks and closes.
final class PageLinkSheet: UITableViewController, UISearchResultsUpdating {
    private var chosen: [PageRef]
    private let multiple: Bool
    private let excluding: String?
    private let done: ([PageRef]) -> Void
    private var results: [(id: String, title: String, subtitle: String, symbol: String, tint: UIColor?)] = []
    private let search = UISearchController(searchResultsController: nil)
    private var changed = false

    init(title: String, chosen: [PageRef], multiple: Bool, excluding: String? = nil, done: @escaping ([PageRef]) -> Void) {
        self.chosen = chosen
        self.multiple = multiple
        self.excluding = excluding
        self.done = done
        super.init(style: .insetGrouped)
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// In a navigation controller, as a sheet (medium and large).
    static func present(from host: UIViewController, title: String, chosen: [PageRef], multiple: Bool, excluding: String? = nil,
                        done: @escaping ([PageRef]) -> Void) {
        let nav = UINavigationController(rootViewController: PageLinkSheet(title: title, chosen: chosen, multiple: multiple, excluding: excluding, done: done))
        nav.sheetPresentationController?.detents = [.medium(), .large()]
        nav.sheetPresentationController?.prefersGrabberVisible = true
        host.present(nav, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        if multiple {
            navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.finish() })
            navigationItem.rightBarButtonItem?.style = .prominent
        }
        search.searchResultsUpdater = self
        search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        // The sheet's Cancel closes it; the field needs no second one.
        search.automaticallyShowsCancelButton = false
        search.searchBar.placeholder = "Search Pages"
        search.searchBar.autocapitalizationType = .none
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.keyboardDismissMode = .onDrag
        update("")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        search.isActive = true
        DispatchQueue.main.async { self.search.searchBar.becomeFirstResponder() }
    }

    func updateSearchResults(for searchController: UISearchController) {
        update(searchController.searchBar.text ?? "")
    }

    private func update(_ query: String) {
        // Pages only: a `#` here is part of a title, not a heading (M8-9; M7-13 made it one, and C# found nothing).
        results = Completion.items(for: .link(range: 0..<0, query: query), excluding: excluding, listsCreate: false, headings: false).compactMap { item in
            guard case .page(let id, _) = item.action else { return nil }
            // A link names the page by its own title (an alias found it).
            let title = App.store.summary(id)?.displayTitle ?? item.title
            return (id, title, item.subtitle, item.symbol, item.tint)
        }
        tableView.reloadData()
    }

    private func finish() {
        done(chosen)
        dismiss(animated: true)
    }

    // A changed list isn't dropped by a swipe down (Cancel or Done decide).
    private func markChanged() {
        changed = true
        navigationController?.isModalInPresentation = true
    }

    override func numberOfSections(in tableView: UITableView) -> Int { multiple ? 2 : 1 }

    private func isChosenSection(_ s: Int) -> Bool { multiple && s == 0 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        isChosenSection(section) ? chosen.count : results.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isChosenSection(section) { return chosen.isEmpty ? nil : "Linked" }
        return (search.searchBar.text ?? "").isEmpty ? "Recent" : "Pages"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: ip)
        var c = UIListContentConfiguration.subtitleCell()
        if isChosenSection(ip.section) {
            let ref = chosen[ip.row]
            let s = App.store.summary(ref.id)
            c.text = s?.displayTitle ?? ref.title
            c.image = UIImage(systemName: s?.symbol ?? "doc")
            c.imageProperties.tintColor = IconColor.platformColor(s?.iconColor) ?? .secondaryLabel
            cell.accessoryType = .none
        } else {
            let r = results[ip.row]
            c.text = r.title
            c.secondaryText = r.subtitle.isEmpty ? nil : r.subtitle
            c.secondaryTextProperties.color = .secondaryLabel
            c.image = UIImage(systemName: r.symbol)
            c.imageProperties.tintColor = r.tint ?? .secondaryLabel
            cell.accessoryType = chosen.contains { $0.id == r.id } ? .checkmark : .none
        }
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt ip: IndexPath) {
        tableView.deselectRow(at: ip, animated: true)
        guard !isChosenSection(ip.section) else { return }
        let r = results[ip.row]
        let ref = PageRef(id: r.id, title: r.title)
        guard multiple else {
            done([ref])
            dismiss(animated: true)
            return
        }
        if let i = chosen.firstIndex(where: { $0.id == r.id }) { chosen.remove(at: i) } else { chosen.append(ref) }
        markChanged()
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, canEditRowAt ip: IndexPath) -> Bool { isChosenSection(ip.section) }

    override func tableView(_ tableView: UITableView, commit style: UITableViewCell.EditingStyle, forRowAt ip: IndexPath) {
        guard style == .delete, isChosenSection(ip.section) else { return }
        chosen.remove(at: ip.row)
        markChanged()
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath) -> String? { "Remove" }
}
