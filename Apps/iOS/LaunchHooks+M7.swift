import UIKit
import BitKit
import BitTextKit

/// `-BitShow` checks and screenshots for M7 on a `-BitSeed` store (tools/README.md):
/// - `revert`: the sample page with an older version kept, its Revert To sheet open (M7-6)
@MainActor
enum M7Show {
    static let shows: Set<String> = ["revert"]

    static func run(_ what: String, library: LibraryViewController) async {
        guard let sample = App.page(matching: SampleDocuments.Titles.sample) else { return }
        let editor = EditorViewController(pageId: sample.id)
        library.navigationController?.pushViewController(editor, animated: false)
        try? await Task.sleep(for: .milliseconds(600))
        if what == "revert" {
            // An older version: one line changed, one taken out, one more at the end.
            var lines = (App.store.page(sample.id)?.body ?? "").components(separatedBy: "\n")
            if lines.count > 12 {
                lines[3] = lines[3] + " (an earlier wording)"
                lines.remove(at: 8)
            }
            lines.append("A closing line that was cut later.")
            try? await App.store.addRevision(sample.id, body: lines.joined(separator: "\n"), reason: .edit)
            guard let r = App.store.revisions(sample.id).first else { return }
            editor.showRevision(r)
        }
    }
}
