import UIKit
import BitKit
import BitTextKit

enum ShareExport {
    static func markdown(rootId: String?, name: String, from vc: UIViewController, sourceView: UIView? = nil,
                         sourceItem: UIBarButtonItem? = nil) {
        Task { @MainActor in
            do {
                if let rootId { try await App.store.makeUnsavedDay(rootId) }
                let zip = try await Export.zip(rootId: rootId, name: name)
                present([zip], from: vc, sourceView: sourceView, sourceItem: sourceItem)
            } catch {
                failed(from: vc)
            }
        }
    }

    /// Share… (B6): the page as one `.md` file (a zip when it has subpages),
    /// plus its share link when it has one; the system sheet does the rest
    /// (AirDrop, Messages, Save to Files, Copy).
    static func share(_ s: PageSummary, from vc: UIViewController, sourceView: UIView? = nil, sourceItem: UIBarButtonItem? = nil) {
        Task { @MainActor in
            do {
                try await App.store.makeUnsavedDay(s.id)
                var items: [Any] = []
                let tree = PageTree(App.store.summaries())
                if tree.childCount(of: s.id) > 0 && s.kind != .collection {
                    items.append(try await Export.zip(rootId: s.id, name: s.displayTitle))
                } else if let file = MarkdownExporter.files(for: App.store.pagesForExport(), rootId: s.id).first {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bit-share-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let url = dir.appendingPathComponent(MarkdownExporter.fileName(s.displayTitle) + ".md")
                    try Data(file.contents.utf8).write(to: url, options: .atomic)
                    items.append(url)
                }
                if let slug = ShareSetting(App.store.page(s.id)?.share)?.slug, let url = ShareService.url(slug) { items.append(url) }
                guard !items.isEmpty else { return failed(from: vc) }
                present(items, from: vc, sourceView: sourceView, sourceItem: sourceItem)
            } catch {
                failed(from: vc)
            }
        }
    }

    @MainActor
    private static func present(_ items: [Any], from vc: UIViewController, sourceView: UIView?, sourceItem: UIBarButtonItem?) {
        let share = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let sourceItem { share.popoverPresentationController?.sourceItem = sourceItem }
        else { share.popoverPresentationController?.sourceView = sourceView ?? vc.view }
        vc.present(share, animated: true)
    }

    @MainActor
    private static func failed(from vc: UIViewController) {
        Haptics.error()
        let alert = UIAlertController(title: "Couldn’t Export", message: "Try again.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        vc.present(alert, animated: true)
    }
}
