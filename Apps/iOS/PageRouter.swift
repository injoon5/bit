import UIKit
import BitKit

/// Which screen a page opens in: collections and saved searches in their own.
enum PageRouter {
    static func controller(for id: String) -> UIViewController {
        let summary = App.store.summary(id) ?? App.store.unsavedDay(id).map(PageSummary.init)
        switch summary?.kind {
        case .collection: return CollectionViewController(collectionId: id)
        case .search: return SavedSearchViewController(searchId: id)
        case .daily:
            // Days page sideways, a day at a time.
            if let iso = summary?.dailyDate { return DayPagerViewController(iso: iso) }
            return EditorViewController(pageId: id)
        default: return EditorViewController(pageId: id)
        }
    }
}
