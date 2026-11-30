import UIKit
import BitKit

/// Which screen a page opens in: collections (M4) and saved searches (M6-8) in their own.
enum PageRouter {
    static func controller(for id: String) -> UIViewController {
        switch App.store.summary(id)?.kind {
        case .collection: CollectionViewController(collectionId: id)
        case .search: SavedSearchViewController(searchId: id)
        default: EditorViewController(pageId: id)
        }
    }
}
