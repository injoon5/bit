import Foundation
import BitKit
import BitTextKit

// Page icons and their colors (Q-P).

extension PageSummary {
    nonisolated var tint: PlatformColor? { IconColor.platformColor(iconColor) }
}

extension Page {
    nonisolated var tint: PlatformColor? { IconColor.platformColor(iconColor) }
}

extension IconColor {
    var name: String { rawValue.capitalized }
}

/// What both icon pickers keep: a symbol, or none when it is the page kind's
/// own, and a color.
enum PageIcon {
    static func defaultSymbol(_ pageId: String) -> String {
        App.store.page(pageId)?.kind.defaultSymbol ?? "doc.text"
    }

    static func save(pageId: String, symbol: String?, color: String?) {
        let s = symbol == defaultSymbol(pageId) ? nil : symbol
        Task { try? await App.store.setIcon(pageId, symbol: s, color: color) }
    }
}
