import Foundation
import BitKit
import BitTextKit

/// A page's Aa settings as both apps show and set them (Aa popover and
/// sheet, Format menu).
enum PageSettings {
    /// The store takes both settings at once: the other one stays as it is.
    static func set(_ id: String, font: PageFont) {
        let width = App.store.page(id)?.width
        Task { try? await App.store.setSettings(id, font: font.rawValue, width: width) }
    }

    static func set(_ id: String, width: PageWidth) {
        let font = App.store.page(id)?.font
        Task { try? await App.store.setSettings(id, font: font, width: width.rawValue) }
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
