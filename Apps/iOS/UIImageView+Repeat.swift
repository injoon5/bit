import UIKit
import BitKit

extension UIImageView {
    /// ↻ after a repeating task (Tasks, the "Due today" footer); nil for one that doesn't repeat.
    static func repeatSymbol(for task: TaskItem) -> UIImageView? {
        guard let repeats = task.repeats else { return nil }
        let symbol = UIImageView(image: UIImage(systemName: "arrow.clockwise", withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote)))
        symbol.tintColor = .tertiaryLabel
        symbol.accessibilityLabel = "Repeats \(repeats)"
        return symbol
    }
}
