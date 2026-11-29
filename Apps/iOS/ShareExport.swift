import UIKit
import BitKit
import BitTextKit

enum ShareExport {
    static func markdown(rootId: String?, name: String, from vc: UIViewController, sourceView: UIView? = nil,
                         sourceItem: UIBarButtonItem? = nil) {
        Task { @MainActor in
            do {
                let zip = try await Export.zip(rootId: rootId, name: name)
                let share = UIActivityViewController(activityItems: [zip], applicationActivities: nil)
                if let sourceItem { share.popoverPresentationController?.sourceItem = sourceItem }
                else { share.popoverPresentationController?.sourceView = sourceView ?? vc.view }
                vc.present(share, animated: true)
            } catch {
                let alert = UIAlertController(title: "Couldn't export", message: "\(error)", preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                vc.present(alert, animated: true)
            }
        }
    }
}
