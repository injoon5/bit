import Foundation
import BitKit
import BitTextKit

/// A page's Aa settings as both apps show and set them (Aa popover and
/// sheet, Format menu).
enum PageSettings {
    static func set(_ id: String, font: PageFont) {
        Task { try? await App.store.setFont(id, font.rawValue) }
    }

    static func set(_ id: String, width: PageWidth) {
        Task { try? await App.store.setWidth(id, width.rawValue) }
    }
}

extension PageFont {
    var title: String {
        switch self {
        case .sfPro: "SF Pro"
        case .newYork: "New York"
        }
    }
}

extension PageWidth {
    var title: String {
        switch self {
        case .narrow: "Narrow"
        case .standard: "Standard"
        case .wide: "Wide"
        }
    }
}
