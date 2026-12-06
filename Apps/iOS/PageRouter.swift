import UIKit
import BitKit

/// Which screen a page opens in: collections and saved searches in their own.
enum PageRouter {
    static func controller(for id: String) -> UIViewController {
        switch App.store.summary(id)?.kind {
        case .collection: CollectionViewController(collectionId: id)
        case .search: SavedSearchViewController(searchId: id)
        default: EditorViewController(pageId: id)
        }
    }
}
