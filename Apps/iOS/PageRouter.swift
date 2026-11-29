import UIKit
import BitKit

/// Which screen a page opens in: collections in their own (iPhone, M4).
enum PageRouter {
    static func controller(for id: String) -> UIViewController {
        App.store.summary(id)?.kind == .collection ? CollectionViewController(collectionId: id) : EditorViewController(pageId: id)
    }
}
