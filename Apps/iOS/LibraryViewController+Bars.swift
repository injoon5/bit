import UIKit
import SwiftUI
import BitKit

extension LibraryViewController {
    // MARK: - Bars

    func configureBars() {
        // Build the results list now, not in the middle of the search bar's animation.
        results.loadViewIfNeeded()
        let search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = results
        search.delegate = results
        search.searchBar.placeholder = "Search Pages"
        search.searchBar.scopeButtonTitles = nil
        navigationItem.searchController = search
        navigationItem.hidesSearchBarWhenScrolling = false
        // iOS 26+: the search field lives in the bottom toolbar and doubles as quick open.
        navigationItem.searchBarPlacementAllowsToolbarIntegration = true
        definesPresentationContext = true

        let compose = UIBarButtonItem(image: UIImage(systemName: "square.and.pencil"), primaryAction: UIAction { [weak self] _ in
            self?.newPage(parent: nil)
        })
        compose.accessibilityLabel = "New Page"
        // Touch and hold: New Collection.
        compose.menu = UIMenu(children: [
            UIAction(title: "New Page", image: UIImage(systemName: "doc.badge.plus")) { [weak self] _ in self?.newPage(parent: nil) },
            UIAction(title: "New Collection", image: UIImage(systemName: "square.grid.2x2")) { [weak self] _ in
                Task { @MainActor in
                    guard let page = try? await App.store.createCollection(title: "") else { return }
                    // The collection's screen is the page: its title is typed there.
                    let vc = CollectionViewController(collectionId: page.id)
                    vc.startEditingTitle = true
                    self?.navigationController?.pushViewController(vc, animated: true)
                }
            },
        ])
        // Journal and Tasks are rows under Today; the month grid is in the stream.
        toolbarItems = [.flexibleSpace(), navigationItem.searchBarPlacementBarButtonItem, .flexibleSpace(), compose]

        navigationItem.rightBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: moreMenu())
    }

    /// Settings ▸ Journal, Sync and Devices (a SwiftUI form in a sheet).
    func showSettings() {
        let host = UIHostingController(rootView: NavigationStack {
            // Edit Daily Template: close Settings, open the template.
            SettingsView { [weak self] in
                self?.dismiss(animated: true)
                Task { @MainActor in
                    if let t = try? await App.store.dailyTemplate() { self?.open(t.id, animated: true) }
                }
            }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { [weak self] in self?.dismiss(animated: true) } } }
        })
        host.makeSheetOpaque(.systemGroupedBackground)
        // A short form: half height first (the Library stays in view), the grabber pulls it up.
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    /// ⋯: places first (Daily Template, Trash), then files in and out, then
    /// how the app opens and Settings, as three inline sections (HIG menus).
    func moreMenu() -> UIMenu {
        let places = UIMenu(options: .displayInline, children: [
            UIAction(title: "Daily Template", image: UIImage(systemName: "doc.badge.gearshape")) { [weak self] _ in
                Task { @MainActor in
                    if let t = try? await App.store.dailyTemplate() { self?.open(t.id, animated: true) }
                }
            },
            UIAction(title: "Trash", image: UIImage(systemName: "trash")) { [weak self] _ in
                self?.navigationController?.pushViewController(TrashViewController(), animated: true)
            },
        ])
        let files = UIMenu(options: .displayInline, children: [
            UIAction(title: "Import Markdown…", image: UIImage(systemName: "square.and.arrow.down")) { [weak self] _ in
                self?.importMarkdown()
            },
            UIAction(title: "Export All as Markdown", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let self else { return }
                ShareExport.markdown(rootId: nil, name: Export.allName, from: self, sourceItem: navigationItem.rightBarButtonItem)
            },
        ])
        let app = UIMenu(options: .displayInline, children: [
            UIDeferredMenuElement.uncached { completion in
                completion([
                    UIMenu(title: "Open to", image: UIImage(systemName: "house"), children: [
                        UIAction(title: "Library", state: Settings.openToToday ? .off : .on) { _ in Settings.openToToday = false },
                        UIAction(title: "Today", state: Settings.openToToday ? .on : .off) { _ in Settings.openToToday = true },
                    ]),
                ])
            },
            UIAction(title: "Settings", image: UIImage(systemName: "gear")) { [weak self] _ in
                self?.showSettings()
            },
        ])
        return UIMenu(children: [places, files, app])
    }

    /// Back to the Library with its search showing `text` (a tapped `#tag`).
    func search(_ text: String) {
        guard let search = navigationItem.searchController else { return }
        let show = {
            search.isActive = true
            search.searchBar.text = text
        }
        navigationController?.popToRootViewController(animated: true)
        // After the pop: the search field lives in the Library's toolbar.
        if let pop = navigationController?.transitionCoordinator {
            pop.animate(alongsideTransition: nil) { _ in show() }
        } else {
            show()
        }
    }

    /// ⋯ ▸ Import Markdown…: several `.md` files from Files become
    /// top-level pages; one file opens.
    func importMarkdown() {
        MarkdownImportPicker.pick(from: self) { [weak self] pages in
            if pages.count == 1 { self?.open(pages[0].id, animated: true) }
        }
    }
}
