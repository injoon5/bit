import UIKit
import BitKit
import BitTextKit

/// `-BitShow` checks for M9 (Nearby) on a `-BitSeed` store, without gestures
/// (tools/README.md); each logs `BITCHECK <name>:` lines:
/// - `handoff`: the place activity (M9-5) as the top screen changes (a page,
///   Tasks, the Library), then a continued activity from "the Mac" for the
///   long note at line 120, then for the page already on top at line 40,
///   then Journal (`:journal`, the Mac's form) and Tasks (`tasks`, an old
///   restoration activity's): which screen is on top and which line is at its top
@MainActor
enum M9Show {
    static let shows: Set<String> = ["handoff"]

    static func run(_ what: String, library: LibraryViewController) async {
        switch what {
        case "handoff": await checkHandoff(library)
        default: break
        }
    }

    private static func log(_ name: String, _ s: String) { FileHandle.standardError.write(Data("BITCHECK \(name): \(s)\n".utf8)) }

    private static func checkHandoff(_ library: LibraryViewController) async {
        func log(_ s: String) { Self.log("handoff", s) }
        guard let nav = library.navigationController, let scene = library.view.window?.windowScene,
              let delegate = scene.delegate as? SceneDelegate else { return log("no scene") }
        func describe() -> String {
            let a = scene.userActivity
            return "scene activity \(a?.activityType ?? "none") \(a?.userInfo ?? [:]) title “\(a?.title ?? "")” "
                + "handoff \(a?.isEligibleForHandoff ?? false) search \(a?.isEligibleForSearch ?? false) "
                + "top holds it \(nav.topViewController?.userActivity === a && a != nil)"
        }
        guard let sample = App.page(matching: SampleDocuments.Titles.sample),
              let long = App.page(matching: SampleDocuments.Titles.long) else { return log("no sample pages") }
        library.open(sample.id, animated: false)
        try? await Task.sleep(for: .milliseconds(800))
        log("page: \(describe())")
        library.openTasks(animated: false)
        try? await Task.sleep(for: .milliseconds(600))
        log("tasks: \(describe())")
        nav.popToRootViewController(animated: false)
        try? await Task.sleep(for: .milliseconds(600))
        log("library: \(describe())")

        // As the Mac continuing to the iPhone does (scene(_:continue:)).
        let incoming = NSUserActivity(activityType: PlaceActivity.type)
        incoming.userInfo = ["page": long.id, "line": 120]
        delegate.scene(scene, continue: incoming)
        try? await Task.sleep(for: .milliseconds(1200))
        let editor = nav.topViewController as? EditorViewController
        log("continued: top \(editor?.pageId == long.id ? "long note" : String(describing: nav.topViewController)) "
            + "line on top \(editor?.textView.currentLine ?? -1) keyboard \(editor?.textView.isFirstResponder ?? false) depth \(nav.viewControllers.count)")
        log("after continue: \(describe())")
        incoming.userInfo = ["page": long.id, "line": 40]
        delegate.scene(scene, continue: incoming)
        try? await Task.sleep(for: .milliseconds(600))
        log("same page: line on top \(editor?.textView.currentLine ?? -1) depth \(nav.viewControllers.count)")
        // Journal as the Mac sends it (`Place.id`), and as an old restoration activity has it.
        for place in [":journal", "tasks"] {
            incoming.userInfo = ["place": place]
            delegate.scene(scene, continue: incoming)
            try? await Task.sleep(for: .milliseconds(600))
            log("place \(place): top \(String(describing: type(of: nav.topViewController!))) depth \(nav.viewControllers.count)")
        }
        // A page that doesn't exist here (not synced yet): nothing happens.
        incoming.userInfo = ["page": "nope"]
        delegate.scene(scene, continue: incoming)
        try? await Task.sleep(for: .milliseconds(300))
        log("unknown page: depth \(nav.viewControllers.count)")
        log("restoration: \(delegate.stateRestorationActivity(for: scene)?.userInfo ?? [:])")
    }
}
