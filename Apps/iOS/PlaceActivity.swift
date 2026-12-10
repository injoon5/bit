import UIKit
import BitKit

/// The screen on top as one `NSUserActivity` per scene: Handoff to the
/// Mac and the scene's state restoration share it, so there is one
/// activity, not two. Type `dev.ij5.bit.page`, ids only: `page` (a page, a
/// collection or a saved search) or `place` (`:journal`, `:tasks`, as the Mac
/// writes them), `day` (a daily note's date: it opens as that day even with no
/// page yet), and for a
/// page in the editor `line`, where you are in it (the caret's line while
/// writing, else the first line on screen). The Library itself is no place:
/// the activity resigns there.
@MainActor
final class PlaceActivity: NSObject, UINavigationControllerDelegate {
    static let type = "dev.ij5.bit.page"
    /// The top screen now shows another place without a push or pop (the day pager paged).
    static let placeMoved = Notification.Name("bit.placeMoved")

    private weak var scene: UIScene?
    private weak var nav: UINavigationController?
    private(set) var place: Place?
    private var activity: NSUserActivity?
    /// The top screen shares the activity, so UIKit asks it for the line
    /// (`updateUserActivityState`) whenever `needsSave` is set.
    private weak var holder: UIViewController?

    init(scene: UIScene, nav: UINavigationController) {
        self.scene = scene
        self.nav = nav
        super.init()
        nav.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(placeMoved), name: Self.placeMoved, object: nil)
    }

    @objc private func placeMoved(_ note: Notification) {
        if (note.object as AnyObject?) === nav?.topViewController { update() }
    }

    func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        update()
    }

    /// The place the top screen shows, and its activity current. Only the
    /// editor sets `needsSave` (its line moves as you write or scroll); UIKit
    /// then empties `userInfo` and asks it again (`updateUserActivityState`).
    func update() {
        let top = nav?.topViewController
        let place = Self.place(of: top)
        guard place != self.place || top !== holder else { return }
        self.place = place
        holder?.userActivity = nil
        holder = nil
        guard let place, let top else {
            activity?.resignCurrent()
            scene?.userActivity = nil
            log("resigned (Library)")
            return
        }
        let activity = self.activity ?? Self.make()
        self.activity = activity
        activity.title = Self.title(of: place)
        activity.userInfo = info()
        scene?.userActivity = activity
        top.userActivity = activity
        holder = top
        activity.becomeCurrent()
        log("current \(activity.userInfo ?? [:]) handoff \(activity.isEligibleForHandoff)")
    }

    /// The activity as it stands now (the line moves without the place changing).
    var current: NSUserActivity? {
        guard let activity, place != nil else { return nil }
        activity.addUserInfoEntries(from: info())
        return activity
    }

    /// Before the app leaves the screen: the line again.
    func refresh() {
        guard let activity, place != nil else { return }
        activity.addUserInfoEntries(from: info())
    }

    private func info() -> [String: Any] {
        guard let place else { return [:] }
        var info: [String: Any] = place.pageId.map { ["page": $0] } ?? ["place": place.id]
        if let day = place.day { info["day"] = day }
        if let editor = nav?.topViewController?.pageEditor, editor.isViewLoaded {
            info["line"] = editor.textView.currentLine
        }
        return info
    }

    private static func make() -> NSUserActivity {
        let a = NSUserActivity(activityType: type)
        a.isEligibleForHandoff = true
        // Handoff only: no Spotlight, Siri suggestions or public index (§0.6).
        a.isEligibleForSearch = false
        a.isEligibleForPrediction = false
        a.isEligibleForPublicIndexing = false
        return a
    }

    static func place(of vc: UIViewController?) -> Place? {
        switch vc {
        case let editor as EditorViewController: .page(editor.pageId)
        case let pager as DayPagerViewController: .page(pager.current.pageId)
        case let collection as CollectionViewController: .page(collection.collectionId)
        case let search as SavedSearchViewController: .page(search.searchId)
        case is JournalViewController: .journal
        case is TasksViewController: .tasks
        default: nil
        }
    }

    private static func title(of place: Place) -> String {
        place.title ?? place.pageId.flatMap { App.store.summary($0)?.displayTitle } ?? ""
    }

    // MARK: - Continuing

    /// What an activity (Handoff from the Mac, or the scene's restoration)
    /// names: a place that still exists here, and the line in it.
    static func target(_ activity: NSUserActivity?) -> (place: Place, line: Int?)? {
        guard let activity, activity.activityType == type, let info = activity.userInfo else { return nil }
        // `place` is `Place.id` (`:journal`, `:tasks`).
        if let p = info["place"] as? String {
            return Place(id: p).map { ($0, nil) }
        }
        let line = (info["line"] as? NSNumber)?.intValue
        // A day opens as a day, made or not (`day`: its id alone can't name one with no page yet).
        if let day = info["day"] as? String, DailyNotes.date(fromISO: day) != nil { return (.day(day), line) }
        guard let id = info["page"] as? String, let place = target(page: id) else { return nil }
        return (place, line)
    }

    /// A page an `open` signal names, if it is here and not in the Trash.
    static func target(page id: String) -> Place? {
        guard let page = App.store.page(id), page.trashedAt == nil else { return nil }
        return .page(page.id)
    }

    /// Logs only with `-BitSyncLog` or `-BitShow handoff`; the message isn't
    /// even made otherwise (describing the activity's info cost ms a page open).
    private func log(_ s: @autoclosure () -> String) {
        guard LaunchOptions.current.syncLog || LaunchOptions.current.show == "handoff" else { return }
        FileHandle.standardError.write(Data("BITCHECK handoff: \(s())\n".utf8))
    }
}
