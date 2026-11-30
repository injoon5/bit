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

/// Settings ▸ General (Mac), Settings ▸ Pages (iPhone): the font and width a
/// page shows in when it has none of its own. A device preference, never
/// written into pages.
enum PageDefaults {
    static let fontKey = "BitDefaultFont"
    static let widthKey = "BitDefaultWidth"

    static var font: PageFont { UserDefaults.standard.string(forKey: fontKey).flatMap(PageFont.init(rawValue:)) ?? .sfPro }
    static var width: PageWidth { UserDefaults.standard.string(forKey: widthKey).flatMap(PageWidth.init(rawValue:)) ?? .standard }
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
